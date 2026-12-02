_userspace_ts() {
  local cur=${COMP_WORDS[COMP_CWORD]} prev=${COMP_WORDS[COMP_CWORD-1]}
  local config=${USERSPACE_TS_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/userspace-ts/config.json}
  local tailnet="" cmd="" i w

  for ((i = 1; i < COMP_CWORD; i++)); do
    w=${COMP_WORDS[i]}
    case $w in
      -t | --tailnet) tailnet=${COMP_WORDS[i+1]} && ((i++)) ;;
      --tailnet=*) tailnet=${w#*=} ;;
      -c | --config) config=${COMP_WORDS[i+1]} && ((i++)) ;;
      --config=*) config=${w#*=} ;;
      -*) ;;
      *)
        cmd=$w
        break
        ;;
    esac
  done

  case $prev in
    -t | --tailnet)
      mapfile -t COMPREPLY < <(compgen -W "$(@jq@ -r '.primary as $p | .tailnets | keys[] | select(. != $p)' "$config" 2>/dev/null)" -- "$cur")
      return
      ;;
    -c | --config)
      mapfile -t COMPREPLY < <(compgen -f -- "$cur")
      return
      ;;
  esac

  if [ -z "$cmd" ]; then
    if [[ $cur == -* ]]; then
      mapfile -t COMPREPLY < <(compgen -W "--tailnet --config --help" -- "$cur")
    elif [ -n "$tailnet" ]; then
      mapfile -t COMPREPLY < <(compgen -W "daemon up down status login logout switch set get ip dns ping nc ssh netcheck whois whoami exit-node serve funnel file cert lock metrics bugreport version wait" -- "$cur")
    else
      mapfile -t COMPREPLY < <(compgen -W "tailnets connect pac help --tailnet --config --help" -- "$cur")
    fi
    return
  fi

  case $cmd in
    connect)
      if [[ $cur == -* ]]; then
        mapfile -t COMPREPLY < <(compgen -W "--check" -- "$cur")
      else
        mapfile -t COMPREPLY < <(compgen -A hostname -- "$cur")
      fi
      ;;
    nc | ping | ip | ssh | whois)
      [ -n "$tailnet" ] || return
      mapfile -t COMPREPLY < <(compgen -W "$(userspace-ts --config "$config" --tailnet "$tailnet" status --json 2>/dev/null |
        @jq@ -r '.Peer[]? | .DNSName | rtrimstr(".")' 2>/dev/null)" -- "$cur")
      ;;
    dns) mapfile -t COMPREPLY < <(compgen -W "status query" -- "$cur") ;;
    *) mapfile -t COMPREPLY < <(compgen -f -- "$cur") ;;
  esac
}
complete -F _userspace_ts userspace-ts
