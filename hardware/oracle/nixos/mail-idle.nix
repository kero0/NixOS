{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.oracle;
  state = "/var/lib/mail-sync";
  trigger = "${state}/trigger";
  inherit (cfg.mail) accounts;
  inherit (import "${inputs.oracle}/modules/lib.nix") private;

  oauth = pkgs.writeShellScriptBin "mail-idle-oauth" ''
    account="$1"
    exec ${pkgs.util-linux}/bin/flock "${state}/tokens/$account.lock" \
      ${pkgs.python3}/bin/python3 -I ${inputs.oracle}/agent/mutt_oauth2.py \
      "${state}/tokens/$account.json"
  '';

  triggerCmd = pkgs.writeShellScript "mail-sync-trigger" ''
    ${pkgs.coreutils}/bin/date +%s > ${trigger}
  '';

  mkIdleConfig =
    name: account:
    pkgs.writeText "mail-idle-${name}.json" (
      builtins.toJSON {
        inherit (account) host;
        port = 993;
        tls = true;
        tlsOptions.starttls = false;
        username = account.address;
        passwordCmd = "${oauth}/bin/mail-idle-oauth ${name}";
        xoauth2 = true;
        boxes = [ "INBOX" ];
        onNewMail = "${triggerCmd}";
      }
    );

  mkIdleService =
    name: account:
    lib.nameValuePair "mail-idle-${name}" {
      description = "IMAP IDLE watcher for ${name} (triggers mail-sync on new mail)";
      wantedBy = [ "multi-user.target" ];
      requires = [ "firewall.service" ];
      after = [
        "network-online.target"
        "firewall.service"
        "mail-sync.service"
      ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "simple";
        User = "mail-sync";
        Group = "mail-read";
        Restart = "on-failure";
        RestartSec = "30s";
        ReadWritePaths = [ state ];
        MemoryMax = "128M";
        Nice = 10;
        # Same network & filesystem sandbox as mail-sync.service: internet over IPv4 only, no LAN
        IPAddressAllow = [ "localhost" ];
        IPAddressDeny = private;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_UNIX"
        ];
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        ProtectProc = "invisible";
        ProcSubset = "pid";
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged @resources"
        ];
        UMask = "0027";
        InaccessiblePaths = [
          "-/nix/var/nix/daemon-socket"
          "-/run/dbus/system_bus_socket"
          "-/run/btrfs-root"
          "-/var/lib/agent-tools"
          "-/var/lib/agent-net"
        ];
      };
      script = ''
        if [ ! -s "${state}/tokens/${name}.json" ]; then
          echo "${name}: no token yet, skipping IMAP IDLE"
          exit 0
        fi
        exec ${lib.getExe pkgs.goimapnotify} -wait 5 -conf ${mkIdleConfig name account}
      '';
    };
in
{
  config = lib.mkIf (cfg.enable && cfg.mail.enable) {
    # Replace hourly polling with a single sync on boot (to catch mail missed while offline);
    # live mail arrivals are handled by IMAP IDLE below.
    systemd = {
      timers.mail-sync.timerConfig = lib.mkForce {
        OnBootSec = "2min";
      };

      paths.mail-sync-trigger = {
        description = "Trigger mail-sync when IMAP IDLE receives new mail";
        wantedBy = [ "multi-user.target" ];
        pathConfig = {
          PathChanged = trigger;
          Unit = "mail-sync.service";
        };
      };

      services = lib.mapAttrs' mkIdleService accounts;
    };
  };
}
