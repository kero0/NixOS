import argparse
import fcntl
import glob
import json
import logging
import os
import pwd
import re
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import time
from collections.abc import Sequence
from dataclasses import dataclass, field as dataclass_field, fields
from pathlib import Path
from types import FrameType
from typing import Any, NoReturn

logger = logging.getLogger("sandbox")

_SETTINGS = Path("@settings@")
_BWRAP = "@bwrap@"
_CAT = "@cat@"
_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]*")
_VPN_NAME = re.compile(r"[a-z0-9][a-z0-9-]{0,11}")
_NETWORKS = ("none", "host")
_DISPLAYS = ("x11", "wayland", "both", "none")
_HOMES = "~/.local/share/sandboxes"
_HIDDEN = ("/etc/vpn-netns", "/etc/NetworkManager/system-connections")
_X11_SOCKETS = "/tmp/.X11-unix"
_X11_LOCK = "/tmp/.sandbox-x11.lock"
_X11_DISPLAYS = range(100, 200)
_X11_WAIT_STEPS = 50
_JOYSTICK = "E:ID_INPUT_JOYSTICK=1"
_JSON_KEYS = {"ro_binds": "roBinds"}


class SandboxError(Exception):
    """A problem that stops the command, reported without a traceback."""


class _Interrupted(Exception):
    """SIGINT or SIGTERM while a sandbox runs."""


@dataclass(slots=True, frozen=True)
class Settings:
    vpn_run: str
    steam_run: str
    xwayland_satellite: str
    fresh_proc: bool
    dbus_run_session: str = ""
    nix: str = "nix"
    gpu_library_path: str = ""
    packages: dict[str, str] = dataclass_field(default_factory=dict)
    xdg_config_dirs: str = ""
    xdg_data_dirs: str = ""

    @classmethod
    def load(cls, path: Path) -> "Settings":
        try:
            data = json.loads(path.read_text())
            return cls(
                vpn_run=data["vpnRun"],
                steam_run=data["steamRun"],
                xwayland_satellite=data["xwaylandSatellite"],
                fresh_proc=data["freshProc"] is True,
                dbus_run_session=data.get("dbusRunSession", ""),
                nix=data.get("nix", "nix"),
                gpu_library_path=data.get("gpuLibraryPath", ""),
                packages=dict(data.get("packages", {})),
                xdg_config_dirs=data.get("xdgConfigDirs", ""),
                xdg_data_dirs=data.get("xdgDataDirs", ""),
            )
        except (OSError, ValueError, KeyError) as error:
            raise SandboxError(f"{path}: {error}") from None


@dataclass(slots=True)
class Sandbox:
    command: str | None
    home: str
    binds: list[str]
    ro_binds: list[str]
    network: str = "none"
    gpu: bool = True
    audio: bool = True
    input: bool = False
    display: str = "x11"
    fhs: bool = True

    @classmethod
    def default(cls, name: str) -> "Sandbox":
        return cls(command=None, home=f"{_HOMES}/{name}", binds=[], ro_binds=[])

    def to_json(self) -> dict[str, Any]:
        return {
            _JSON_KEYS.get(field.name, field.name): getattr(self, field.name)
            for field in fields(self)
        }


@dataclass(slots=True, frozen=True)
class Locations:
    home: str
    config: Path
    state: Path
    launchers: Path
    applications: Path

    @classmethod
    def from_environment(cls) -> "Locations":
        home = os.environ.get("HOME")
        if not home:
            raise SandboxError("HOME isn't set")
        config = os.environ.get("XDG_CONFIG_HOME") or f"{home}/.config"
        data = os.environ.get("XDG_DATA_HOME") or f"{home}/.local/share"
        state = os.environ.get("XDG_STATE_HOME") or f"{home}/.local/state"
        return cls(
            home=home,
            config=Path(config) / "sandboxes",
            state=Path(state) / "sandboxes",
            launchers=Path(home) / ".local" / "bin",
            applications=Path(data) / "applications",
        )

    def json(self, name: str) -> Path:
        return self.config / f"{name}.json"

    def profile(self, name: str) -> Path:
        return self.state / name / "profile"

    def launcher(self, name: str) -> Path:
        return self.launchers / f"sandbox-{name}"

    def desktop(self, name: str) -> Path:
        return self.applications / f"sandbox-{name}.desktop"

    def expand(self, path: str) -> str:
        if path == "~":
            return self.home
        if path.startswith("~/"):
            return f"{self.home}/{path[2:]}"
        return path


def _check_name(name: str) -> None:
    if not _NAME.fullmatch(name):
        raise SandboxError(f"{name!r} isn't a sandbox name: letters, digits, - and _")


def _check_path(name: str, key: str, path: object) -> str:
    if not isinstance(path, str) or not (path.startswith(("/", "~/")) or path == "~"):
        raise SandboxError(f"{name}: {key} has {path!r}, not an absolute path or one in ~")
    return path


def _check_network(network: str, known: list[str] | None) -> None:
    if network in _NETWORKS:
        return
    if not _VPN_NAME.fullmatch(network):
        raise SandboxError(f"network {network!r}: none, host or a vpn namespace's name")
    if known is not None and network not in known:
        choices = ", ".join([*_NETWORKS, *known])
        raise SandboxError(f"no vpn namespace called {network} ({choices})")


def _parse(name: str, data: object) -> Sandbox:
    if not isinstance(data, dict):
        raise SandboxError(f"{name}: not a JSON object")
    sandbox = Sandbox.default(name)
    defaults = sandbox.to_json()
    unknown = sorted(set(data) - set(defaults))
    if unknown:
        raise SandboxError(f"{name}: unknown {', '.join(unknown)}")
    for field in fields(sandbox):
        key = _JSON_KEYS.get(field.name, field.name)
        if key not in data:
            continue
        value = data[key]
        default = defaults[key]
        if key == "command":
            if value is not None and (not isinstance(value, str) or not value):
                raise SandboxError(f"{name}: command is a string or null")
        elif key == "home":
            _check_path(name, key, value)
        elif isinstance(default, list):
            if not isinstance(value, list):
                raise SandboxError(f"{name}: {key} is a list of paths")
            value = [_check_path(name, key, path) for path in value]
        elif isinstance(default, bool):
            if not isinstance(value, bool):
                raise SandboxError(f"{name}: {key} is true or false")
        elif not isinstance(value, str):
            raise SandboxError(f"{name}: {key} is a string")
        setattr(sandbox, field.name, value)
    if sandbox.display not in _DISPLAYS:
        raise SandboxError(f"{name}: display is {sandbox.display}: {', '.join(_DISPLAYS)}")
    try:
        _check_network(sandbox.network, None)
    except SandboxError as error:
        raise SandboxError(f"{name}: {error}") from None
    return sandbox


def _overlaps(path: str, directory: str) -> bool:
    inside = path.startswith(f"{directory}/")
    contains = f"{directory}/".startswith(f"{path}/")
    return path == directory or inside or contains


def _check_binds(locations: Locations, sandbox: Sandbox) -> None:
    protected = [
        os.path.realpath(path)
        for path in (locations.config, locations.state, locations.launchers, locations.applications)
    ]
    for path in [*sandbox.binds, *sandbox.ro_binds, sandbox.home]:
        real = os.path.realpath(locations.expand(path))
        for directory in protected:
            if _overlaps(real, directory):
                raise SandboxError(
                    f"{path} would let it change its own settings or launcher ({directory})"
                )


def _load(locations: Locations, name: str) -> Sandbox:
    path = locations.json(name)
    if not _NAME.fullmatch(name) or not path.is_file():
        raise SandboxError(f"no sandbox called {name} (see sandbox list)")
    try:
        data = json.loads(path.read_text())
    except (OSError, ValueError) as error:
        raise SandboxError(f"{path}: {error}") from None
    sandbox = _parse(name, data)
    _check_binds(locations, sandbox)
    return sandbox


def _start_dir(locations: Locations, sandbox: Sandbox, home: str) -> str:
    current = os.environ.get("PWD", "")
    try:
        if not current or not os.path.samefile(current, "."):
            current = os.getcwd()
    except OSError:
        current = os.getcwd()
    if current == home or current.startswith(f"{home}/"):
        return locations.home + current.removeprefix(home)
    for path in (*sandbox.binds, *sandbox.ro_binds):
        expanded = locations.expand(path)
        if current == expanded or current.startswith(f"{expanded}/"):
            return current
    return locations.home


def _command(name: str, sandbox: Sandbox, arguments: list[str], locations: Locations) -> list[str]:
    if arguments[:1] == ["--exec"]:
        if len(arguments) < 2:
            raise SandboxError("--exec needs a command")
        return arguments[1:]
    if sandbox.command is not None:
        return [locations.expand(sandbox.command), *arguments]
    if not arguments:
        raise SandboxError(f"{name} has no command, give one")
    return arguments


def _input_devices() -> list[str]:
    devices: list[str] = []
    for device in sorted(glob.glob("/dev/input/event*")):
        try:
            number = os.stat(device).st_rdev
            data = Path(f"/run/udev/data/c{os.major(number)}:{os.minor(number)}").read_text()
        except OSError:
            continue
        if _JOYSTICK in data.splitlines():
            devices.append(device)
    devices.extend(device for device in sorted(glob.glob("/dev/input/js*")))
    return devices


def _package_roots(name: str, settings: Settings, locations: Locations) -> list[str]:
    roots: list[str] = []
    profile = locations.profile(name)
    if profile.exists():
        roots.append(os.path.realpath(profile))
    declarative = settings.packages.get(name)
    if declarative and os.path.isdir(declarative):
        roots.append(declarative)
    return roots


def _prepend_env(existing: str, prefixes: list[str]) -> str:
    parts = [p for p in prefixes if os.path.isdir(p)]
    if existing:
        parts.append(existing)
    return ":".join(parts)


def _bwrap_arguments(
    name: str, sandbox: Sandbox, settings: Settings, locations: Locations, home: str
) -> list[str]:
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    user = os.environ.get("USER") or pwd.getpwuid(os.getuid()).pw_name
    roots = _package_roots(name, settings, locations)
    path_env = _prepend_env(os.environ.get("PATH", ""), [f"{r}/bin" for r in roots])
    xdg_data_dirs = _prepend_env(settings.xdg_data_dirs, [f"{r}/share" for r in roots])
    arguments = [
        "--die-with-parent",
        "--new-session",
        "--unshare-pid",
        "--unshare-ipc",
        "--unshare-uts",
        "--unshare-cgroup-try",
        "--ro-bind", "/nix/store", "/nix/store",
        "--ro-bind", "/etc", "/etc",
        "--ro-bind-try", "/bin", "/bin",
        "--ro-bind-try", "/usr", "/usr",
        "--dev", "/dev",
        "--tmpfs", "/tmp",
        "--tmpfs", "/run",
        "--ro-bind-try", "/run/current-system", "/run/current-system",
        "--tmpfs", "/run/sandbox",
        "--dir", f"/run/sandbox/{name}",
        "--remount-ro", "/run/sandbox",
        "--perms", "0700", "--dir", runtime,
        "--bind", home, locations.home,
        "--chdir", _start_dir(locations, sandbox, home),
        "--clearenv",
        "--setenv", "HOME", locations.home,
        "--setenv", "USER", user,
        "--setenv", "PATH", path_env,
        "--setenv", "XDG_RUNTIME_DIR", runtime,
        "--setenv", "LANG", os.environ.get("LANG") or "C.UTF-8",
        "--setenv", "TERM", os.environ.get("TERM") or "dumb",
    ]  # fmt: skip
    if settings.xdg_config_dirs:
        arguments += ["--setenv", "XDG_CONFIG_DIRS", settings.xdg_config_dirs]
    if xdg_data_dirs:
        arguments += ["--setenv", "XDG_DATA_DIRS", xdg_data_dirs]
    if sandbox.network == "none":
        arguments.append("--unshare-net")
    profile = locations.profile(name)
    if profile.exists():
        real_profile = os.path.realpath(profile)
        arguments += ["--ro-bind", real_profile, f"{locations.home}/.nix-profile"]
    declarative = settings.packages.get(name)
    if declarative and os.path.isdir(declarative):
        arguments += ["--ro-bind", declarative, f"{locations.home}/.local/state/nix/profile"]
    for path in _HIDDEN:
        if os.path.isdir(path):
            arguments += ["--tmpfs", path]
    arguments += ["--proc", "/proc"] if settings.fresh_proc else ["--ro-bind", "/proc", "/proc"]

    for option, paths in (("--bind", sandbox.binds), ("--ro-bind", sandbox.ro_binds)):
        for path in paths:
            expanded = locations.expand(path)
            if not os.path.exists(expanded):
                raise SandboxError(f"{name}: {expanded} doesn't exist")
            arguments += [option, expanded, expanded]

    if sandbox.gpu:
        arguments += [
            "--dev-bind-try", "/dev/dri", "/dev/dri",
            "--ro-bind-try", "/run/opengl-driver", "/run/opengl-driver",
            "--ro-bind-try", "/run/opengl-driver-32", "/run/opengl-driver-32",
            "--ro-bind-try", "/sys", "/sys",
        ]  # fmt: skip
        if settings.gpu_library_path:
            arguments += ["--setenv", "LD_LIBRARY_PATH", settings.gpu_library_path]
        for device in sorted(glob.glob("/dev/nvidia*")):
            arguments += ["--dev-bind", device, device]
    if sandbox.audio:
        for socket in (f"{runtime}/pipewire-0", f"{runtime}/pulse/native"):
            arguments += ["--ro-bind-try", socket, socket]
    if sandbox.input:
        for device in _input_devices():
            arguments += ["--dev-bind", device, device]
        arguments += ["--ro-bind-try", "/run/udev", "/run/udev"]
    if sandbox.display in ("wayland", "both"):
        wayland = os.environ.get("WAYLAND_DISPLAY")
        if not wayland:
            raise SandboxError(f"{name} wants {sandbox.display} and there's no WAYLAND_DISPLAY")
        socket = f"{runtime}/{wayland}"
        arguments += [
            "--ro-bind", socket, socket,
            "--setenv", "WAYLAND_DISPLAY", wayland,
            "--setenv", "XDG_SESSION_TYPE", "wayland",
        ]  # fmt: skip
    elif sandbox.display == "x11" and not os.environ.get("WAYLAND_DISPLAY"):
        raise SandboxError(f"{name}'s private X server needs wayland")
    return arguments


def _socket_exists(path: str) -> bool:
    try:
        return stat.S_ISSOCK(os.stat(path).st_mode)
    except OSError:
        return False


def _free_display() -> int | None:
    for number in _X11_DISPLAYS:
        if os.path.exists(f"{_X11_SOCKETS}/X{number}"):
            continue
        if not os.path.exists(f"/tmp/.X{number}-lock"):
            return number
    return None


def _start_x11(settings: Settings) -> tuple[int, subprocess.Popen[bytes]]:
    with open(_X11_LOCK, "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        display = _free_display()
        if display is None:
            raise SandboxError("no free X display in :100 to :199")
        satellite = subprocess.Popen(
            [settings.xwayland_satellite, f":{display}"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        socket = f"{_X11_SOCKETS}/X{display}"
        try:
            for _ in range(_X11_WAIT_STEPS):
                if satellite.poll() is not None:
                    raise SandboxError(f"xwayland-satellite :{display} exited")
                if _socket_exists(socket):
                    break
                time.sleep(0.1)
            if not _socket_exists(socket):
                raise SandboxError(f"xwayland-satellite didn't make :{display}")
        except BaseException:
            satellite.terminate()
            raise
    return display, satellite


def _status(returncode: int) -> int:
    return 128 - returncode if returncode < 0 else returncode


def _interrupt(signum: int, frame: FrameType | None) -> NoReturn:
    raise _Interrupted


def _launch(command: list[str], *, x11: bool) -> int:
    if sys.stdin.isatty():
        null = os.open(os.devnull, os.O_RDONLY)
        os.dup2(null, 0)
        os.close(null)
    if sys.stdout.isatty() or sys.stderr.isatty():
        program = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        defang = subprocess.Popen([_CAT, "-v"], stdin=program.stdout)
        if program.stdout is not None:
            program.stdout.close()
        status = program.wait()
        defang.wait()
        return _status(status)
    if x11:
        return _status(subprocess.run(command).returncode)
    logging.shutdown()
    for number in (signal.SIGPIPE, signal.SIGXFSZ):
        signal.signal(number, signal.SIG_DFL)
    os.execv(command[0], command)


def _run(name: str, arguments: list[str], locations: Locations) -> int:
    sandbox = _load(locations, name)
    settings = Settings.load(_SETTINGS)
    home = locations.expand(sandbox.home)
    os.makedirs(home, exist_ok=True)
    command = _command(name, sandbox, arguments, locations)
    if sandbox.fhs:
        command = [settings.steam_run, *command]
    if sandbox.display != "none" and settings.dbus_run_session:
        command = [settings.dbus_run_session, "--", *command]
    bwrap = _bwrap_arguments(name, sandbox, settings, locations, home)
    launch = [_BWRAP]
    if sandbox.network not in _NETWORKS:
        launch = [settings.vpn_run, sandbox.network, _BWRAP]
    signal.signal(signal.SIGINT, _interrupt)
    signal.signal(signal.SIGTERM, _interrupt)
    if sandbox.display not in ("x11", "both"):
        return _launch([*launch, *bwrap, "--", *command], x11=False)

    satellite: subprocess.Popen[bytes] | None = None
    try:
        display, satellite = _start_x11(settings)
        socket = f"{_X11_SOCKETS}/X{display}"
        bwrap += ["--ro-bind", socket, socket, "--setenv", "DISPLAY", f":{display}"]
        return _launch([*launch, *bwrap, "--", *command], x11=True)
    finally:
        if satellite is not None:
            satellite.terminate()


def _vpn_namespaces() -> list[str] | None:
    vpn_netns = shutil.which("vpn-netns")
    if vpn_netns is None:
        return None
    try:
        result = subprocess.run(
            [vpn_netns, "list"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if result.returncode != 0:
        return None
    names = []
    for line in result.stdout.splitlines():
        words = line.replace(":", " ").split()
        if words and _VPN_NAME.fullmatch(words[0]):
            names.append(words[0])
    return names


def _read(prompt: str) -> str:
    try:
        return input(prompt).strip()
    except EOFError:
        raise SandboxError("cancelled") from None


def _ask(question: str, default: str) -> str:
    return _read(f"{question} [{default}]: ") or default


def _ask_bool(question: str, default: bool) -> bool:
    while True:
        answer = _read(f"{question}? [{'Y/n' if default else 'y/N'}]: ").lower()
        if not answer:
            return default
        if answer in ("y", "yes"):
            return True
        if answer in ("n", "no"):
            return False
        print("y or n")


def _ask_choice(question: str, choices: Sequence[str], default: str) -> str:
    while True:
        answer = _ask(f"{question} ({', '.join(choices)})", default)
        if answer in choices:
            return answer
        print(f"one of {', '.join(choices)}")


def _ask_command(default: str | None) -> str | None:
    answer = _ask("command (- for none: the arguments are the command)", default or "-")
    return None if answer == "-" else answer


def _ask_paths(name: str, question: str, default: list[str]) -> list[str]:
    while True:
        shown = shlex.join(default) if default else "-"
        answer = _ask(f"{question}, separated by spaces (- for none)", shown)
        paths = [] if answer == "-" else shlex.split(answer)
        try:
            return [_check_path(name, "binds", path) for path in paths]
        except SandboxError as error:
            print(error)


def _ask_network(default: str, known: list[str] | None) -> str:
    if known is not None:
        return _ask_choice("network", [*_NETWORKS, *known], default)
    while True:
        answer = _ask("network (none, host or a vpn namespace)", default)
        try:
            _check_network(answer, None)
            return answer
        except SandboxError as error:
            print(error)


def _settle(arguments: argparse.Namespace, current: Sandbox, desktop: bool) -> tuple[Sandbox, bool]:
    name = arguments.name
    interactive = sys.stdin.isatty() and not arguments.yes
    known = _vpn_namespaces()

    def flag(key: str, question: str, default: bool) -> bool:
        value: bool | None = getattr(arguments, key)
        if value is not None:
            return value
        return _ask_bool(question, default) if interactive else default

    def paths(given: list[str] | None, question: str, default: list[str]) -> list[str]:
        if given is None:
            given = _ask_paths(name, question, default) if interactive else list(default)
        return [_check_path(name, "binds", path) for path in given]

    command = current.command
    if arguments.command is not None:
        command = arguments.command or None
    elif interactive:
        command = _ask_command(current.command)
    binds = paths(arguments.binds, "paths it can change", current.binds)
    ro_binds = paths(arguments.ro_binds, "paths it can only read", current.ro_binds)
    network = arguments.network
    if network is None:
        network = _ask_network(current.network, known) if interactive else current.network
    _check_network(network, known)
    display = arguments.display
    if display is None:
        display = (
            _ask_choice("display", _DISPLAYS, current.display) if interactive else current.display
        )
    sandbox = Sandbox(
        command=command,
        home=current.home if arguments.home is None else _check_path(name, "home", arguments.home),
        binds=binds,
        ro_binds=ro_binds,
        network=network,
        display=display,
        gpu=flag("gpu", "the gpu", current.gpu),
        audio=flag("audio", "audio (all of PipeWire: microphones and cameras too)", current.audio),
        input=flag("input", "gamepads", current.input),
        fhs=flag("fhs", "run it in steam-run (prebuilt Linux binaries)", current.fhs),
    )
    if command is None:
        if arguments.desktop:
            raise SandboxError("a desktop entry needs a command (--command)")
        return sandbox, False
    return sandbox, flag("desktop", "a desktop entry", desktop)


def _write(path: Path, text: str, mode: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(f".{path.name}.tmp")
    temporary.write_text(text)
    temporary.chmod(mode)
    temporary.replace(path)


def _desktop_quote(path: Path) -> str:
    quoted = '"' + re.sub(r'(["`$\\])', r"\\\1", str(path)) + '"'
    return quoted.replace("\\", "\\\\")


def _install(locations: Locations, name: str, sandbox: Sandbox, desktop: bool) -> None:
    _check_binds(locations, sandbox)
    _write(locations.json(name), json.dumps(sandbox.to_json(), indent=2) + "\n", 0o644)
    os.makedirs(locations.expand(sandbox.home), exist_ok=True)
    launcher = locations.launcher(name)
    _write(launcher, f'#!/bin/sh\nexec sandbox run {shlex.quote(name)} "$@"\n', 0o755)
    entry = locations.desktop(name)
    if desktop:
        _write(
            entry,
            "[Desktop Entry]\n"
            "Type=Application\n"
            f"Name={name}\n"
            f"Comment={name} in a sandbox\n"
            f"Exec={_desktop_quote(launcher)}\n"
            "Terminal=false\n",
            0o644,
        )
    else:
        entry.unlink(missing_ok=True)


def _create(arguments: argparse.Namespace, locations: Locations) -> int:
    name = arguments.name
    _check_name(name)
    if locations.json(name).exists():
        raise SandboxError(f"there's a sandbox called {name} already (sandbox edit {name})")
    sandbox, desktop = _settle(arguments, Sandbox.default(name), desktop=False)
    _install(locations, name, sandbox, desktop)
    logger.info("created %s: run it with sandbox-%s", name, name)
    return 0


def _edit(arguments: argparse.Namespace, locations: Locations) -> int:
    name = arguments.name
    current = _load(locations, name)
    had_desktop = locations.desktop(name).exists()
    sandbox, desktop = _settle(arguments, current, desktop=had_desktop)
    _install(locations, name, sandbox, desktop)
    logger.info("changed %s", name)
    return 0


def _removable_home(locations: Locations, home: str) -> bool:
    root = os.path.normpath(locations.expand(_HOMES))
    path = os.path.normpath(home)
    return path.startswith(f"{root}/") and not os.path.islink(path)


def _delete(arguments: argparse.Namespace, locations: Locations) -> int:
    name = arguments.name
    sandbox = _load(locations, name)
    for path in (locations.json(name), locations.launcher(name), locations.desktop(name)):
        path.unlink(missing_ok=True)
    state_dir = locations.state / name
    if state_dir.exists():
        shutil.rmtree(state_dir)
    logger.info("deleted %s", name)
    home = locations.expand(sandbox.home)
    if not os.path.isdir(home):
        return 0
    if arguments.keep_home:
        remove = False
    elif not _removable_home(locations, home):
        logger.info("kept %s: only homes in %s are removed", home, _HOMES)
        return 0
    elif arguments.yes:
        remove = True
    elif sys.stdin.isatty():
        remove = _ask_bool(f"remove its home {home}", False)
    else:
        remove = False
    if remove:
        shutil.rmtree(home)
        logger.info("removed %s", home)
    else:
        logger.info("kept %s", home)
    return 0


def _list(locations: Locations) -> int:
    for path in sorted(locations.config.glob("*.json")):
        name = path.stem
        try:
            sandbox = _load(locations, name)
        except SandboxError as error:
            logger.warning("%s", error)
            continue
        extras = "".join(
            f", {key}" for key in ("gpu", "audio", "input", "fhs") if getattr(sandbox, key)
        )
        print(f"{name}: network {sandbox.network}, display {sandbox.display}{extras}")
    return 0


def _settings_flags(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("name")
    parser.add_argument("--command", help="what it runs; '' for none")
    parser.add_argument("--home", help="its home (default ~/.local/share/sandboxes/NAME)")
    parser.add_argument(
        "--bind", dest="binds", action="append", metavar="PATH", help="a path it can change"
    )
    parser.add_argument(
        "--ro-bind", dest="ro_binds", action="append", metavar="PATH", help="a path it can read"
    )
    parser.add_argument("--network", help="none, host or a vpn namespace")
    parser.add_argument("--display", choices=_DISPLAYS)
    for flag in ("gpu", "audio", "input", "fhs", "desktop"):
        parser.add_argument(f"--{flag}", action=argparse.BooleanOptionalAction)
    parser.add_argument("--yes", action="store_true", help="ask nothing, keep the rest")


def _installable(spec: str) -> str:
    if "#" in spec or spec.startswith(("/", ".")):
        return spec
    return f"nixpkgs#{spec}"


def _nix_profile(settings: Settings, profile: Path, action: str, args: Sequence[str]) -> int:
    result = subprocess.run(
        [
            settings.nix,
            "--extra-experimental-features",
            "nix-command flakes",
            "profile",
            action,
            "--profile",
            str(profile),
            *args,
        ]
    )
    return result.returncode


def _add(arguments: argparse.Namespace, locations: Locations) -> int:
    _load(locations, arguments.name)
    settings = Settings.load(_SETTINGS)
    profile = locations.profile(arguments.name)
    profile.parent.mkdir(parents=True, exist_ok=True)
    installables = [_installable(pkg) for pkg in arguments.packages]
    return _nix_profile(settings, profile, "add", installables)


def _remove(arguments: argparse.Namespace, locations: Locations) -> int:
    _load(locations, arguments.name)
    settings = Settings.load(_SETTINGS)
    profile = locations.profile(arguments.name)
    if not profile.exists():
        raise SandboxError(f"{arguments.name} has no added packages")
    return _nix_profile(settings, profile, "remove", arguments.packages)


def _packages(arguments: argparse.Namespace, locations: Locations) -> int:
    _load(locations, arguments.name)
    settings = Settings.load(_SETTINGS)
    declarative = settings.packages.get(arguments.name)
    if declarative and os.path.isdir(declarative):
        print(f"Declarative (my.sandbox.packages.{arguments.name}): {declarative}")
    profile = locations.profile(arguments.name)
    if not profile.exists():
        if not declarative:
            print(f"{arguments.name}: no packages installed")
        return 0
    return _nix_profile(settings, profile, "list", [])


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="sandbox", description="Run a program that only sees its own home (sandbox(1))."
    )
    commands = parser.add_subparsers(dest="subcommand", required=True)
    run = commands.add_parser("run", help="run a sandbox's program")
    run.add_argument("name")
    run.add_argument("arguments", nargs="*", help="[--exec COMMAND] ARG...")
    commands.add_parser("list", help="the sandboxes")
    _settings_flags(commands.add_parser("create", help="make a sandbox"))
    _settings_flags(commands.add_parser("edit", help="change a sandbox"))
    delete = commands.add_parser("delete", help="remove a sandbox")
    delete.add_argument("name")
    delete.add_argument("--yes", action="store_true", help="remove its home too")
    delete.add_argument("--keep-home", action="store_true")
    add = commands.add_parser("add", help="install Nix packages into a sandbox")
    add.add_argument("name")
    add.add_argument("packages", nargs="+", metavar="PKG", help="package name (nixpkgs#PKG) or flake ref")
    remove = commands.add_parser("remove", help="remove Nix packages from a sandbox")
    remove.add_argument("name")
    remove.add_argument("packages", nargs="+", metavar="PKG", help="package name or profile index")
    packages = commands.add_parser("packages", help="list Nix packages in a sandbox")
    packages.add_argument("name")
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    logging.basicConfig(level=logging.INFO, format="sandbox: %(message)s")
    argv = list(sys.argv[1:] if argv is None else argv)
    parser = _parser()
    passed: list[str] = []
    if argv[:1] == ["run"] and len(argv) > 2:
        argv, passed = argv[:2], argv[2:]
    arguments = parser.parse_args(argv)
    try:
        locations = Locations.from_environment()
        if arguments.subcommand == "run":
            return _run(arguments.name, passed or arguments.arguments, locations)
        if arguments.subcommand == "list":
            return _list(locations)
        if arguments.subcommand == "create":
            return _create(arguments, locations)
        if arguments.subcommand == "edit":
            return _edit(arguments, locations)
        if arguments.subcommand == "add":
            return _add(arguments, locations)
        if arguments.subcommand == "remove":
            return _remove(arguments, locations)
        if arguments.subcommand == "packages":
            return _packages(arguments, locations)
        return _delete(arguments, locations)
    except SandboxError as error:
        logger.error("%s", error)
        return 1
    except (_Interrupted, KeyboardInterrupt):
        return 130


if __name__ == "__main__":
    sys.exit(main())
