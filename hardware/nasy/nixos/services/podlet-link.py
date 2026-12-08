import argparse
import hashlib
import logging
import os
import re
import shutil
import subprocess
import tempfile
from collections.abc import Iterator, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import yaml

logger = logging.getLogger("podlet-link")

_PODLET = "@podlet@"
_YQ = "@yq@"
_COMPOSE_FILES = ("compose.yaml", "compose.yml", "docker-compose.yaml", "docker-compose.yml")
_COPIED_UNITS = {".container", ".pod", ".network", ".volume", ".build"}
_RENAMED_UNITS = {".container", ".network", ".volume"}
_SERVICE_NAMES = {
    ".build": "{}-build.service",
    ".container": "{}.service",
    ".pod": "{}-pod.service",
}
_NON_BRIDGE_NETWORKS = {"host", "none", "private"}
_NON_BRIDGE_PREFIXES = ("container:", "ns:", "pasta", "slirp4netns")
_ENV_KEY = re.compile(r"[A-Za-z_]\w*")
# Compose interpolation: $$, ${NAME}, ${NAME:-default}, ${NAME-default} and $NAME.
_VARIABLE = re.compile(r"\$\$|\$\{([A-Za-z_]\w*)(?:(:?)-([^}]*))?\}|\$([A-Za-z_]\w*)")


class StackError(Exception):
    """A problem with one stack that leaves the others alone."""


@dataclass(slots=True, frozen=True)
class Paths:
    source: Path
    destination: Path
    shared_env: Path

    @property
    def units(self) -> Path:
        return self.destination.parent


@dataclass(slots=True, frozen=True)
class ImageBuild:
    service: str
    tag: str
    unit: str


@dataclass(slots=True)
class Systemctl:
    command: str
    no_block: bool

    def run(self, *arguments: str) -> None:
        subprocess.run([self.command, *arguments], check=False)

    def start(self, services: list[str], *, restart: bool) -> None:
        if services:
            block = ["--no-block"] if self.no_block else []
            self.run("restart" if restart else "start", *block, *services)


def _compose_file(stack_dir: Path) -> Path | None:
    for name in _COMPOSE_FILES:
        if (stack_dir / name).is_file():
            return stack_dir / name
    return None


def _read_env(path: Path, env: dict[str, str]) -> None:
    if not path.is_file():
        return
    for line in path.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        key, separator, value = line.removeprefix("export ").partition("=")
        key, value = key.strip(), value.strip()
        if not separator or not _ENV_KEY.fullmatch(key):
            continue
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        env[key] = value


def _stack_env(paths: Paths, stack_dir: Path) -> dict[str, str]:
    # Later files win: shared variables from nix, then stacks/.env, then the stack's .env.
    env: dict[str, str] = {}
    for path in (paths.shared_env, paths.source / ".env", stack_dir / ".env"):
        _read_env(path, env)
    return env


def _interpolate(text: str, env: dict[str, str]) -> str:
    missing: set[str] = set()

    def substitute(match: re.Match[str]) -> str:
        if match.group(0) == "$$":
            return "$"
        name = match.group(1) or match.group(4)
        default = match.group(3)
        value = env.get(name)
        if default is not None:
            unset = value is None or (match.group(2) == ":" and value == "")
            return default if unset else str(value)
        if value is None:
            missing.add(name)
            return ""
        return value

    result = _VARIABLE.sub(substitute, text)
    if missing:
        # Unlike compose, an undefined variable is an error rather than an empty string.
        raise StackError(f"undefined: {' '.join(sorted(missing))}")
    return result


def _context_hash(context: Path) -> str:
    digest = hashlib.sha256()
    for path in sorted(context.rglob("*")):
        if path.is_file():
            digest.update(str(path.relative_to(context)).encode() + b"\0" + path.read_bytes())
    return digest.hexdigest()[:16]


def _build_args(args: Any) -> Iterator[str]:
    if isinstance(args, dict):
        yield from (f"{key}={value}" for key, value in args.items())
    elif isinstance(args, list):
        yield from (str(arg) for arg in args)


def _image_build(stack_dir: Path, service: str, build: Any) -> ImageBuild:
    if isinstance(build, str):
        build = {"context": build}
    context = Path(build.get("context", "."))
    if not context.is_absolute():
        context = (stack_dir / context).resolve()
    if not context.is_dir():
        raise StackError(f"build context {context} for {service} is not a directory")
    tag = f"localhost/podlet-link/{stack_dir.name.lower()}/{service.lower()}:latest"
    # The hash makes the .build file change when the context does, so it gets rebuilt.
    lines = [
        f"# context-hash={_context_hash(context)}",
        "[Build]",
        f"ImageTag={tag}",
        f"SetWorkingDirectory={context}",
    ]
    if build.get("dockerfile"):
        lines.append(f"File={build['dockerfile']}")
    if build.get("target"):
        lines.append(f"Target={build['target']}")
    lines.extend(f"BuildArg={arg}" for arg in _build_args(build.get("args")))
    return ImageBuild(service=service, tag=tag, unit="\n".join(lines) + "\n")


def _replace_build_with_image(compose_path: Path, image: ImageBuild) -> None:
    # pyyaml is yaml 1.1, where an unquoted 22:22 is a number, so edits go through yq.
    expression = (
        ".services[strenv(service)].image = strenv(tag) | del(.services[strenv(service)].build)"
    )
    environment = {**os.environ, "service": image.service, "tag": image.tag}
    subprocess.run([_YQ, "-i", expression, str(compose_path)], env=environment, check=True)


def _run_podlet(compose_path: Path, stack_dir: Path, output: Path, *, pod: bool) -> None:
    command = [
        _PODLET,
        "--file",
        str(output),
        "--overwrite",
        "--skip-services-check",
        f"--absolute-host-paths={stack_dir}",
        "compose",
    ]
    if pod:
        command.append("--pod")
    command.append(str(compose_path))
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode != 0:
        lines = result.stderr.strip().splitlines()
        raise StackError(f"podlet: {lines[-1] if lines else 'failed'}")


def _edit_containers(output: Path, pattern: str, replacement: str) -> None:
    for container in output.glob("*.container"):
        text = container.read_text()
        container.write_text(re.sub(pattern, replacement, text, flags=re.MULTILINE))


def _prefix_units(output: Path, stack: str) -> dict[Path, str]:
    # Without a pod podlet names the files after the services, so two stacks with an "app" would
    # clash. Prefix them with the stack, and return which container came from which service.
    services: dict[Path, str] = {}
    for unit in sorted(output.iterdir()):
        if unit.suffix not in _RENAMED_UNITS or unit.stem.startswith(f"{stack}-"):
            continue
        renamed = unit.rename(output / f"{stack}-{unit.name}")
        _edit_containers(output, rf"^Network={re.escape(unit.name)}\b", f"Network={renamed.name}")
        _edit_containers(output, rf"^Volume={re.escape(unit.name)}:", f"Volume={renamed.name}:")
        if unit.suffix == ".container":
            services[renamed] = unit.stem
    return services


def _is_bridge_network(network: str) -> bool:
    if network.endswith(".container") or network in _NON_BRIDGE_NETWORKS:
        return False
    return not network.startswith(_NON_BRIDGE_PREFIXES)


def _on_bridge(container: Path) -> bool:
    # Podman only allows network aliases on bridge networks: the default one, or named networks.
    networks = re.findall(r"^Network=(\S+)$", container.read_text(), flags=re.MULTILINE)
    return all(_is_bridge_network(network) for network in networks)


def _add_network_aliases(services: dict[Path, str]) -> None:
    # Keep each service reachable by its compose name, like compose does.
    for container, service in services.items():
        if _on_bridge(container):
            text = container.read_text()
            alias = f"[Container]\nNetworkAlias={service}\n"
            container.write_text(text.replace("[Container]\n", alias, 1))


def _link_container_networks(output: Path, units: Path) -> None:
    # network_mode: container:<name> on one of our quadlets becomes a proper dependency on it.
    def to_unit(match: re.Match[str]) -> str:
        name = match.group(1)
        if (units / f"{name}.container").exists():
            return f"Network={name}.container"
        return match.group(0)

    for container in output.glob("*.container"):
        text = container.read_text()
        container.write_text(
            re.sub(r"^Network=container:(\S+)$", to_unit, text, flags=re.MULTILINE)
        )


def _copy_extras(stack_dir: Path, output: Path) -> None:
    # Hand-written drop-ins and quadlet files in the stack folder come along.
    for path in stack_dir.iterdir():
        if path.is_dir() and path.name.endswith(".d"):
            shutil.copytree(path, output / path.name, dirs_exist_ok=True)
        elif path.is_file() and path.suffix in _COPIED_UNITS:
            shutil.copy2(path, output / path.name)


def convert(paths: Paths, stack_dir: Path, compose_path: Path, output: Path) -> None:
    stack = stack_dir.name
    text = _interpolate(compose_path.read_text(), _stack_env(paths, stack_dir))
    try:
        compose = yaml.safe_load(text)
    except yaml.YAMLError as exc:
        raise StackError(f"invalid compose file: {exc}") from exc
    if not isinstance(compose, dict):
        raise StackError("invalid compose file")
    # podlet needs a top-level name for a pod.
    pod = "name" in compose

    builds: list[ImageBuild] = []
    with tempfile.TemporaryDirectory() as work:
        work_compose = Path(work) / "compose.yaml"
        work_compose.write_text(text)
        for service, config in (compose.get("services") or {}).items():
            if isinstance(config, dict) and config.get("build") is not None:
                image = _image_build(stack_dir, service, config["build"])
                _replace_build_with_image(work_compose, image)
                builds.append(image)
        _run_podlet(work_compose, stack_dir, output, pod=pod)

    container_services = _prefix_units(output, stack) if not pod else {}
    for image in builds:
        name = f"{stack}-{image.service}"
        (output / f"{name}.build").write_text(image.unit)
        _edit_containers(output, rf"^Image={re.escape(image.tag)}$", f"Image={name}.build")
    _link_container_networks(output, paths.units)
    _add_network_aliases(container_services)
    _copy_extras(stack_dir, output)


def services(stack_units: Path) -> list[str]:
    # Builds first, so systemd builds images before starting what uses them.
    order = {".build": 0, ".container": 1, ".pod": 2}
    units = sorted(
        (unit for unit in stack_units.iterdir() if unit.suffix in order),
        key=lambda unit: (order[unit.suffix], unit.name),
    )
    return [_SERVICE_NAMES[unit.suffix].format(unit.stem) for unit in units]


def _files(directory: Path) -> dict[str, bytes]:
    return {
        str(path.relative_to(directory)): path.read_bytes()
        for path in directory.rglob("*")
        if path.is_file()
    }


def _install(output: Path, stack_units: Path) -> None:
    shutil.rmtree(stack_units, ignore_errors=True)
    shutil.move(output, stack_units)
    # .env values end up in these files, so only root can read them.
    for root, _, files in os.walk(stack_units):
        os.chmod(root, 0o700)
        for name in files:
            os.chmod(os.path.join(root, name), 0o600)


def _is_disabled(stack_dir: Path) -> bool:
    return (stack_dir / ".disable").exists()


def link(paths: Paths, systemctl: Systemctl) -> bool:
    paths.destination.mkdir(parents=True, exist_ok=True)
    changed: list[str] = []
    unchanged: list[str] = []
    failed: list[str] = []
    if paths.source.is_dir():
        stack_dirs = sorted(path for path in paths.source.iterdir() if path.is_dir())
    else:
        logger.info("%s doesn't exist, no stacks", paths.source)
        stack_dirs = []

    for stack_dir in stack_dirs:
        stack = stack_dir.name
        if _is_disabled(stack_dir):
            logger.info("%s: disabled", stack)
            continue
        compose_path = _compose_file(stack_dir)
        if compose_path is None:
            continue
        output = Path(tempfile.mkdtemp())
        try:
            convert(paths, stack_dir, compose_path, output)
        except (StackError, OSError, subprocess.CalledProcessError) as exc:
            logger.error("%s: conversion failed, leaving it as it was: %s", stack, exc)
            failed.append(stack)
            shutil.rmtree(output)
            continue
        stack_units = paths.destination / stack
        if stack_units.is_dir() and _files(output) == _files(stack_units):
            unchanged.append(stack)
            shutil.rmtree(output)
        else:
            _install(output, stack_units)
            changed.append(stack)

    for stack_units in sorted(path for path in paths.destination.iterdir() if path.is_dir()):
        stack_dir = paths.source / stack_units.name
        if stack_dir.is_dir() and not _is_disabled(stack_dir):
            continue
        old_services = services(stack_units)
        if old_services:
            systemctl.run("stop", *old_services)
        shutil.rmtree(stack_units)
        logger.info("removed %s", stack_units.name)

    systemctl.run("daemon-reload")
    for stack in changed:
        stack_services = services(paths.destination / stack)
        systemctl.start(stack_services, restart=True)
        logger.info("%s: updated, restarted %s", stack, " ".join(stack_services))
    for stack in unchanged:
        stack_services = services(paths.destination / stack)
        systemctl.start(stack_services, restart=False)
        logger.info("%s: unchanged, started %s", stack, " ".join(stack_services))

    if failed:
        logger.error("failed: %s", " ".join(failed))
    return not failed


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Turn compose stacks into quadlet files and start them"
    )
    parser.add_argument("--source", type=Path, default=Path("@src@"), metavar="PATH")
    parser.add_argument("--destination", type=Path, default=Path("@dest@"), metavar="PATH")
    parser.add_argument("--shared-env", type=Path, default=Path("@env@"), metavar="PATH")
    parser.add_argument("--systemctl", default="@systemctl@", metavar="COMMAND")
    parser.add_argument(
        "--no-block", action="store_true", help="Don't wait for the stacks to start (for boot)"
    )
    arguments = parser.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="podlet-link: %(message)s")

    paths = Paths(
        source=arguments.source,
        destination=arguments.destination,
        shared_env=arguments.shared_env,
    )
    systemctl = Systemctl(command=arguments.systemctl, no_block=arguments.no_block)
    return 0 if link(paths, systemctl) else 1


if __name__ == "__main__":
    raise SystemExit(main())
