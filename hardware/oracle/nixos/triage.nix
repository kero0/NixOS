{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.oracle;
  spoolDir = "/var/lib/oracle-triage";
  port = 8025;
  localChatPython = cfg.python.withPackages (ps: [
    ps.mcp
    ps.httpx
  ]);
  localChatCmd = pkgs.writeShellScript "oracle-chat-with-triage" ''
    export ORACLE_LIB=${inputs.oracle}/agent
    exec ${localChatPython}/bin/python3 -I ${./local-triage.py}
  '';
in
lib.mkIf cfg.enable {
  users = {
    users.oracle-triage = {
      isSystemUser = true;
      group = "oracle-triage";
    };
    groups.oracle-triage = { };
  };

  systemd.tmpfiles.rules = [
    "d ${spoolDir} 0755 oracle-triage oracle-triage -"
  ]
  ++ lib.optional cfg.remoteChat.enable "d ${spoolDir}/remote 2770 oracle-triage oracle-remote-chat -"
  ++ lib.optional cfg.chat.enable "d ${spoolDir}/local 2770 oracle-triage oracle-chat -";

  networking.firewall.interfaces.${cfg.interface}.allowedTCPPorts = [ port ];

  systemd.services = {
    oracle-triage-receiver = {
      description = "Receive Grafana failed-unit triage jobs for Oracle";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      environment = {
        TRIAGE_BIND = cfg.address;
        TRIAGE_PORT = toString port;
        TRIAGE_SPOOL_DIR = spoolDir;
      };
      serviceConfig = {
        ExecStart = "${cfg.python}/bin/python3 -I ${./triage-receiver.py}";
        User = "oracle-triage";
        Group = "oracle-triage";
        UMask = "0007";
        ReadWritePaths = [ spoolDir ];
        IPAddressAllow = [
          "localhost"
          cfg.chat.homeserverAddress
        ];
        IPAddressDeny = "any";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        Restart = "always";
        RestartSec = "5s";
      };
    };

    oracle-remote-chat = lib.mkIf cfg.remoteChat.enable {
      environment.ORACLE_TRIAGE_DIR = "${spoolDir}/remote";
      serviceConfig.ReadWritePaths = [ "${spoolDir}/remote" ];
    };

    oracle-chat = lib.mkIf cfg.chat.enable {
      environment.ORACLE_TRIAGE_DIR = "${spoolDir}/local";
      serviceConfig = {
        ExecStart = lib.mkForce localChatCmd;
        ReadWritePaths = [ "${spoolDir}/local" ];
      };
    };
  };
}
