!/usr/bin/env bash
config=@config@

usage() {
  cat <<USAGE
usage: sandbox run NAME [ARG...]
       sandbox list
USAGE
}

die() {
  echo "sandbox: $*" >&2
  exit 1
}

field() {
  jq -er --arg name "$1" ".sandboxes[\$name]$2" "$config"
}

setting() {
  jq -er "$1" "$config"
}

expand() {
  local path=$1
  if [[ $path == \~ ]]; then
    path=$HOME
  elif [[ $path == \~/* ]]; then
    path=$HOME/${path#\~/}
  fi
  printf '%s\n' "$path"
}

start_x11() {
  local display="" candidate
  exec {lock}>/tmp/.sandbox-x11.lock
  flock "$lock"
  for candidate in $(seq 100 199); do
    if [ ! -e "/tmp/.X11-unix/X$candidate" ] && [ ! -e "/tmp/.X$candidate-lock" ]; then
      display=$candidate
      break
    fi
  done
  [ -n "$display" ] || die "no free X display in :100 to :199"
  "$(setting .xwaylandSatellite)" ":$display" >/dev/null 2>&1 &
  x11_pid=$!
  trap 'kill "$x11_pid" 2>/dev/null || true' EXIT
  trap 'exit 130' INT TERM
  local _
  for _ in $(seq 50); do
    kill -0 "$x11_pid" 2>/dev/null || die "xwayland-satellite :$display exited"
    [ -S "/tmp/.X11-unix/X$display" ] && break
    sleep 0.1
  done
  [ -S "/tmp/.X11-unix/X$display" ] || die "xwayland-satellite didn't make :$display"
  flock -u "$lock"
  x11_display=$display
}

start_dir() {
  local home=$1 path
  if [[ $PWD == "$home" || $PWD == "$home"/* ]]; then
    echo "$HOME${PWD#"$home"}"
    return
  fi
  while read -r path; do
    path=$(expand "$path")
    if [[ $PWD == "$path" || $PWD == "$path"/* ]]; then
      echo "$PWD"
      return
    fi
  done < <(field "$2" ' | (.binds[], .roBinds[])')
  echo "$HOME"
}

cmd_run() {
  local name=$1
  shift
  jq -e --arg name "$name" '.sandboxes | has($name)' "$config" >/dev/null ||
    die "no sandbox called $name (see sandbox list)"
  local runtime=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
  local home network display
  home=$(expand "$(field "$name" .home)")
  network=$(field "$name" .network)
  display=$(field "$name" .display)
  mkdir -p "$home"

  local -a cmd
  if field "$name" .command >/dev/null 2>&1; then
    cmd=("$(expand "$(field "$name" .command)")" "$@")
  else
    [ $# -gt 0 ] || die "$name has no command, give one"
    cmd=("$@")
  fi
  if [ "$(field "$name" .fhs)" = true ]; then
    cmd=("$(setting .steamRun)" "${cmd[@]}")
  fi

  local -a args=(
    --die-with-parent --new-session
    --unshare-pid --unshare-ipc --unshare-uts --unshare-cgroup-try
    --ro-bind /nix/store /nix/store
    --ro-bind /etc /etc
    --ro-bind-try /run/current-system /run/current-system
    --ro-bind-try /bin /bin --ro-bind-try /usr /usr
    --dev /dev --tmpfs /tmp --tmpfs /run
    --perms 0700 --dir "$runtime"
    --bind "$home" "$HOME"
    --chdir "$(start_dir "$home" "$name")"
    --clearenv
    --setenv HOME "$HOME"
    --setenv USER "${USER:-$(id -un)}"
    --setenv PATH "$PATH"
    --setenv XDG_RUNTIME_DIR "$runtime"
    --setenv LANG "${LANG:-C.UTF-8}"
    --setenv TERM "${TERM:-dumb}"
  )
  [ "$network" = none ] && args+=(--unshare-net)
  for path in /etc/vpn-netns /etc/NetworkManager/system-connections; do
    [ -d "$path" ] && args+=(--tmpfs "$path")
  done
  if [ "$(setting .freshProc)" = true ]; then
    args+=(--proc /proc)
  else
    args+=(--ro-bind /proc /proc)
  fi

  local path
  while read -r path; do
    path=$(expand "$path")
    [ -e "$path" ] || die "$name: $path doesn't exist"
    args+=(--bind "$path" "$path")
  done < <(field "$name" '.binds[]')
  while read -r path; do
    path=$(expand "$path")
    [ -e "$path" ] || die "$name: $path doesn't exist"
    args+=(--ro-bind "$path" "$path")
  done < <(field "$name" '.roBinds[]')

  if [ "$(field "$name" .gpu)" = true ]; then
    args+=(
      --dev-bind-try /dev/dri /dev/dri
      --ro-bind-try /run/opengl-driver /run/opengl-driver
      --ro-bind-try /run/opengl-driver-32 /run/opengl-driver-32
      --ro-bind-try /sys /sys
    )
    for path in /dev/nvidia*; do
      [ -e "$path" ] && args+=(--dev-bind "$path" "$path")
    done
  fi
  if [ "$(field "$name" .audio)" = true ]; then
    args+=(
      --ro-bind-try "$runtime/pipewire-0" "$runtime/pipewire-0"
      --ro-bind-try "$runtime/pulse/native" "$runtime/pulse/native"
    )
  fi
  if [ "$(field "$name" .input)" = true ]; then
    local device minor
    for device in /dev/input/event*; do
      [ -e "$device" ] || continue
      minor=$((16#$(stat -c %T "$device")))
      grep -qx 'E:ID_INPUT_JOYSTICK=1' "/run/udev/data/c13:$minor" 2>/dev/null &&
        args+=(--dev-bind "$device" "$device")
    done
    for device in /dev/input/js*; do
      [ -e "$device" ] && args+=(--dev-bind "$device" "$device")
    done
    args+=(--ro-bind-try /run/udev /run/udev)
  fi
  case $display in
    wayland)
      [ -n "${WAYLAND_DISPLAY:-}" ] || die "$name wants wayland and there's no WAYLAND_DISPLAY"
      args+=(
        --ro-bind "$runtime/$WAYLAND_DISPLAY" "$runtime/$WAYLAND_DISPLAY"
        --setenv WAYLAND_DISPLAY "$WAYLAND_DISPLAY"
        --setenv XDG_SESSION_TYPE wayland
      )
      ;;
    x11)
      [ -n "${WAYLAND_DISPLAY:-}" ] || die "$name's private X server needs wayland"
      start_x11
      args+=(
        --ro-bind "/tmp/.X11-unix/X$x11_display" "/tmp/.X11-unix/X$x11_display"
        --setenv DISPLAY ":$x11_display"
      )
      ;;
    none) ;;
    *) die "$name: unknown display $display" ;;
  esac

  local -a launch=(bwrap)
  if [ "$network" != none ] && [ "$network" != host ]; then
    launch=("$(setting .vpnRun)" "$network" bwrap)
  fi
  [ -t 0 ] && exec </dev/null
  if [ -t 1 ] || [ -t 2 ]; then
    "${launch[@]}" "${args[@]}" -- "${cmd[@]}" 2>&1 | cat -v
    exit "${PIPESTATUS[0]}"
  elif [ -n "${x11_pid:-}" ]; then
    "${launch[@]}" "${args[@]}" -- "${cmd[@]}"
  else
    exec "${launch[@]}" "${args[@]}" -- "${cmd[@]}"
  fi
}

cmd_list() {
  jq -r '.sandboxes | to_entries[] |
    "\(.key): network \(.value.network), display \(.value.display)" +
    (if .value.gpu then ", gpu" else "" end) + (if .value.audio then ", audio" else "" end) +
    (if .value.input then ", input" else "" end) + (if .value.fhs then ", fhs" else "" end)' "$config"
}

case ${1:-} in
  run)
    [ $# -ge 2 ] || { usage >&2; exit 2; }
    shift
    cmd_run "$@"
    ;;
  list) cmd_list ;;
  -h | --help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
esac
