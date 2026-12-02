#compdef userspace-ts

_userspace_ts_config() {
  local i
  for ((i = 1; i < $#words; i++)); do
    case $words[i] in
      -c | --config) print -r -- ${~words[i+1]}; return ;;
      --config=*) print -r -- ${~words[i]#*=}; return ;;
    esac
  done
  print -r -- ${USERSPACE_TS_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/userspace-ts/config.json}
}

_userspace_ts_tailnet() {
  local i
  for ((i = 1; i < $#words; i++)); do
    case $words[i] in
      -t | --tailnet) print -r -- $words[i+1]; return ;;
      --tailnet=*) print -r -- ${words[i]#*=}; return ;;
    esac
  done
}

# the ones --tailnet takes: all but the primary
_userspace_ts_tailnets() {
  local -a tailnets
  tailnets=(${(f)"$(@jq@ -r '.primary as $p | .tailnets | keys[] | select(. != $p)' "$(_userspace_ts_config)" 2>/dev/null)"})
  _describe tailnet tailnets
}

_userspace_ts_peers() {
  local t=$(_userspace_ts_tailnet) -a peers
  [[ -n $t ]] || return 1
  peers=(${(f)"$(userspace-ts --config "$(_userspace_ts_config)" --tailnet $t status --json 2>/dev/null |
    @jq@ -r '.Peer[]? | .DNSName | rtrimstr(".")' 2>/dev/null)"})
  _describe machine peers
}

_userspace_ts() {
  local curcontext=$curcontext state line ret=1
  local -a own tailscale
  own=(
    'tailnets:each tailnet, whether it'"'"'s the primary, its proxy and state'
    'connect:connect stdin/stdout to a host through its tailnet'
    'pac:a proxy auto-config file for browsers'
    'help:the help'
  )
  tailscale=(
    'daemon:run its tailscaled'
    'up:connect, logging in if needed'
    'down:disconnect'
    'status:its state and connections'
    'login:log in to an account'
    'logout:disconnect and expire the node key'
    'switch:switch to another account'
    'set:change preferences'
    'get:show preferences'
    'ip:its Tailscale IPs, or a machine'"'"'s'
    'dns:its DNS forwarder (dns query NAME)'
    'ping:ping a machine at the Tailscale layer'
    'nc:connect stdin/stdout to a port on a machine'
    'ssh:ssh to a machine'
    'netcheck:local network conditions'
    'whois:who a Tailscale IP is'
    'whoami:this machine'"'"'s identity'
    'exit-node:machines that are exit nodes'
    'serve:serve on the tailnet'
    'funnel:serve on the internet'
    'file:send or receive files'
    'cert:get TLS certs'
    'lock:tailnet lock'
    'metrics:its metrics'
    'bugreport:an identifier for a bug report'
    'version:the version'
    'wait:wait for it to be ready'
  )

  _arguments -C \
    '(-t --tailnet)'{-t+,--tailnet=}'[the tailnet the command is for]:tailnet:_userspace_ts_tailnets' \
    '(-c --config)'{-c+,--config=}'[the config]:config file:_files -g "*.json"' \
    '(- *)'{-h,--help}'[the help]' \
    '1:command:->command' \
    '*::argument:->argument' && ret=0

  case $state in
    command)
      if [[ -n $(_userspace_ts_tailnet) ]]; then
        _describe command tailscale && ret=0
      else
        _describe command own && ret=0
      fi
      ;;
    argument)
      case $words[1] in
        connect)
          _arguments '--check[only say whether a tailnet has it]' '1:host:_hosts' '2:port:' && ret=0
          ;;
        nc | ping | ip | ssh | whois) _userspace_ts_peers && ret=0 ;;
        dns) _values 'dns command' status query && ret=0 ;;
        up | set | login) _message 'tailscale flags (--accept-routes, --hostname=, ...)' ;;
        *) _default && ret=0 ;;
      esac
      ;;
  esac
  return ret
}

_userspace_ts "$@"
