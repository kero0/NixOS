usage() {
  cat <<'EOF'
usage: userspace-ts [--config FILE] --tailnet NAME COMMAND [ARG...]
       userspace-ts [--config FILE] tailnets | pac | connect [--check] HOST [PORT]

Runs tailnets other than the primary one (the one the system tailscale is
logged into) in their own userspace tailscaled, without root, each with a
SOCKS5 proxy on localhost.

  -t, --tailnet NAME  the tailnet COMMAND is for
  -c, --config FILE   the config (default $USERSPACE_TS_CONFIG, or
                      ~/.config/userspace-ts/config.json)
  -h, --help          this help

With --tailnet:
  daemon              run its tailscaled (the userspace-ts-NAME service does)
  COMMAND [ARG...]    any tailscale command, against its tailscaled:
                      up, status, ip, nc, dns query, logout, ...

Without:
  tailnets            each tailnet, whether it's the primary, its proxy and state
  connect HOST [PORT] connect stdin/stdout to HOST through the tailnet it
                      belongs to (ssh's ProxyCommand); --check only says whether
                      one does
  pac                 a proxy auto-config file for browsers

Examples:
  userspace-ts --tailnet personal up --accept-routes
  userspace-ts -t personal status
  userspace-ts tailnets
  ssh -o ProxyCommand='userspace-ts connect %h %p' nas

See also: man userspace-ts
EOF
}

# the domains are globs
set -f

die() {
  echo "userspace-ts: $*" >&2
  exit 2
}

config=${USERSPACE_TS_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/userspace-ts/config.json}
tailnet=
while [ $# -gt 0 ]; do
  case $1 in
    -t | --tailnet)
      tailnet=${2:?$1 takes a tailnet}
      shift 2
      ;;
    --tailnet=*)
      tailnet=${1#*=}
      shift
      ;;
    -c | --config)
      config=${2:?$1 takes a file}
      shift 2
      ;;
    --config=*)
      config=${1#*=}
      shift
      ;;
    -h | --help | help)
      usage
      exit 0
      ;;
    --)
      shift
      break
      ;;
    -*) die "unknown option $1 (userspace-ts --help)" ;;
    *) break ;;
  esac
done
[ $# -gt 0 ] || {
  usage >&2
  exit 2
}
[ -r "$config" ] || die "no config at $config (man userspace-ts)"

cfg() { jq -r "$@" "$config"; }
primary=$(cfg '.primary // empty')
root=$(cfg '.stateDir // empty')
root=${root:-${XDG_STATE_HOME:-$HOME/.local/state}/userspace-ts}
# every tailnet but the primary, in order
mapfile -t userspace < <(cfg --arg p "$primary" '.tailnets | keys_unsorted[] | select(. != $p)')

dir() { echo "$root/$1"; }
sock() { echo "$root/$1/tailscaled.sock"; }
field() { cfg --arg t "$1" ".tailnets[\$t].$2 // empty | if type == \"array\" then join(\" \") else . end"; }
cli() { tailscale --socket="$(sock "$1")" "${@:2}"; }

if [ -n "$tailnet" ]; then
  jq -e --arg t "$tailnet" '.tailnets | has($t)' "$config" >/dev/null ||
    die "no tailnet $tailnet in $config (known: $(cfg '.tailnets | keys | join(", ")'))"
  [ "$tailnet" != "$primary" ] || die "$tailnet is the primary, the system tailscale is on it"
  case $1 in
    daemon)
      port=$(field "$tailnet" proxyPort)
      mkdir -p "$(dir "$tailnet")"
      exec tailscaled \
        --tun=userspace-networking \
        --statedir="$(dir "$tailnet")" \
        --socket="$(sock "$tailnet")" \
        --port=0 \
        ${port:+--socks5-server=localhost:$port}
      ;;
    *) exec tailscale --socket="$(sock "$tailnet")" "$@" ;;
  esac
fi

case $1 in
  tailnets)
    printf '%-12s %-10s %-16s %s\n' TAILNET ROLE PROXY STATE
    for t in $(cfg '.tailnets | keys_unsorted[]'); do
      if [ "$t" = "$primary" ]; then
        printf '%-12s %-10s %-16s %s\n' "$t" primary - "(system tailscale)"
        continue
      fi
      port=$(field "$t" proxyPort)
      state=$(cli "$t" status --json 2>/dev/null | jq -r '.BackendState // empty' 2>/dev/null || true)
      printf '%-12s %-10s %-16s %s\n' "$t" userspace "${port:+localhost:$port}" "${state:-not running}"
    done
    ;;

  pac)
    echo 'function FindProxyForURL(url, host) {'
    for t in "${userspace[@]}"; do
      port=$(field "$t" proxyPort)
      [ -n "$port" ] || continue
      proxy="SOCKS5 localhost:$port"
      for g in $(field "$t" domains); do
        echo "  if (shExpMatch(host, \"$g\")) return \"$proxy\"; // $t"
      done
      search=$(field "$t" searchDomains)
      if [ -n "$search" ]; then
        cond="isPlainHostName(host)"
        for d in $search; do cond+=" || dnsDomainIs(host, \".$d\")"; done
        echo "  if (($cond) && !isResolvable(host)) return \"$proxy\"; // $t"
      fi
    done
    echo '  return "DIRECT";'
    echo '}'
    ;;

  connect)
    shift
    check=
    if [ "${1:-}" = --check ]; then
      check=1
      shift
    fi
    host=${1:?usage: userspace-ts connect [--check] HOST [PORT]} port=${2:-22}

    resolves() {
      if [ "$(uname)" = Darwin ]; then
        [ -n "$(/usr/bin/dscacheutil -q host -a name "$1")" ]
      else
        getent hosts "$1" >/dev/null 2>&1
      fi
    }
    # the IP that tailnet's own DNS (split DNS included) has for a name;
    # tailscale nc would ask the system's
    lookup() {
      cli "$1" dns query --json "$2" A 2>/dev/null |
        jq -r 'first(.Answers[]? | select(.Type == "TypeA") | .Body) // empty' 2>/dev/null || true
    }
    # A host matching its domains always goes through it; one under a search
    # domain, or a bare one, only when the system can't find it
    route() {
      local t=$1 g d n ip always="" names=()
      for g in $(field "$t" domains); do
        # shellcheck disable=SC2053 # g is a glob
        if [[ $host == $g ]]; then
          always=1
          names=("$host")
        fi
      done
      if [ -z "$always" ]; then
        for d in $(field "$t" searchDomains); do
          if [[ $host == *."$d" ]]; then
            names=("$host")
          elif [[ $host != *.* ]]; then
            names+=("$host.$d")
          fi
        done
        [ ${#names[@]} -gt 0 ] || return 0
        ! resolves "$host" || return 0
      fi
      for n in "${names[@]}"; do
        ip=$(lookup "$t" "$n")
        if [ -n "$ip" ]; then
          [ -z "$check" ] || exit 0
          exec tailscale --socket="$(sock "$t")" nc "$ip" "$port"
        fi
      done
      if [ -n "$always" ]; then
        [ -z "$check" ] || exit 0
        exec tailscale --socket="$(sock "$t")" nc "$host" "$port"
      fi
    }

    for t in "${userspace[@]}"; do route "$t"; done
    [ -n "$check" ] || echo "userspace-ts: $host isn't on any tailnet" >&2
    exit 1
    ;;

  daemon) die "which tailnet? userspace-ts --tailnet NAME daemon" ;;
  *) die "$1 is a tailscale command, which tailnet? userspace-ts --tailnet NAME $1 (userspace-ts tailnets)" ;;
esac
