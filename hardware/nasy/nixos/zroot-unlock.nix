{
  config,
  lib,
  pkgs,
  ...
}:
let
  jwePath = "/etc/zfs/zroot.jwe";

  zrootUnlockHelper = pkgs.writeShellScriptBin "zroot-unlock" ''
    set -euo pipefail
    if [ "$(id -u)" -ne 0 ]; then
      exec sudo "$0" "$@"
    fi

    if ! ${pkgs.zfs}/bin/zpool list -H zroot >/dev/null 2>&1; then
      echo "zroot is not imported yet; check: systemctl status zroot-unlock.service" >&2
      exit 1
    fi

    status="$(${pkgs.zfs}/bin/zfs get -H -o value keystatus zroot)"
    if [ "$status" = "available" ]; then
      echo "zroot is already unlocked."
      exit 0
    fi

    if [ ! -t 0 ]; then
      IFS= read -r key || exit 1
      for f in /run/systemd/ask-password/ask.*; do
        [ -e "$f" ] || continue
        sock=
        while IFS='=' read -r k v; do [ "$k" = Socket ] && sock=$v; done < "$f"
        if [ -n "$sock" ] && printf '%s' "$key" | ${pkgs.systemd}/lib/systemd/systemd-reply-password 1 "$sock"; then
          echo "sent: waiting for zroot-unlock.service to verify and mount"
          exit 0
        fi
      done
      printf '%s\n' "$key" | ${pkgs.zfs}/bin/zfs load-key zroot
      echo "Unlocked zroot directly; zroot-unlock.service will finish mounting."
      exit 0
    fi

    if ls /run/systemd/ask-password/ask.* >/dev/null 2>&1; then
      exec ${pkgs.systemd}/bin/systemd-tty-ask-password-agent
    fi

    echo "No active systemd password prompt; unlocking zroot directly..."
    ${pkgs.zfs}/bin/zfs load-key zroot
    echo "Unlocked. Waiting for zroot-unlock.service to finish mounting..."
  '';

  dependentServices = [
    "podman"
    "podman-restart"
    "podlet-link"
    "traefik"
    "loki"
    "grafana"
    "kavita"
    "audiobookshelf"
    "samba-smbd"
    "samba-nmbd"
    "samba-winbindd"
  ]
  ++ lib.attrNames config.virtualisation.quadlet.containers
  ++ map (n: "${config.virtualisation.oci-containers.backend}-${n}") (
    lib.attrNames config.virtualisation.oci-containers.containers
  );
in
{
  environment.systemPackages = [
    pkgs.clevis
    pkgs.jose
    zrootUnlockHelper
  ];

  systemd.services =
    lib.genAttrs dependentServices (_: {
      after = [ "zroot-unlock.service" ];
      requires = [ "zroot-unlock.service" ];
    })
    // {
      zroot-unlock = {
        description = "unlock and mount zroot";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [
          "systemd-modules-load.service"
          "local-fs.target"
          "network-online.target"
        ];
        restartIfChanged = false;
        path = with pkgs; [
          zfs
          clevis
          jose
          curl
          coreutils
          util-linux
          systemd
          udev
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          TimeoutStartSec = "infinity";
        };
        script = ''
          set -euo pipefail

          cleanup_dns() {
            ${pkgs.openresolv}/bin/resolvconf -d lo.zroot-unlock -f 2>/dev/null || true
          }
          trap cleanup_dns EXIT

          if ! zpool list -H zroot >/dev/null 2>&1; then
            zpool import -N -d /dev/disk/by-id zroot || zpool import -N zroot
          fi

          key_available() {
            [ "$(zfs get -H -o value keystatus zroot)" = "available" ]
          }

          if ! key_available && [ -f "${jwePath}" ]; then
            printf 'nameserver 10.5.10.1\n' | ${pkgs.openresolv}/bin/resolvconf -a lo.zroot-unlock
            echo "Attempting Tang auto-unlock for zroot via ${jwePath}..."
            for attempt in $(seq 1 6); do
              if clevis decrypt < "${jwePath}" | zfs load-key zroot; then
                echo "Unlocked zroot via Tang on attempt $attempt."
                break
              fi
              echo "Tang unlock attempt $attempt/6 failed; retrying in 5s..."
              sleep 5
            done
            cleanup_dns
          fi

          if ! key_available; then
            echo "Automatic unlock unavailable. Waiting for passphrase on IP KVM console or via SSH ('sudo zroot-unlock')."
            while ! key_available; do
              if pass="$(systemd-ask-password --timeout=15 "Enter passphrase for ZFS pool zroot:")"; then
                if printf '%s\n' "$pass" | zfs load-key zroot; then
                  echo "Unlocked zroot via interactive passphrase."
                else
                  echo "Incorrect passphrase for zroot; retrying..."
                fi
                unset pass
              fi
            done
          fi

          zfs mount -O -a

          if ! mountpoint -q /var/lib/containers; then
            mount /var/lib/containers
          fi

          udevadm settle --timeout=10 || true
          if [ -e /dev/zvol/zroot/swap ] && ! swapon --show=NAME --noheadings | grep -q '/dev/zd'; then
            swapon /dev/zvol/zroot/swap || true
          fi
        '';
      };
    };
}
