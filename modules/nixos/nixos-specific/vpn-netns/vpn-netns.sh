#!/usr/bin/env bash
set -o errtrace
config=@config@
state=@state@

usage() {
  cat <<USAGE
usage: vpn-netns setup NAME
       vpn-netns teardown NAME
       vpn-netns exec NAME [--env-file FILE] -- COMMAND [ARG...]
       vpn-netns connect NAME [OPENCONNECT-ARG...]
       vpn-netns tailscale NAME TAILSCALE-ARG...
       vpn-netns status
USAGE
}

die() {
  echo "vpn-netns: $*" >&2
  exit 1
}

field() {
  jq -er --arg name "$1" ".namespaces[\$name]$2" "$config"
}

known() {
  jq -e --arg name "$1" '.namespaces | has($name)' "$config" >/dev/null ||
    die "no vpn namespace called $1 (see vpn-netns status)"
}

netns() { echo "vpn-$1"; }

inside() {
  local name=$1
  shift
  nsenter --net="/run/netns/$(netns "$name")" "$@"
}

interface_key() {
  awk -v key="$2" '
    /^[[:space:]]*\[/ { section = tolower($0); gsub(/[][[:space:]]/, "", section); next }
    section == "interface" {
      line = $0; sub(/#.*/, "", line)
      split(line, kv, "=")
      k = tolower(kv[1]); gsub(/[[:space:]]/, "", k)
      if (k == tolower(key)) {
        v = substr(line, index(line, "=") + 1)
        n = split(v, parts, ",")
        for (i = 1; i <= n; i++) { p = parts[i]; gsub(/[[:space:]]/, "", p); if (p != "") print p }
      }
    }' "$1"
}

write_resolv() {
  local name=$1
  shift
  local resolv="$state/$name/resolv.conf"
  local entry
  local -a search=()
  : >"$resolv"
  for entry in "$@"; do
    if [[ $entry =~ ^[0-9.]+$ || $entry == *:* ]]; then
      echo "nameserver $entry" >>"$resolv"
    else
      search+=("$entry")
    fi
  done
  if [ ${#search[@]} -gt 0 ]; then echo "search ${search[*]}" >>"$resolv"; fi
  grep -q '^nameserver' "$resolv" || echo "vpn-netns: $name has no dns server, names won't resolve in it" >&2
}

setup_wireguard() {
  local name=$1 conf dev
  conf=$(field "$name" .config)
  dev="wg-$name"
  ip link add "$dev" type wireguard
  wg setconf "$dev" <(wg-quick strip "$conf") || {
    ip link delete "$dev"
    return 1
  }
  ip link set "$dev" netns "$(netns "$name")"
  local address mtu v6=false
  while read -r address; do
    inside "$name" ip address add "$address" dev "$dev"
    [[ $address == *:* ]] && v6=true
  done < <(interface_key "$conf" Address)
  mtu=$(interface_key "$conf" MTU | head -n 1)
  inside "$name" ip link set "$dev" mtu "${mtu:-1420}" up
  inside "$name" ip route add default dev "$dev"
  if $v6; then inside "$name" ip -6 route add default dev "$dev"; fi

  local -a dns
  mapfile -t dns < <(field "$name" '.dns[]' 2>/dev/null || true)
  [ ${#dns[@]} -gt 0 ] || mapfile -t dns < <(interface_key "$conf" DNS)
  write_resolv "$name" "${dns[@]}"
}

setup_tailscale() {
  local name=$1
  local -a dns
  mapfile -t dns < <(field "$name" '.dns[]')
  write_resolv "$name" "${dns[@]}"
  inside "$name" nft -f - <<NFT
table inet vpn-netns {
  chain output {
    type filter hook output priority filter; policy accept;
    oifname "uplink" meta skuid != 0 drop
  }
}
NFT
}

setup_globalprotect() { :; }

needs_config() {
  local name=$1 conf
  conf=$(field "$name" .config) || return 0
  [ -r "$conf" ] || die "$name: no config at $conf, not setting it up"
  [[ $(stat -L -c %a "$conf") == *00 ]] || die "$name: $conf is readable by others, chmod 600 it"
}

cmd_setup() {
  local name=$1 type
  known "$name"
  type=$(field "$name" .type)
  case $type in
    wireguard | tailscale | globalprotect) ;;
    *) die "$name: unknown type $type" ;;
  esac
  needs_config "$name"
  cmd_teardown "$name"
  mkdir -p "$state/$name"
  : >"$state/$name/resolv.conf"
  ip netns add "$(netns "$name")"
  inside "$name" ip link set lo up
  setting_up=$name
  trap 'cmd_teardown "$setting_up" >/dev/null 2>&1; echo "vpn-netns: $setting_up: setup failed" >&2' ERR
  "setup_$type" "$name"
  trap - ERR
}

cmd_teardown() {
  local name=$1
  known "$name"
  ip netns delete "$(netns "$name")" 2>/dev/null || true
  rm -rf "${state:?}/$name"
  return 0
}

cmd_exec() {
  local name=$1 env_file=""
  shift
  if [ "${1:-}" = --env-file ]; then
    env_file=${2:?}
    shift 2
  fi
  [ "${1:-}" = -- ] && shift
  [ $# -gt 0 ] || die "exec $name: no command"
  known "$name"
  [ -e "/run/netns/$(netns "$name")" ] || die "$name isn't up (systemctl status vpn-netns-$name)"
  [[ ${SUDO_UID:-} =~ ^[0-9]+$ && ${SUDO_GID:-} =~ ^[0-9]+$ ]] || die "exec is for vpn-run, through sudo"
  exec nsenter --net="/run/netns/$(netns "$name")" \
    unshare --mount --propagation slave "$0" _inside "$name" "$SUDO_UID" "$SUDO_GID" "$env_file" "$@"
}

hide_path() {
  local path=$1 uid=$2 home
  home=$(getent passwd "$uid" | cut -d: -f6)
  [[ $path == \~/* ]] && path=$home/${path#\~/}
  path=${path//%u/$uid}
  [ "$(realpath -m "$path")" = "$path" ] || return 0
  if [ -d "$path" ]; then
    mount -t tmpfs -o ro,mode=755 tmpfs "$path"
  elif [ -e "$path" ]; then
    mount --bind /dev/null "$path"
  fi
}

cmd_inside() {
  local name=$1 uid=$2 gid=$3 env_file=$4
  shift 4
  local path
  for path in /run/nscd /run/systemd/resolve; do
    [ -d "$path" ] && mount -t tmpfs -o ro,mode=755 tmpfs "$path"
  done
  while read -r path; do
    hide_path "$path" "$uid"
  done < <(jq -r '.hide[]?' "$config")
  mount --bind "$state/$name/resolv.conf" /etc/resolv.conf
  for path in "$state"/*/tailscaled.sock; do
    [ -e "$path" ] && mount --bind /dev/null "$path"
  done
  local -a user_step=()
  [ -n "$env_file" ] && user_step=("$0" _environment "$env_file" --)
  if [ "$uid" = "$(id -u)" ] && [ "$gid" = "$(id -g)" ]; then
    exec setpriv --no-new-privs -- "${user_step[@]}" "$@"
  fi
  local -a groups=(--clear-groups)
  getent passwd "$uid" >/dev/null && groups=(--init-groups)
  exec setpriv --reuid="$uid" --regid="$gid" "${groups[@]}" --inh-caps=-all --no-new-privs \
    -- "${user_step[@]}" "$@"
}

cmd_environment() {
  local env_file=$1
  shift
  [ "${1:-}" = -- ] && shift
  local -a environment
  mapfile -d "" -t environment <"$env_file"
  rm -f "$env_file"
  exec env -i "${environment[@]}" "$@"
}

cmd_vpnc() {
  local name=$1
  known "$name"
  [ "${reason:-}" = connect ] || return 0
  ip link set "$TUNDEV" netns "$(netns "$name")"
  inside "$name" ip address add "$INTERNAL_IP4_ADDRESS/32" dev "$TUNDEV"
  if [ -n "${INTERNAL_IP6_NETMASK:-}" ]; then
    inside "$name" ip -6 address add "$INTERNAL_IP6_NETMASK" dev "$TUNDEV"
  fi
  inside "$name" ip link set "$TUNDEV" mtu "${INTERNAL_IP4_MTU:-1400}" up
  inside "$name" ip route replace default dev "$TUNDEV"
  if [ -n "${INTERNAL_IP6_NETMASK:-}" ]; then
    inside "$name" ip -6 route replace default dev "$TUNDEV"
  fi
  local -a dns
  mapfile -t dns < <(field "$name" '.dns[]' 2>/dev/null || true)
  if [ ${#dns[@]} -eq 0 ]; then
    # shellcheck disable=SC2206
    dns=(${INTERNAL_IP4_DNS:-} ${INTERNAL_IP6_DNS:-} ${CISCO_DEF_DOMAIN:-})
  fi
  write_resolv "$name" "${dns[@]}"
}

cmd_connect() {
  local name=$1 conf
  shift
  known "$name"
  [ "$(field "$name" .type)" = globalprotect ] || die "$name isn't a globalprotect namespace"
  needs_config "$name"
  conf=$(field "$name" .config)
  [ -e "/run/netns/$(netns "$name")" ] || die "$name isn't up (systemctl status vpn-netns-$name)"
  exec openconnect --protocol=gp --config="$conf" --interface="gp-$name" \
    --script="$0 _vpnc $name" "$@"
}

cmd_tailscale() {
  local name=$1
  shift
  known "$name"
  [ "$(field "$name" .type)" = tailscale ] || die "$name isn't a tailscale namespace"
  exec tailscale --socket="$state/$name/tailscaled.sock" "$@"
}

tunnel_device() {
  inside "$1" ip -o link show 2>/dev/null | awk -F': ' '$2 != "lo" && $2 != "uplink" { sub(/@.*/, "", $2); print $2 }' | head -n 1
}

cmd_status() {
  local name type conf
  [ "$(id -u)" = 0 ] || die "status needs root: sudo vpn-netns status"
  while read -r name; do
    type=$(field "$name" .type)
    if [ -e "/run/netns/$(netns "$name")" ]; then
      if [ -n "$(tunnel_device "$name")" ]; then
        echo "$name: connected ($type)"
      else
        echo "$name: up, not connected ($type)"
      fi
    elif ! conf=$(field "$name" .config) || [ -r "$conf" ]; then
      echo "$name: down ($type)"
    else
      echo "$name: no config at $conf ($type)"
    fi
  done < <(jq -r '.namespaces | keys[]' "$config")
}

case ${1:-} in
  setup | teardown)
    [ $# -eq 2 ] || { usage >&2; exit 2; }
    "cmd_$1" "$2"
    ;;
  exec)
    [ $# -ge 2 ] || { usage >&2; exit 2; }
    shift
    cmd_exec "$@"
    ;;
  connect | tailscale)
    [ $# -ge 2 ] || { usage >&2; exit 2; }
    command=$1
    shift
    "cmd_$command" "$@"
    ;;
  _inside | _vpnc | _environment)
    command=${1#_}
    shift
    "cmd_$command" "$@"
    ;;
  status) cmd_status ;;
  -h | --help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
esac
