{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.autoUpgrade;
  host = config.networking.hostName;
  isDesktop = config.my.desktop.enable;
  rebootFlag = "/run/comin-reboot-required";

  notifyDesktop = lib.optionalString isDesktop ''
    notify_desktop() {
      local urgency="$1"
      local title="$2"
      local body="$3"
      local uid
      uid="$(${pkgs.coreutils}/bin/id -u ${lib.escapeShellArg config.my.user.username} 2>/dev/null || true)"
      if [ -n "$uid" ] && [ -S "/run/user/$uid/bus" ]; then
        ${pkgs.util-linux}/bin/runuser -u ${lib.escapeShellArg config.my.user.username} -- \
          env "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus" \
          ${pkgs.libnotify}/bin/notify-send -u "$urgency" -a comin "$title" "$body" || true
      fi
    }
  '';

  postDeployScript = pkgs.writeShellScript "comin-post-deploy" ''
    set -euo pipefail
    PATH="${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.gnugrep
        pkgs.nix
        pkgs.systemd
        pkgs.util-linux
      ]
    }:$PATH"

    ${notifyDesktop}

    status="''${COMIN_STATUS:-}"
    sha="''${COMIN_GIT_SHA:-unknown}"
    short_sha="''${sha:0:8}"
    ref="''${COMIN_GIT_REF:-}"

    if [ "$status" = "failed" ]; then
      err="''${COMIN_ERROR_MSG:-unknown error}"
      logger -t comin-gitops -p user.err "DEPLOY_FAILED host=${host} ref=$ref sha=$short_sha error=$err"
      ${lib.optionalString isDesktop ''
        notify_desktop critical "NixOS GitOps deploy failed" "$ref ($short_sha): $err"
      ''}
      exit 0
    fi

    [ "$status" = "done" ] || exit 0

    if [ "$ref" = ${lib.escapeShellArg cfg.testingBranch} ] || [ "$ref" = "refs/heads/${cfg.testingBranch}" ]; then
      logger -t comin-gitops -p user.info "TEST_DEPLOYED host=${host} ref=$ref sha=$short_sha"
      exit 0
    fi

    booted="$(readlink -f /run/booted-system)"
    next="$(readlink -f /nix/var/nix/profiles/system)"

    if [ "$booted" = "$next" ]; then
      rm -f ${rebootFlag}
      exit 0
    fi

    reasons=()
    [ "$(readlink -f "$booted/kernel")" != "$(readlink -f "$next/kernel")" ] && reasons+=("kernel")
    [ "$(readlink -f "$booted/initrd")" != "$(readlink -f "$next/initrd")" ] && reasons+=("initrd")
    [ "$(readlink -f "$booted/kernel-modules")" != "$(readlink -f "$next/kernel-modules")" ] && reasons+=("kernel-modules")
    [ "$(readlink -f "$booted/systemd")" != "$(readlink -f "$next/systemd")" ] && reasons+=("systemd")

    # Catch GPU driver / firmware userspace changes even if kernel didn't change
    booted_gpu="$(nix-store -q --requisites "$booted/sw" 2>/dev/null | grep -E '/[a-z0-9]{32}-(nvidia-x11|linux-firmware|mesa-)' | sort -u || true)"
    next_gpu="$(nix-store -q --requisites "$next/sw" 2>/dev/null | grep -E '/[a-z0-9]{32}-(nvidia-x11|linux-firmware|mesa-)' | sort -u || true)"
    if [ "$booted_gpu" != "$next_gpu" ]; then
      reasons+=("gpu/firmware")
    fi

    if [ "''${#reasons[@]}" -eq 0 ]; then
      logger -t comin-gitops -p user.info "LIVE_SWITCHING host=${host} sha=$short_sha"
      "$next/bin/switch-to-configuration" switch
      rm -f ${rebootFlag}
      logger -t comin-gitops -p user.info "LIVE_SWITCHED host=${host} sha=$short_sha"
    else
      reason_str="$(IFS=,; echo "''${reasons[*]}")"
      printf '%s\n' "$reason_str" > ${rebootFlag}
      logger -t comin-gitops -p user.notice "REBOOT_QUEUED host=${host} sha=$short_sha reasons=$reason_str allow_reboot=${lib.boolToString cfg.allowReboot}"
      ${lib.optionalString isDesktop ''
        notify_desktop normal "NixOS update queued for reboot" "Changed: $reason_str ($short_sha). Will apply on next reboot."
      ''}
    fi
  '';
in
{
  options.my.autoUpgrade = {
    enable = lib.mkEnableOption "GitOps updates via comin from github:kero0/NixOS";
    allowReboot = lib.mkEnableOption "rebooting nightly when a comin update requires a reboot (kernel, systemd, GPU)";
    branch = lib.mkOption {
      type = lib.types.str;
      default = "deployed";
      description = "Main branch tracked by comin.";
    };
    testingBranch = lib.mkOption {
      type = lib.types.str;
      default = "testing-${host}";
      description = "Per-host testing branch tracked by comin with operation = test.";
    };
    pollPeriod = lib.mkOption {
      type = lib.types.int;
      default = 300;
      description = "Git poll interval in seconds.";
    };
    rebootCalendar = lib.mkOption {
      type = lib.types.str;
      default = "*-*-* 03:30:00";
      description = "Systemd OnCalendar schedule for nightly server reboots when a reboot is queued.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.comin = {
      enable = true;
      hostname = host;
      desktop.enable = isDesktop;
      exporter = {
        listen_address = "127.0.0.1";
        port = 4243;
      };
      postDeploymentCommand = postDeployScript;
      remotes = [
        {
          name = "origin";
          url = "https://github.com/kero0/NixOS.git";
          poller.period = cfg.pollPeriod;
          branches = {
            main = {
              name = cfg.branch;
              operation = "boot";
            };
            testing = {
              name = cfg.testingBranch;
              operation = "test";
            };
          };
        }
      ];
    };

    systemd = lib.mkIf cfg.allowReboot {
      services.comin-nightly-reboot = {
        description = "Reboot into queued NixOS generation when required";
        serviceConfig.Type = "oneshot";
        path = [
          pkgs.coreutils
          pkgs.systemd
          pkgs.util-linux
        ];
        script = ''
          set -euo pipefail
          [ -f ${rebootFlag} ] || exit 0
          booted="$(readlink -f /run/booted-system)"
          next="$(readlink -f /nix/var/nix/profiles/system)"
          if [ "$booted" != "$next" ]; then
            reasons="$(cat ${rebootFlag} 2>/dev/null || echo unknown)"
            logger -t comin-gitops -p user.notice "NIGHTLY_REBOOT host=${host} reasons=$reasons"
            exec systemctl reboot
          fi
          rm -f ${rebootFlag}
        '';
      };

      timers.comin-nightly-reboot = {
        description = "Nightly check for queued NixOS reboots";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.rebootCalendar;
          RandomizedDelaySec = "20min";
          Persistent = false;
        };
      };
    };
  };
}
