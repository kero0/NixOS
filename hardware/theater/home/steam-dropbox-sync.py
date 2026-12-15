"""Sync Windows PC game folders in ~/Games/Dropbox into Steam with Proton enabled."""

import argparse
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import zlib
from pathlib import Path

DEFAULT_DROPBOX = Path.home() / "Games" / "Dropbox"
DEFAULT_STEAM_ROOT = Path.home() / ".local" / "share" / "Steam"
DEFAULT_PROTON_TOOL = os.environ.get("STEAM_DROPBOX_PROTON", "proton_experimental")
STABILITY_SECONDS = int(os.environ.get("STEAM_DROPBOX_STABILITY_SECS", "15"))

IGNORED_DIRS = {
    "_commonredist",
    "redist",
    "directx",
    "vcredist",
    "dotnet",
    "support",
    "installer",
    "installers",
    "__macosx",
    "extras",
}

IGNORED_EXE_RE = re.compile(
    r"^(?:"
    r"unins\d*|"
    r"uninstall.*|"
    r"setup.*|"
    r"vc_redist.*|"
    r"vcredist.*|"
    r"dxsetup.*|"
    r"ue\d*prereq.*|"
    r"unitycrashhandler.*|"
    r"crashreport.*|"
    r"crashpad.*|"
    r"crashhandler.*|"
    r"easyanticheat.*|"
    r"battleye.*|"
    r"redist.*|"
    r"updater.*|"
    r"dotnet.*|"
    r"ndp\d+.*"
    r")\.exe$",
    re.IGNORECASE,
)


def parse_binary_vdf(data: bytes) -> dict:
    """Parse Steam's binary VDF format (shortcuts.vdf)."""
    pos = 0
    length = len(data)

    def read_cstr() -> str:
        nonlocal pos
        end = data.index(b"\x00", pos)
        val = data[pos:end].decode("utf-8", errors="replace")
        pos = end + 1
        return val

    def read_map() -> dict:
        nonlocal pos
        result = {}
        while pos < length:
            tag = data[pos]
            pos += 1
            if tag == 0x08:
                break
            key = read_cstr()
            if tag == 0x00:
                result[key] = read_map()
            elif tag == 0x01:
                result[key] = read_cstr()
            elif tag == 0x02:
                (val,) = struct.unpack_from("<I", data, pos)
                pos += 4
                result[key] = val
            else:
                raise ValueError(
                    f"Unsupported binary VDF tag 0x{tag:02x} at offset {pos - 1}"
                )
        return result

    return read_map()


def dump_binary_vdf(obj: dict) -> bytes:
    """Serialize a dict back into Steam's binary VDF format."""
    out = bytearray()

    def write_map(mapping: dict) -> None:
        for key, value in mapping.items():
            key_bytes = key.encode("utf-8") + b"\x00"
            if isinstance(value, dict):
                out.append(0x00)
                out.extend(key_bytes)
                write_map(value)
            elif isinstance(value, str):
                out.append(0x01)
                out.extend(key_bytes)
                out.extend(value.encode("utf-8") + b"\x00")
            elif isinstance(value, int):
                out.append(0x02)
                out.extend(key_bytes)
                out.extend(struct.pack("<I", value & 0xFFFFFFFF))
            else:
                raise TypeError(
                    f"Unsupported binary VDF value type for {key!r}: {type(value)}"
                )
        out.append(0x08)

    write_map(obj)
    return bytes(out)


def compute_shortcut_appid(exe_quoted: str, app_name: str) -> int:
    """Compute Steam's deterministic non-Steam shortcut appid (unsigned 32-bit)."""
    return (
        zlib.crc32((exe_quoted + app_name).encode("utf-8")) | 0x80000000
    ) & 0xFFFFFFFF


def normalize_name(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", text.lower())


def folder_is_stable(folder: Path, now: float) -> bool:
    """Return False if any file in folder was modified too recently (transfer in progress)."""
    if STABILITY_SECONDS <= 0:
        return True
    try:
        if now - folder.stat().st_mtime < STABILITY_SECONDS:
            return False
        for root, dirs, files in os.walk(folder):
            for name in dirs + files:
                try:
                    st = os.lstat(os.path.join(root, name))
                except OSError:
                    return False
                if now - st.st_mtime < STABILITY_SECONDS:
                    return False
    except OSError:
        return False
    return True


def is_vr_game(folder: Path) -> bool:
    """Detect common VR runtime DLLs in a game directory."""
    vr_markers = {"openvr_api.dll", "openxr_loader.dll", "libovrplatform64_1.dll"}
    for root, dirs, files in os.walk(folder):
        dirs[:] = [d for d in dirs if d.lower() not in IGNORED_DIRS]
        for fname in files:
            if fname.lower() in vr_markers:
                return True
    return False


def find_game_exe(folder: Path) -> Path | None:
    """Choose the primary Windows .exe for a game folder."""
    override = folder / ".steam-exe"
    if override.is_file():
        rel = override.read_text(encoding="utf-8").strip()
        if rel:
            candidate = (folder / rel).resolve()
            if candidate.is_file():
                return candidate

    folder_norm = normalize_name(folder.name)
    candidates: list[tuple[int, int, int, Path]] = []

    for root, dirs, files in os.walk(folder):
        dirs[:] = [d for d in dirs if d.lower() not in IGNORED_DIRS]
        rel_dir = Path(root).relative_to(folder)
        depth = 0 if rel_dir == Path(".") else len(rel_dir.parts)
        if depth > 4:
            dirs[:] = []
            continue
        for fname in files:
            if not fname.lower().endswith(".exe"):
                continue
            if IGNORED_EXE_RE.match(fname):
                continue
            path = Path(root) / fname
            try:
                size = path.stat().st_size
            except OSError:
                continue
            stem_norm = normalize_name(path.stem)
            score = 0
            if stem_norm == folder_norm:
                score += 100
            elif folder_norm and (folder_norm in stem_norm or stem_norm in folder_norm):
                score += 50
            if fname.lower().endswith("-win64-shipping.exe"):
                score += 40
            if depth == 0:
                score += 30
            elif depth == 1:
                score += 15
            if "launcher" in fname.lower():
                score -= 10
            candidates.append((score, -depth, size, path))

    if not candidates:
        return None
    candidates.sort(reverse=True)
    return candidates[0][3]


def discover_games(
    dropbox: Path, ignore_stability: bool = False
) -> tuple[dict[str, dict], bool]:
    """Return (games_by_exe_quoted, has_pending_transfers)."""
    games: dict[str, dict] = {}
    pending = False
    now = time.time()

    if not dropbox.is_dir():
        return games, False

    for entry in sorted(dropbox.iterdir(), key=lambda p: p.name.lower()):
        if not entry.is_dir() or entry.name.startswith("."):
            continue
        if (entry / ".steam-ignore").exists():
            continue
        if not ignore_stability and not folder_is_stable(entry, now):
            pending = True
            continue
        exe = find_game_exe(entry)
        if exe is None:
            continue
        exe_quoted = f'"{exe}"'
        start_dir_quoted = f'"{exe.parent}"'
        app_name = entry.name
        appid = compute_shortcut_appid(exe_quoted, app_name)
        proton_override = entry / ".steam-proton"
        proton_tool = DEFAULT_PROTON_TOOL
        if proton_override.is_file():
            custom = proton_override.read_text(encoding="utf-8").strip()
            if custom:
                proton_tool = custom
        games[exe_quoted] = {
            "appid": appid,
            "AppName": app_name,
            "Exe": exe_quoted,
            "StartDir": start_dir_quoted,
            "icon": "",
            "ShortcutPath": "",
            "LaunchOptions": "",
            "IsHidden": 0,
            "AllowDesktopConfig": 1,
            "AllowOverlay": 1,
            "OpenVR": 1 if is_vr_game(entry) else 0,
            "Devkit": 0,
            "DevkitGameID": "",
            "DevkitOverrideAppID": 0,
            "LastPlayTime": 0,
            "FlatpakAppID": "",
            "tags": {"0": "Dropbox"},
            "_proton_tool": proton_tool,
        }
    return games, pending


def find_userdata_dirs(steam_root: Path) -> list[Path]:
    userdata = steam_root / "userdata"
    if not userdata.is_dir():
        return []
    return sorted(
        p
        for p in userdata.iterdir()
        if p.is_dir() and p.name.isdigit() and p.name != "0"
    )


def build_updated_shortcuts(
    existing_shortcuts: dict, dropbox: Path, discovered: dict[str, dict]
) -> tuple[dict, list[str], list[str]]:
    """Merge discovered games into existing shortcuts, preserving non-Dropbox entries."""
    prefix = f'"{dropbox}/'
    preserved: list[dict] = []
    existing_managed: dict[str, dict] = {}

    for idx in sorted(
        existing_shortcuts.keys(), key=lambda k: int(k) if k.isdigit() else k
    ):
        item = existing_shortcuts[idx]
        if not isinstance(item, dict):
            continue
        exe = item.get("Exe", "")
        if isinstance(exe, str) and exe.startswith(prefix):
            existing_managed[exe] = item
        else:
            preserved.append(item)

    added: list[str] = []
    removed: list[str] = []

    for exe, item in existing_managed.items():
        if exe not in discovered:
            removed.append(item.get("AppName", exe))

    managed_entries: list[dict] = []
    for exe, spec in discovered.items():
        clean_spec = {k: v for k, v in spec.items() if not k.startswith("_")}
        if exe in existing_managed:
            # Preserve user customizations (icon, LaunchOptions, LastPlayTime, tags, etc.)
            merged = dict(existing_managed[exe])
            merged.setdefault("appid", clean_spec["appid"])
            managed_entries.append(merged)
        else:
            added.append(clean_spec["AppName"])
            managed_entries.append(clean_spec)

    reindexed = {str(i): entry for i, entry in enumerate(preserved + managed_entries)}
    return reindexed, added, removed


def update_compat_tool_mapping(
    config_vdf: Path, app_proton_map: dict[int, str], dry_run: bool
) -> bool:
    """Ensure each shortcut appid has a CompatToolMapping entry in Steam's config.vdf."""
    if not config_vdf.is_file() or not app_proton_map:
        return False

    text = config_vdf.read_text(encoding="utf-8", errors="replace")
    match = re.search(r'("CompatToolMapping"\s*\{)', text)
    if not match:
        return False

    insert_pos = match.end()
    # Find the matching closing brace of CompatToolMapping to inspect existing entries.
    depth = 1
    scan = insert_pos
    while scan < len(text) and depth > 0:
        ch = text[scan]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
        scan += 1
    block = text[insert_pos:scan - 1]

    additions = []
    for appid, tool_name in app_proton_map.items():
        if re.search(rf'"{appid}"\s*\{{', block):
            continue
        additions.append(
            f'\n\t\t\t\t\t"{appid}"\n'
            f"\t\t\t\t\t{{\n"
            f'\t\t\t\t\t\t"name"\t\t"{tool_name}"\n'
            f'\t\t\t\t\t\t"config"\t\t""\n'
            f'\t\t\t\t\t\t"priority"\t\t"250"\n'
            f"\t\t\t\t\t}}"
        )

    if not additions:
        return False

    if not dry_run:
        backup = config_vdf.with_suffix(".vdf.dropbox-bak")
        if not backup.exists():
            shutil.copy2(config_vdf, backup)
        new_text = text[:insert_pos] + "".join(additions) + text[insert_pos:]
        atomic_write_bytes(config_vdf, new_text.encode("utf-8"))
    return True


def atomic_write_bytes(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
        os.replace(tmp_name, path)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def process_running(args: list[str]) -> bool:
    result = subprocess.run(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return result.returncode == 0


def steam_is_running() -> bool:
    return process_running(["pgrep", "-u", str(os.getuid()), "-x", "steam"])


def game_is_running() -> bool:
    return process_running(
        [
            "pgrep",
            "-u",
            str(os.getuid()),
            "-f",
            "reaper SteamLaunch|wine64-preloader|proton",
        ]
    )


def notify(title: str, body: str) -> None:
    if shutil.which("notify-send"):
        subprocess.run(
            ["notify-send", "-a", "Game Dropbox", title, body],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )


def stop_steam_for_sync() -> bool:
    """Stop Steam cleanly so it does not overwrite shortcuts.vdf/config.vdf on exit."""
    if not steam_is_running():
        return False
    subprocess.run(
        ["systemctl", "--user", "stop", "steam.service"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    if steam_is_running():
        subprocess.run(
            ["steam", "-shutdown"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    for _ in range(30):
        if not steam_is_running():
            return True
        time.sleep(0.5)
    return True


def start_steam_after_sync() -> None:
    subprocess.run(
        ["systemctl", "--user", "start", "steam.service"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dropbox", type=Path, default=DEFAULT_DROPBOX)
    parser.add_argument("--steam-root", type=Path, default=DEFAULT_STEAM_ROOT)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--no-restart", action="store_true")
    parser.add_argument(
        "--force", action="store_true", help="Ignore transfer stability window"
    )
    args = parser.parse_args()

    dropbox = args.dropbox.resolve()
    steam_root = args.steam_root.resolve()

    userdata_dirs = find_userdata_dirs(steam_root)
    if not userdata_dirs:
        print(
            f"No Steam userdata directories found under {steam_root}; skipping.",
            file=sys.stderr,
        )
        return 0

    discovered, pending = discover_games(dropbox, ignore_stability=args.force)
    if pending:
        print(
            "One or more game folders are still being copied; they will be picked up on the next run."
        )

    plan: list[tuple[Path, dict, list[str], list[str]]] = []
    any_changes = False
    for udir in userdata_dirs:
        vdf_path = udir / "config" / "shortcuts.vdf"
        if vdf_path.is_file():
            root = parse_binary_vdf(vdf_path.read_bytes())
        else:
            root = {"shortcuts": {}}
        existing = root.get("shortcuts", {})
        updated, added, removed = build_updated_shortcuts(existing, dropbox, discovered)
        if added or removed:
            any_changes = True
        plan.append((vdf_path, {"shortcuts": updated}, added, removed))

    app_proton_map = {
        spec["appid"]: spec["_proton_tool"] for spec in discovered.values()
    }
    config_vdf = steam_root / "config" / "config.vdf"
    compat_needed = update_compat_tool_mapping(config_vdf, app_proton_map, dry_run=True)

    if not any_changes and not compat_needed:
        print("Steam shortcuts are already up to date.")
        return 0

    all_added = sorted({name for _, _, added, _ in plan for name in added})
    all_removed = sorted({name for _, _, _, removed in plan for name in removed})

    if args.dry_run:
        print(
            f"[dry-run] Would add: {all_added}, remove: {all_removed}, update compat: {compat_needed}"
        )
        return 0

    restarted_steam = False
    if steam_is_running():
        if game_is_running():
            print(
                "A game is currently running; deferring Steam shortcut sync until idle."
            )
            return 0
        if not args.no_restart:
            restarted_steam = stop_steam_for_sync()
            if steam_is_running():
                print(
                    "Steam did not exit cleanly in time; aborting sync to avoid corruption.",
                    file=sys.stderr,
                )
                return 1

    try:
        for vdf_path, payload, added, removed in plan:
            if not added and not removed:
                continue
            if vdf_path.is_file():
                backup = vdf_path.with_suffix(".vdf.dropbox-bak")
                if not backup.exists():
                    shutil.copy2(vdf_path, backup)
            atomic_write_bytes(vdf_path, dump_binary_vdf(payload))

        if compat_needed:
            update_compat_tool_mapping(config_vdf, app_proton_map, dry_run=False)
    finally:
        if restarted_steam:
            start_steam_after_sync()

    summary_parts = []
    if all_added:
        summary_parts.append("Added: " + ", ".join(all_added))
    if all_removed:
        summary_parts.append("Removed: " + ", ".join(all_removed))
    if summary_parts:
        msg = "; ".join(summary_parts)
        print(msg)
        notify("Steam Game Dropbox Synced", msg)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
