import argparse
import base64
import binascii
import ipaddress
import json
import logging
import os
import pwd
import re
import shutil
import subprocess
import sys
import tempfile
import time
from collections.abc import Sequence
from dataclasses import dataclass, field
from pathlib import Path

logger = logging.getLogger("vpn-netns")

_CONFIG_DIR = Path("@configDir@")
_STATE_DIR = Path("@state@")
_TAILSCALE_STATE_DIR = Path("@tailscaleState@")
_HIDE_FILE = Path("@hide@")
_SYSTEMCTL = "@systemctl@"
_PATH = "@path@"
_IP = "@ip@"
_WG = "@wg@"
_WG_QUICK = "@wgQuick@"
_NFT = "@nft@"
_NSENTER = "@nsenter@"
_UNSHARE = "@unshare@"
_SETPRIV = "@setpriv@"
_MOUNT = "@mount@"
_OPENCONNECT = "@openconnect@"
_TAILSCALE = "@tailscale@"
_UNIT_DIR = Path("/etc/systemd/system")

_SELF = os.path.abspath(sys.argv[0])
_NAME = re.compile(r"[a-z0-9][a-z0-9-]{0,11}")
_DNS_ENTRY = re.compile(r"[^\s#;]+")
_NAMESERVER = re.compile(r"[0-9.]+|.*:.*")
_TYPES = ("wireguard", "globalprotect", "tailscale")
_TYPES_WITH_CONFIG = ("wireguard", "globalprotect")
_DEFAULT_DNS = {"tailscale": ["100.100.100.100"]}
_HOST_RESOLVERS = ("/run/nscd", "/run/systemd/resolve")
_TAILSCALED_WAIT_SECONDS = 10.0
_LAN_WAIT_SECONDS = 10.0
_LAN_NETWORKS = tuple(
    ipaddress.IPv4Network(network) for network in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")
)
_VPNC_REASON = "reason"
_KILL_SWITCH = """table inet vpn-netns {
  chain output {
    type filter hook output priority filter; policy accept;
    oifname "uplink" meta skuid != 0 drop
  }
}
"""


class VpnError(Exception):
    """A problem that stops the command, with a message for the user."""


@dataclass(slots=True)
class Namespace:
    name: str
    type: str
    dns: list[str]
    lan: list[str] = field(default_factory=list)


@dataclass(slots=True)
class Prompter:
    interactive: bool

    def ask(self, question: str, default: str = "") -> str:
        if not self.interactive:
            return default
        shown = f" [{default}]" if default else ""
        answer = input(f"{question}{shown}: ").strip()
        return answer or default

    def choose(self, question: str, choices: Sequence[str], default: str = "") -> str:
        while True:
            answer = self.ask(f"{question} ({', '.join(choices)})", default)
            if answer in choices:
                return answer
            if not self.interactive:
                raise VpnError(f"--{question} is needed: one of {', '.join(choices)}")
            print(f"one of {', '.join(choices)}")

    def confirm(self, question: str) -> bool:
        return self.ask(f"{question} [y/N]").lower() in ("y", "yes")


def _settings_path(name: str) -> Path:
    return _CONFIG_DIR / f"{name}.json"


def _config_path(name: str) -> Path:
    return _CONFIG_DIR / f"{name}.conf"


def _netns(name: str) -> str:
    return f"vpn-{name}"


def _netns_path(name: str) -> Path:
    return Path("/run/netns") / _netns(name)


def _socket(name: str) -> Path:
    return _STATE_DIR / name / "tailscaled.sock"


def _units(name: str) -> list[str]:
    return [
        f"vpn-netns@{name}.service",
        f"vpn-netns-uplink@{name}.service",
        f"vpn-netns-tailscaled@{name}.service",
    ]


def _lan_unit(name: str) -> str:
    return f"vpn-netns-lan@{name}.service"


def _stop(name: str) -> None:
    if not _systemctl("stop", *_units(name), _lan_unit(name)):
        raise VpnError(f"{name}: couldn't stop namespace services, settings unchanged")


def _check_lan(entries: object) -> list[str]:
    if not isinstance(entries, list) or not all(isinstance(entry, str) for entry in entries):
        raise VpnError("lan: expected a list of IPv4 addresses or CIDRs")
    targets = []
    for entry in entries:
        try:
            network = ipaddress.IPv4Network(entry, strict=False)
        except ValueError:
            raise VpnError(f"lan: {entry!r} isn't an IPv4 address or CIDR") from None
        if not any(network.subnet_of(private) for private in _LAN_NETWORKS):
            raise VpnError(f"lan: {entry!r} must be within an RFC1918 range")
        target = str(network)
        if target not in targets:
            targets.append(target)
    return targets


def _check_name(name: str) -> str:
    if not _NAME.fullmatch(name):
        raise VpnError(f"{name}: names are up to 12 of a-z, 0-9 and -")
    return name


def _check_owned_by_root(path: Path) -> None:
    status = path.stat()
    if status.st_uid != 0 or status.st_mode & 0o022:
        raise VpnError(
            f"{path} isn't root's alone (owned by root, only root may write), not using it"
        )


def _require_root(command: str) -> None:
    if os.getuid() != 0:
        raise VpnError(f"{command} needs root: sudo vpn-netns {command}")


def _run(*command: str, input: bytes | None = None) -> None:
    subprocess.run(command, check=True, input=input)


def _inside(name: str, *command: str, input: bytes | None = None) -> None:
    _run(_NSENTER, f"--net={_netns_path(name)}", *command, input=input)


def _systemctl(*arguments: str) -> bool:
    return subprocess.run([_SYSTEMCTL, *arguments], check=False).returncode == 0


def _load(name: str) -> Namespace:
    _check_name(name)
    settings = _settings_path(name)
    if not _CONFIG_DIR.is_dir() or not settings.is_file():
        raise VpnError(f"no vpn namespace called {name} (see vpn-netns list)")
    _check_owned_by_root(_CONFIG_DIR)
    _check_owned_by_root(settings)
    try:
        values = json.loads(settings.read_text())
    except json.JSONDecodeError as error:
        raise VpnError(f"{settings}: {error}") from error
    namespace_type = values.get("type")
    if namespace_type not in _TYPES:
        raise VpnError(f"{name}: unknown type {namespace_type}")
    dns = values.get("dns", [])
    if not isinstance(dns, list) or not all(isinstance(entry, str) for entry in dns):
        raise VpnError(f"{settings}: dns is a list of strings")
    return Namespace(name=name, type=namespace_type, dns=dns, lan=_check_lan(values.get("lan", [])))


def _names() -> list[str]:
    if not _CONFIG_DIR.is_dir():
        return []
    _check_owned_by_root(_CONFIG_DIR)
    names = []
    for settings in sorted(_CONFIG_DIR.glob("*.json")):
        if _NAME.fullmatch(settings.stem):
            names.append(settings.stem)
        else:
            logger.warning("%s: not a namespace name, ignoring it", settings)
    return names


def _needs_config(namespace: Namespace) -> None:
    if namespace.type not in _TYPES_WITH_CONFIG:
        return
    config = _config_path(namespace.name)
    try:
        mode = config.stat().st_mode
    except FileNotFoundError:
        raise VpnError(f"{namespace.name}: no config at {config}, not setting it up") from None
    if mode & 0o077:
        raise VpnError(f"{namespace.name}: {config} is readable by others, chmod 600 it")


def _sections(text: str) -> list[tuple[str, dict[str, list[str]]]]:
    sections: list[tuple[str, dict[str, list[str]]]] = [("", {})]
    for line in text.splitlines():
        if line.lstrip().startswith("["):
            sections.append((re.sub(r"[][\s]", "", line).lower(), {}))
            continue
        key, separator, value = line.split("#", 1)[0].partition("=")
        if not separator:
            continue
        parts = (re.sub(r"\s", "", part) for part in value.split(","))
        values = sections[-1][1].setdefault(re.sub(r"\s", "", key).lower(), [])
        values.extend(part for part in parts if part)
    return sections


def _interface_values(config: Path, key: str) -> list[str]:
    return [
        value
        for section, values in _sections(config.read_text())
        if section == "interface"
        for value in values.get(key.lower(), [])
    ]


def _write_resolv(name: str, entries: Sequence[str]) -> None:
    nameservers = [entry for entry in entries if _NAMESERVER.fullmatch(entry)]
    search = [entry for entry in entries if not _NAMESERVER.fullmatch(entry)]
    lines = [f"nameserver {entry}\n" for entry in nameservers]
    if search:
        lines.append(f"search {' '.join(search)}\n")
    with open(_STATE_DIR / name / "resolv.conf", "w") as resolv:
        resolv.writelines(lines)
    if not nameservers:
        logger.warning("%s has no dns server, names won't resolve in it", name)


def _setup_wireguard(namespace: Namespace) -> None:
    name = namespace.name
    config = _config_path(name)
    device = f"wg-{name}"
    _run(_IP, "link", "add", device, "type", "wireguard")
    try:
        stripped = subprocess.run(
            [_WG_QUICK, "strip", str(config)], check=True, stdout=subprocess.PIPE
        ).stdout
        _run(_WG, "setconf", device, "/dev/stdin", input=stripped)
    except subprocess.CalledProcessError:
        subprocess.run([_IP, "link", "delete", device], check=False)
        raise
    try:
        _run(_IP, "link", "set", device, "netns", _netns(name))
    except subprocess.CalledProcessError:
        subprocess.run([_IP, "link", "delete", device], check=False)
        raise
    addresses = _interface_values(config, "Address")
    for address in addresses:
        _inside(name, _IP, "address", "add", address, "dev", device)
    mtus = _interface_values(config, "MTU")
    _inside(name, _IP, "link", "set", device, "mtu", mtus[0] if mtus else "1420", "up")
    _inside(name, _IP, "route", "add", "default", "dev", device)
    if any(":" in address for address in addresses):
        _inside(name, _IP, "-6", "route", "add", "default", "dev", device)
    _write_resolv(name, namespace.dns or _interface_values(config, "DNS"))


def _setup_tailscale(namespace: Namespace) -> None:
    _write_resolv(namespace.name, namespace.dns or _DEFAULT_DNS["tailscale"])
    _inside(namespace.name, _NFT, "-f", "-", input=_KILL_SWITCH.encode())


def _lan_policy(namespace: Namespace) -> None:
    name = namespace.name
    _inside(name, _IP, "-4", "route", "replace", "unreachable", "default", "table", "100")
    rules = json.loads(
        subprocess.run(
            [
                _NSENTER,
                f"--net={_netns_path(name)}",
                _IP,
                "-j",
                "-4",
                "rule",
                "show",
                "priority",
                "100",
            ],
            check=True,
            capture_output=True,
            text=True,
        ).stdout
    )
    policies = set()
    for rule in rules:
        destination = rule.get("dst", "0.0.0.0/0")
        if "dstlen" in rule:
            destination = f"{destination}/{rule['dstlen']}"
        network = ipaddress.IPv4Network(destination, strict=False)
        policies.add((str(rule.get("table")), str(network)))
    for target in namespace.lan:
        if ("100", target) not in policies:
            _inside(
                name, _IP, "-4", "rule", "add", "priority", "100", "to", target, "lookup", "100"
            )


def _setup_lan_filter(namespace: Namespace) -> None:
    rules = [f'    oifname "lan" ip daddr {target} accept' for target in namespace.lan]
    rules.append('    oifname "lan" drop')
    entries = "\n".join(rules)
    firewall = (
        "table inet vpn-netns-lan {\n  chain output {\n"
        "    type filter hook output priority filter; policy accept;\n"
        f"{entries}\n  }}\n}}\n"
    )
    _inside(namespace.name, _NFT, "-f", "-", input=firewall.encode())
    if namespace.lan:
        _lan_policy(namespace)


def _lan_setup(name: str) -> None:
    _require_root("lan")
    namespace = _load(name)
    if not namespace.lan:
        raise VpnError(f"{name}: lan is off")
    try:
        deadline = time.monotonic() + _LAN_WAIT_SECONDS
        while True:
            result = subprocess.run(
                [_NSENTER, f"--net={_netns_path(name)}", _IP, "link", "show", "dev", "lan"],
                check=False,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if result.returncode == 0:
                break
            if time.monotonic() >= deadline:
                raise VpnError(f"{name}: timed out waiting for lan TAP")
            time.sleep(0.2)
        _lan_policy(namespace)
        _inside(
            name, _IP, "-4", "address", "replace", "192.0.2.2/30", "dev", "lan", "noprefixroute"
        )
        _inside(name, _IP, "link", "set", "lan", "up")
        for target in namespace.lan:
            _inside(
                name,
                _IP,
                "-4",
                "route",
                "replace",
                target,
                "via",
                "192.0.2.1",
                "dev",
                "lan",
                "onlink",
                "table",
                "100",
            )
    except (VpnError, subprocess.CalledProcessError, OSError):
        _lan_teardown(name)
        raise


def _lan_teardown(name: str) -> None:
    _require_root("lan")
    _check_name(name)
    result = subprocess.run(
        [_NSENTER, f"--net={_netns_path(name)}", _IP, "link", "delete", "dev", "lan"],
        check=False,
        stderr=subprocess.DEVNULL,
    )
    if result.returncode != 0 and _netns_path(name).exists():
        links = json.loads(
            subprocess.run(
                [_NSENTER, f"--net={_netns_path(name)}", _IP, "-j", "link", "show"],
                check=True,
                capture_output=True,
                text=True,
            ).stdout
        )
        if any(link.get("ifname") == "lan" for link in links):
            raise VpnError(f"{name}: couldn't remove lan TAP")


def setup(name: str) -> None:
    namespace = _load(name)
    _needs_config(namespace)
    teardown(name)
    (_STATE_DIR / name).mkdir(parents=True, exist_ok=True)
    (_STATE_DIR / name / "resolv.conf").write_text("")
    _run(_IP, "netns", "add", _netns(name))
    _inside(name, _IP, "link", "set", "lo", "up")
    try:
        _setup_lan_filter(namespace)
        if namespace.type == "wireguard":
            _setup_wireguard(namespace)
        elif namespace.type == "tailscale":
            _setup_tailscale(namespace)
    except (subprocess.CalledProcessError, OSError) as error:
        teardown(name)
        raise VpnError(f"{name}: setup failed") from error


def teardown(name: str) -> None:
    _check_name(name)
    subprocess.run([_IP, "netns", "delete", _netns(name)], check=False, stderr=subprocess.DEVNULL)
    shutil.rmtree(_STATE_DIR / name, ignore_errors=True)


def _exec(name: str, arguments: list[str]) -> None:
    env_file = ""
    if arguments[:1] == ["--env-file"]:
        if len(arguments) < 2:
            raise VpnError("exec: --env-file needs a file")
        env_file = arguments[1]
        arguments = arguments[2:]
    if arguments[:1] == ["--"]:
        arguments = arguments[1:]
    if not arguments:
        raise VpnError(f"exec {name}: no command")
    _load(name)
    if not _netns_path(name).exists():
        raise VpnError(f"{name} isn't up (systemctl status vpn-netns@{name})")
    uid = os.environ.get("SUDO_UID", "")
    gid = os.environ.get("SUDO_GID", "")
    if not (uid.isascii() and uid.isdigit() and gid.isascii() and gid.isdigit()):
        raise VpnError("exec is for vpn-run, through sudo")
    os.execv(
        _NSENTER,
        [
            _NSENTER,
            f"--net={_netns_path(name)}",
            _UNSHARE,
            "--mount",
            "--propagation",
            "slave",
            _SELF,
            "_inside",
            name,
            uid,
            gid,
            env_file,
            "--",
            *arguments,
        ],
    )


def _home(uid: str) -> str:
    try:
        return pwd.getpwuid(int(uid)).pw_dir
    except KeyError:
        return ""


def _hide(path: str, uid: str) -> None:
    if path.startswith("~/"):
        path = f"{_home(uid)}/{path.removeprefix('~/')}"
    path = path.replace("%u", uid)
    if os.path.realpath(path) != path:
        return
    if os.path.isdir(path):
        _run(_MOUNT, "-t", "tmpfs", "-o", "ro,mode=755", "tmpfs", path)
    elif os.path.exists(path):
        _run(_MOUNT, "--bind", "/dev/null", path)


def _inside_namespace(name: str, uid: str, gid: str, env_file: str, command: list[str]) -> None:
    for resolver in _HOST_RESOLVERS:
        if os.path.isdir(resolver):
            _run(_MOUNT, "-t", "tmpfs", "-o", "ro,mode=755", "tmpfs", resolver)
    for path in json.loads(_HIDE_FILE.read_text()):
        _hide(path, uid)
    _run(_MOUNT, "--bind", str(_STATE_DIR / name / "resolv.conf"), "/etc/resolv.conf")
    for socket in sorted(_STATE_DIR.glob("*/tailscaled.sock")):
        if socket.exists():
            _run(_MOUNT, "--bind", "/dev/null", str(socket))
    user_step = [_SELF, "_environment", env_file, "--"] if env_file else []
    if uid == str(os.getuid()) and gid == str(os.getgid()):
        os.execv(_SETPRIV, [_SETPRIV, "--no-new-privs", "--", *user_step, *command])
    try:
        pwd.getpwuid(int(uid))
        groups = "--init-groups"
    except KeyError:
        groups = "--clear-groups"
    os.execv(
        _SETPRIV,
        [
            _SETPRIV,
            f"--reuid={uid}",
            f"--regid={gid}",
            groups,
            "--inh-caps=-all",
            "--no-new-privs",
            "--",
            *user_step,
            *command,
        ],
    )


def _environment(env_file: str, command: list[str]) -> None:
    contents = Path(env_file).read_bytes()
    Path(env_file).unlink(missing_ok=True)
    environment: dict[bytes, bytes] = {}
    for entry in contents.split(b"\0"):
        key, separator, value = entry.partition(b"=")
        if separator:
            environment[key] = value
    try:
        os.execvpe(command[0], command, environment)
    except OSError as error:
        logger.error("%s: %s", command[0], error.strerror)
        raise SystemExit(127) from error


def _vpnc(name: str) -> None:
    namespace = _load(name)
    if os.environ.get(_VPNC_REASON) != "connect":
        return
    device = os.environ["TUNDEV"]
    ipv6 = os.environ.get("INTERNAL_IP6_NETMASK", "")
    _run(_IP, "link", "set", device, "netns", _netns(name))
    _inside(name, _IP, "address", "add", f"{os.environ['INTERNAL_IP4_ADDRESS']}/32", "dev", device)
    if ipv6:
        _inside(name, _IP, "-6", "address", "add", ipv6, "dev", device)
    mtu = os.environ.get("INTERNAL_IP4_MTU") or "1400"
    _inside(name, _IP, "link", "set", device, "mtu", mtu, "up")
    _inside(name, _IP, "route", "replace", "default", "dev", device)
    if ipv6:
        _inside(name, _IP, "-6", "route", "replace", "default", "dev", device)
    dns = namespace.dns
    if not dns:
        variables = ("INTERNAL_IP4_DNS", "INTERNAL_IP6_DNS", "CISCO_DEF_DOMAIN")
        dns = [entry for variable in variables for entry in os.environ.get(variable, "").split()]
    _write_resolv(name, dns)


def _connect(name: str, arguments: list[str]) -> None:
    namespace = _load(name)
    if namespace.type != "globalprotect":
        raise VpnError(f"{name} isn't a globalprotect namespace")
    _needs_config(namespace)
    if not _netns_path(name).exists():
        raise VpnError(f"{name} isn't up (systemctl status vpn-netns@{name})")
    os.execv(
        _OPENCONNECT,
        [
            _OPENCONNECT,
            "--protocol=gp",
            f"--config={_config_path(name)}",
            f"--interface=gp-{name}",
            f"--script={_SELF} _vpnc {name}",
            *arguments,
        ],
    )


def _tailscale(name: str, arguments: list[str]) -> None:
    namespace = _load(name)
    if namespace.type != "tailscale":
        raise VpnError(f"{name} isn't a tailscale namespace")
    arguments = _tailscale_arguments(name, arguments)
    os.execv(_TAILSCALE, [_TAILSCALE, f"--socket={_socket(name)}", *arguments])


def _tailscale_arguments(name: str, arguments: list[str]) -> list[str]:
    if any(argument in ("--help", "-help", "-h") for argument in arguments):
        return arguments
    position = 0
    while position < len(arguments) and arguments[position].startswith("-"):
        position += 2 if arguments[position] in ("--socket", "-socket") else 1
    if position >= len(arguments) or arguments[position] not in ("up", "login"):
        return arguments
    _check_tailscale_startup(name)
    options = position + 1
    flags = arguments[options:]
    if not any(argument.partition("=")[0] in ("--timeout", "-timeout") for argument in flags):
        return [*arguments[:options], "--timeout=120s", *arguments[options:]]
    return arguments


def _check_tailscale_startup(name: str) -> None:
    for unit in _units(name):
        if not _systemctl("is-active", "--quiet", unit):
            raise VpnError(f"{name}: {unit} isn't active, check systemctl status {unit}")
    if not _wait_for_tailscaled(name):
        unit = _units(name)[2]
        raise VpnError(
            f"{name}: tailscaled socket timed out, check systemctl status {unit}, "
            f"then log in with sudo vpn-netns tailscale {name} up"
        )


def _tunnel_device(name: str) -> str | None:
    links = subprocess.run(
        [_NSENTER, f"--net={_netns_path(name)}", _IP, "-o", "link", "show"],
        check=False,
        capture_output=True,
        text=True,
    ).stdout
    for line in links.splitlines():
        fields = line.split(": ")
        if len(fields) < 2:
            continue
        device = fields[1].split("@", 1)[0]
        if device not in ("lo", "uplink", "lan"):
            return device
    return None


def _state(namespace: Namespace) -> str:
    if _netns_path(namespace.name).exists():
        if _tunnel_device(namespace.name):
            return "connected"
        return "up, not connected"
    config = _config_path(namespace.name)
    if namespace.type in _TYPES_WITH_CONFIG and not config.exists():
        return f"no config at {config}"
    return "down"


def _list(command: str) -> None:
    _require_root(command)
    for name in _names():
        try:
            namespace = _load(name)
        except VpnError as error:
            logger.error("%s", error)
            continue
        print(f"{name}: {_state(namespace)} ({namespace.type})")


def _generate(unit_dir: Path) -> None:
    try:
        names = _names()
    except (VpnError, OSError) as error:
        logger.error("%s", error)
        return
    for name in names:
        try:
            namespace = _load(name)
        except (VpnError, OSError) as error:
            logger.error("%s", error)
            continue
        service, uplink, tailscaled = _units(name)
        wanted = [(unit_dir / "multi-user.target.wants", service)]
        if namespace.type == "tailscale":
            wanted += [(unit_dir / f"{service}.wants", unit) for unit in (uplink, tailscaled)]
        if namespace.lan:
            wanted.append((unit_dir / f"{service}.wants", _lan_unit(name)))
        for wants_dir, unit in wanted:
            wants_dir.mkdir(parents=True, exist_ok=True)
            template = re.sub(r"@[^.]*\.", "@.", unit)
            (wants_dir / unit).symlink_to(_UNIT_DIR / template)


def _prepare_config_dir() -> None:
    if not _CONFIG_DIR.exists():
        _CONFIG_DIR.mkdir(mode=0o700, parents=True)
        os.chmod(_CONFIG_DIR, 0o700)
    _check_owned_by_root(_CONFIG_DIR)


def _check_dns(entries: Sequence[str]) -> list[str]:
    dns = [entry for entry in entries if entry]
    for entry in dns:
        if not _DNS_ENTRY.fullmatch(entry):
            raise VpnError(f"dns: {entry!r} isn't an address or a domain")
    return dns


def _ask_dns(prompter: Prompter, default: Sequence[str]) -> list[str]:
    answer = prompter.ask(
        "dns servers and search domains instead of the vpn's (- for the vpn's)", " ".join(default)
    )
    return _check_dns([] if answer == "-" else answer.split())


def _stage_config(name: str, namespace_type: str, source: Path) -> Path:
    try:
        contents = source.read_bytes()
    except OSError as error:
        raise VpnError(f"can't read {source}: {error.strerror}") from error
    staging = Path(tempfile.mkdtemp(prefix=".import-", dir=_CONFIG_DIR))
    staged = staging / f"{name}.conf"
    descriptor = os.open(staged, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(descriptor, "wb") as config:
        config.write(contents)
    if namespace_type == "wireguard":
        try:
            _check_wireguard(source, staged)
        except VpnError:
            shutil.rmtree(staging)
            raise
    return staged


def _is_key(values: list[str] | None) -> bool:
    if values is None or len(values) != 1:
        return False
    try:
        return len(base64.b64decode(values[0], validate=True)) == 32
    except binascii.Error:
        return False


def _wireguard_problem(staged: Path) -> str | None:
    stripped = subprocess.run(
        [_WG_QUICK, "strip", str(staged)], check=False, capture_output=True, text=True
    )
    if stripped.returncode != 0:
        return stripped.stderr.strip()
    sections = _sections(stripped.stdout)
    interfaces = [values for section, values in sections if section == "interface"]
    peers = [values for section, values in sections if section == "peer"]
    if len(interfaces) != 1 or not _is_key(interfaces[0].get("privatekey")):
        return "no [Interface] with a PrivateKey"
    if not peers or not all(_is_key(peer.get("publickey")) for peer in peers):
        return "no [Peer] with a PublicKey"
    if not _interface_values(staged, "Address"):
        return "no Address in [Interface]"
    return None


def _check_wireguard(source: Path, staged: Path) -> None:
    problem = _wireguard_problem(staged)
    if problem is not None:
        raise VpnError(f"{source} isn't a wg-quick config: {problem}")


def _install_config(name: str, staged: Path) -> None:
    os.replace(staged, _config_path(name))
    staged.parent.rmdir()


def _write_settings(namespace: Namespace) -> None:
    contents = json.dumps(
        {"type": namespace.type, "dns": namespace.dns, "lan": _check_lan(namespace.lan)},
        indent=2,
    )
    contents += "\n"
    descriptor, temporary = tempfile.mkstemp(prefix=".settings-", dir=_CONFIG_DIR)
    with os.fdopen(descriptor, "w") as settings:
        settings.write(contents)
    os.replace(temporary, _settings_path(namespace.name))


def _start(namespace: Namespace) -> bool:
    if not _systemctl("daemon-reload"):
        logger.error("%s: couldn't reload namespace services", namespace.name)
        return False
    units = _units(namespace.name) if namespace.type == "tailscale" else _units(namespace.name)[:1]
    if namespace.lan:
        units = [*units, _lan_unit(namespace.name)]
    if _systemctl("start", *units):
        return True
    logger.error("%s didn't start: systemctl status %s", namespace.name, " ".join(units))
    return False


def _wait_for_tailscaled(name: str) -> bool:
    deadline = time.monotonic() + _TAILSCALED_WAIT_SECONDS
    while not _socket(name).exists():
        if time.monotonic() > deadline:
            return False
        time.sleep(0.2)
    return True


def _tailscale_command(name: str, *arguments: str, capture: bool = False) -> str:
    command = _tailscale_arguments(name, list(arguments))
    result = subprocess.run(
        [_TAILSCALE, f"--socket={_socket(name)}", *command],
        check=False,
        stdout=subprocess.PIPE if capture else None,
        text=True,
    )
    if result.returncode != 0:
        raise VpnError(f"{name}: tailscale {' '.join(arguments)} failed")
    return result.stdout or ""


def _wait_for_tailscale_ready(name: str) -> None:
    deadline = time.monotonic() + _TAILSCALED_WAIT_SECONDS
    while time.monotonic() <= deadline:
        result = subprocess.run(
            [_TAILSCALE, f"--socket={_socket(name)}", "status", "--json"],
            check=False,
            capture_output=True,
            text=True,
        )
        if result.returncode == 0:
            try:
                status = json.loads(result.stdout)
            except ValueError:
                status = {}
            state = status.get("BackendState")
            if state == "Running" and status.get("Peer"):
                return
            if state in ("NeedsLogin", "NeedsMachineAuth", "Stopped"):
                return
        time.sleep(0.2)


def _tailscale_exit_nodes(name: str) -> str | None:
    _wait_for_tailscale_ready(name)
    result = subprocess.run(
        [_TAILSCALE, f"--socket={_socket(name)}", "exit-node", "list"],
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode == 0:
        return result.stdout or ""
    output = f"{result.stdout or ''}\n{result.stderr or ''}".strip()
    if "no exit nodes found" in output.lower():
        return None
    raise VpnError(f"{name}: tailscale exit-node list failed" + (f": {output}" if output else ""))


def _tailscale_login(name: str, prompter: Prompter, exit_node: str | None, *, log_in: bool) -> None:
    if not log_in and exit_node is None and not prompter.interactive:
        return
    if log_in:
        _tailscale_command(name, "up")
    else:
        _check_tailscale_startup(name)
    if exit_node is None and prompter.interactive:
        nodes = _tailscale_exit_nodes(name)
        print(nodes if nodes is not None else "no exit nodes found\n", end="")
        question = "exit node (empty for none)" if log_in else "exit node (empty to keep it)"
        exit_node = prompter.ask(question) or None
        if exit_node == "none":
            exit_node = ""
    if exit_node is not None:
        _tailscale_command(name, "set", f"--exit-node={exit_node}")


def _ask_config(prompter: Prompter, namespace_type: str, *, keep: bool) -> Path | None:
    kind = "wg-quick" if namespace_type == "wireguard" else "openconnect"
    question = f"{kind} config to import" + (" (empty to keep the current one)" if keep else "")
    answer = prompter.ask(question)
    return Path(answer) if answer else None


def _create(arguments: argparse.Namespace) -> bool:
    _require_root("create")
    name = _check_name(arguments.name)
    _prepare_config_dir()
    if _settings_path(name).exists():
        raise VpnError(f"{name} already exists (vpn-netns edit {name})")
    prompter = Prompter(interactive=sys.stdin.isatty() and not arguments.yes)
    namespace_type = arguments.type or prompter.choose("type", _TYPES)
    source = arguments.config
    if namespace_type in _TYPES_WITH_CONFIG and source is None:
        source = _ask_config(prompter, namespace_type, keep=False)
        if source is None:
            raise VpnError(f"{name}: a {namespace_type} namespace needs --config FILE")
    if arguments.dns is not None:
        dns = _check_dns(arguments.dns)
    else:
        dns = _ask_dns(prompter, _DEFAULT_DNS.get(namespace_type, []))
    namespace = Namespace(name=name, type=namespace_type, dns=dns)
    if namespace_type in _TYPES_WITH_CONFIG and source is not None:
        _install_config(name, _stage_config(name, namespace_type, source))
    _write_settings(namespace)
    logger.info("%s: created", name)
    if not _start(namespace):
        return False
    if namespace_type == "tailscale":
        _tailscale_login(name, prompter, arguments.exit_node, log_in=True)
    return True


def _edit(arguments: argparse.Namespace) -> bool:
    _require_root("edit")
    current = _load(arguments.name)
    name = current.name
    prompter = Prompter(interactive=sys.stdin.isatty() and not arguments.yes)
    namespace_type = arguments.type or prompter.choose("type", _TYPES, current.type)
    source = arguments.config
    if namespace_type in _TYPES_WITH_CONFIG and source is None:
        keep = namespace_type == current.type and _config_path(name).exists()
        source = _ask_config(prompter, namespace_type, keep=keep)
        if source is None and not keep:
            raise VpnError(f"{name}: a {namespace_type} namespace needs --config FILE")
    if arguments.dns is not None:
        dns = _check_dns(arguments.dns)
    else:
        same_type = namespace_type == current.type
        default = current.dns if same_type else _DEFAULT_DNS.get(namespace_type, [])
        dns = _ask_dns(prompter, default)
    namespace = Namespace(name=name, type=namespace_type, dns=dns, lan=current.lan)
    staged = None
    if namespace_type in _TYPES_WITH_CONFIG and source is not None:
        staged = _stage_config(name, namespace_type, source)
    _stop(name)
    if staged is not None:
        _install_config(name, staged)
    if namespace_type not in _TYPES_WITH_CONFIG:
        _config_path(name).unlink(missing_ok=True)
    _write_settings(namespace)
    logger.info("%s: changed", name)
    if not _start(namespace):
        return False
    if namespace_type == "tailscale":
        log_in = current.type != "tailscale"
        _tailscale_login(name, prompter, arguments.exit_node, log_in=log_in)
    return True


def _delete(arguments: argparse.Namespace) -> bool:
    _require_root("delete")
    name = _check_name(arguments.name)
    settings, config = _settings_path(name), _config_path(name)
    if not _CONFIG_DIR.is_dir() or not (settings.exists() or config.exists()):
        raise VpnError(f"no vpn namespace called {name} (see vpn-netns list)")
    _check_owned_by_root(_CONFIG_DIR)
    prompter = Prompter(interactive=sys.stdin.isatty() and not arguments.yes)
    if not arguments.yes:
        if not prompter.interactive:
            raise VpnError(f"delete {name}: --yes, or run it on a terminal")
        if not prompter.confirm(f"delete {name}?"):
            return False
    _stop(name)
    settings.unlink(missing_ok=True)
    config.unlink(missing_ok=True)
    _systemctl("daemon-reload")
    logger.info("%s: deleted", name)
    login = _TAILSCALE_STATE_DIR / name
    if login.exists() and (arguments.yes or prompter.confirm(f"remove its login in {login}?")):
        shutil.rmtree(login)
    return True


def _lan(arguments: argparse.Namespace) -> bool:
    _require_root("lan")
    namespace = _load(arguments.name)
    action = arguments.action
    if action == "list":
        print("\n".join(namespace.lan) if namespace.lan else "off")
        return True
    if action == "off":
        targets = []
    else:
        target = _check_lan([arguments.target])[0]
        if action == "allow":
            targets = _check_lan([*namespace.lan, target])
        else:
            targets = [entry for entry in namespace.lan if entry != target]
    _stop(namespace.name)
    namespace.lan = targets
    _write_settings(namespace)
    if not _start(namespace):
        return False
    logger.info("%s: lan %s", namespace.name, ", ".join(targets) if targets else "off")
    return True


def _internal(command: str, arguments: list[str]) -> int:
    if command == "_inside" and len(arguments) >= 5 and arguments[4] == "--":
        name, uid, gid, env_file = arguments[:4]
        _inside_namespace(name, uid, gid, env_file, arguments[5:])
    elif command == "_environment" and len(arguments) >= 2 and arguments[1] == "--":
        _environment(arguments[0], arguments[2:])
    elif command == "_vpnc" and len(arguments) == 1:
        _vpnc(arguments[0])
    elif command == "_generator" and arguments:
        _generate(Path(arguments[0]))
    elif command == "_lan_setup" and len(arguments) == 1:
        _lan_setup(arguments[0])
    elif command == "_lan_teardown" and len(arguments) == 1:
        _lan_teardown(arguments[0])
    else:
        logger.error("%s: bad arguments", command)
        return 2
    return 0


def _add_wizard_arguments(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("name")
    parser.add_argument("--type", choices=_TYPES)
    parser.add_argument("--config", type=Path, metavar="FILE", help="the config to import")
    parser.add_argument(
        "--dns", action="append", metavar="ADDRESS-OR-DOMAIN", help="instead of the vpn's"
    )
    parser.add_argument("--exit-node", metavar="HOST", help="tailscale's exit node")
    parser.add_argument("--yes", action="store_true", help="don't ask, take the defaults")


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="vpn-netns", description="Network namespaces whose only way out is a vpn"
    )
    commands = parser.add_subparsers(dest="command", required=True, metavar="COMMAND")
    for command in ("setup", "teardown"):
        commands.add_parser(command, help=f"{command} a namespace (its unit does)").add_argument(
            "name"
        )
    run = commands.add_parser(
        "exec",
        help="run a command in a namespace (vpn-run does)",
        usage="vpn-netns exec NAME [--env-file FILE] -- COMMAND [ARG...]",
    )
    run.add_argument("name")
    run.add_argument("arguments", nargs=argparse.REMAINDER)
    connect = commands.add_parser("connect", help="connect a globalprotect namespace")
    connect.add_argument("name")
    connect.add_argument("arguments", nargs=argparse.REMAINDER, metavar="OPENCONNECT-ARG")
    tailscale = commands.add_parser("tailscale", help="the tailscale cli in a namespace")
    tailscale.add_argument("name")
    tailscale.add_argument("arguments", nargs=argparse.REMAINDER, metavar="TAILSCALE-ARG")
    commands.add_parser("list", help="the namespaces and their state")
    commands.add_parser("status", help="the same as list")
    lan = commands.add_parser("lan", help="allow selected LAN destinations outside the vpn")
    lan.add_argument("name")
    lan_actions = lan.add_subparsers(dest="action", required=True)
    for action in ("allow", "remove", "revoke"):
        lan_actions.add_parser(action).add_argument("target", metavar="IP_OR_CIDR")
    for action in ("list", "off"):
        lan_actions.add_parser(action)
    _add_wizard_arguments(commands.add_parser("create", help="add a namespace"))
    _add_wizard_arguments(commands.add_parser("edit", help="change a namespace"))
    delete = commands.add_parser("delete", help="remove a namespace")
    delete.add_argument("name")
    delete.add_argument("--yes", action="store_true", help="don't ask")
    return parser


def _dispatch(arguments: argparse.Namespace) -> int:
    command = arguments.command
    if command == "setup":
        setup(arguments.name)
    elif command == "teardown":
        teardown(arguments.name)
    elif command == "exec":
        _exec(arguments.name, arguments.arguments)
    elif command in ("connect", "tailscale"):
        extra = arguments.arguments
        if extra[:1] == ["--"]:
            extra = extra[1:]
        if command == "connect":
            _connect(arguments.name, extra)
        else:
            _tailscale(arguments.name, extra)
    elif command in ("list", "status"):
        _list(command)
    elif command == "create":
        return 0 if _create(arguments) else 1
    elif command == "edit":
        return 0 if _edit(arguments) else 1
    elif command == "delete":
        return 0 if _delete(arguments) else 1
    elif command == "lan":
        return 0 if _lan(arguments) else 1
    return 0


def main(argv: Sequence[str] | None = None) -> int:
    arguments_list = list(sys.argv[1:] if argv is None else argv)
    logging.basicConfig(level=logging.INFO, format="vpn-netns: %(message)s")
    os.environ["PATH"] = f"{_PATH}:{os.environ.get('PATH', '')}"
    try:
        if arguments_list and arguments_list[0].startswith("_"):
            return _internal(arguments_list[0], arguments_list[1:])
        return _dispatch(_parser().parse_args(arguments_list))
    except VpnError as error:
        logger.error("%s", error)
        return 1
    except subprocess.CalledProcessError as error:
        logger.error("%s failed (exit %s)", Path(str(error.cmd[0])).name, error.returncode)
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
