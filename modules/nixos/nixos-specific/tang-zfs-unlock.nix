{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.tangZfsUnlock;
  reply = "${config.boot.initrd.systemd.package}/lib/systemd/systemd-reply-password";
  jweInInitrd = "/etc/clevis/zroot-crypt.jwe";
  jweOnHost = "/etc/secrets/initrd/zroot-crypt.jwe";
in
{
  options.my.tangZfsUnlock.enable = lib.mkEnableOption "Tang (Clevis) initrd unlock for ZFS zroot/crypt";

  config = lib.mkIf cfg.enable {
    environment.systemPackages = with pkgs; [
      clevis
      jose
    ];

    systemd.tmpfiles.rules = [
      "z ${jweOnHost} 0600 root root -"
    ];

    boot.initrd = {
      services.resolved.enable = true;

      # Copied from the host into the initrd at activation time (never in git or /nix/store)
      secrets.${jweInInitrd} = jweOnHost;

      systemd = {
        storePaths = [
          pkgs.clevis
          "${pkgs.jose}/bin/jose"
          "${pkgs.curl}/bin/curl"
          "${pkgs.gnused}/bin/sed"
          "${pkgs.gnugrep}/bin/grep"
          "${pkgs.coreutils}/bin/sleep"
          "${pkgs.glibc}/lib/libresolv.so.2"
          "${pkgs.glibc}/lib/libnss_dns.so.2"
          reply
        ];

        # Runs in parallel with zfs-import-zroot.service and SSH/console unlock.
        # Retries Tang for up to ~5 minutes in case Tang is booting after a power outage;
        # exits cleanly if Tang is unreachable or if unlocked manually via SSH/console.
        services.clevis-zroot-unlock = {
          description = "Unlock ZFS zroot/crypt via Tang (Clevis)";
          wantedBy = [ "zfs-import.target" ];
          wants = [
            "network-online.target"
            "systemd-resolved.service"
          ];
          after = [
            "network-online.target"
            "systemd-resolved.service"
          ];
          conflicts = [ "shutdown.target" ];
          unitConfig.DefaultDependencies = false;
          serviceConfig.Type = "simple";
          path = [
            pkgs.clevis
            pkgs.jose
            pkgs.curl
            pkgs.gnused
            pkgs.gnugrep
            pkgs.coreutils
          ];
          script = ''
            set -u
            if [ ! -s "${jweInInitrd}" ]; then
              echo "clevis-zroot-unlock: ${jweInInitrd} missing or empty, falling back to SSH/console"
              exit 0
            fi

            find_socket() {
              for f in /run/systemd/ask-password/ask.*; do
                [ -e "$f" ] || continue
                sock=
                while IFS='=' read -r k v; do
                  [ "$k" = Socket ] && sock=$v
                done < "$f"
                if [ -n "$sock" ]; then
                  printf '%s' "$sock"
                  return 0
                fi
              done
              return 1
            }

            sock=""
            for _ in $(seq 1 60); do
              if sock="$(find_socket)"; then
                break
              fi
              sleep 1
            done
            if [ -z "$sock" ]; then
              echo "clevis-zroot-unlock: no password prompt found (already unlocked?)"
              exit 0
            fi

            for attempt in $(seq 1 60); do
              if ! sock="$(find_socket)"; then
                echo "clevis-zroot-unlock: prompt cleared (unlocked externally)"
                exit 0
              fi
              if key="$(clevis decrypt < "${jweInInitrd}" 2>/dev/null)" && [ -n "$key" ]; then
                if printf '%s' "$key" | ${reply} 1 "$sock"; then
                  echo "clevis-zroot-unlock: sent Tang-decrypted passphrase (attempt $attempt)"
                  exit 0
                fi
              fi
              echo "clevis-zroot-unlock: Tang unavailable (attempt $attempt/60), retrying in 5s..."
              sleep 5
            done

            echo "clevis-zroot-unlock: Tang unreachable; waiting for SSH or console unlock"
            exit 0
          '';
        };
      };
    };
  };
}
