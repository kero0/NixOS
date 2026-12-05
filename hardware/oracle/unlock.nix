{ config, pkgs }:
let
  reply = "${config.boot.initrd.systemd.package}/lib/systemd/systemd-reply-password";
in
(pkgs.writeShellScript "oracle-unlock" ''
  if [ -t 0 ]; then exec systemd-tty-ask-password-agent; fi
  IFS= read -r key || exit 1
  for ((i = 0; i < 60; i++)); do
    for f in /run/systemd/ask-password/ask.*; do
      [ -e "$f" ] || continue
      sock=
      while IFS='=' read -r k v; do [ "$k" = Socket ] && sock=$v; done < "$f"
      if [ -n "$sock" ] && printf '%s' "$key" | ${reply} 1 "$sock"; then
        echo "sent: if it asks again the passphrase was wrong"
        exit 0
      fi
    done
    ${pkgs.coreutils}/bin/sleep 1
  done
  echo "nothing was waiting for a passphrase" >&2
  exit 1
'')
// {
  inherit reply;
}
