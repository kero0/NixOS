{
  config,
  lib,
  pkgs,
  ...
}:
let
  path = lib.makeBinPath [
    pkgs.coreutils
    pkgs.curl
    pkgs.gawk
    pkgs.gnugrep
    pkgs.util-linux
    config.systemd.package
    config.hardware.nvidia.package.bin
    oracle-power
  ];
  oracle-power = pkgs.writeShellScriptBin "oracle-power" ''
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.curl
      ]
    }:$PATH
    ${builtins.readFile ../agent/oracle-power.sh}
  '';
  units = [
    "llama-server"
    "llama-aux"
    "agent-tools"
    "agent-net"
    "agent-net-proxy.socket"
    "agent-push.socket"
    "searx"
    "wyoming-faster-whisper-assist"
    "wyoming-piper-assist"
    "wyoming-openwakeword"
    "speech-api"
    "nvidia-persistenced"
    "sshd"
    "mail-sync.timer"
  ];
  # name:port of each wyoming server, from the uris in voice.nix
  wyoming =
    let
      w = config.services.wyoming;
      port = uri: lib.last (lib.splitString ":" uri);
    in
    [
      "piper:${port w.piper.servers.assist.uri}"
      "whisper:${port w.faster-whisper.servers.assist.uri}"
      "openwakeword:${port w.openwakeword.uri}"
    ];
  oracle-doctor = pkgs.writeShellScriptBin "oracle-doctor" ''
    export PATH=${path}:$PATH
    export ORACLE_UNITS="${lib.concatStringsSep " " units}"
    export ORACLE_WYOMING="${lib.concatStringsSep " " wyoming}"
    export ORACLE_VOICE="${config.services.wyoming.piper.servers.assist.voice}"
    export ORACLE_MODELS="$(cat /etc/oracle/models 2>/dev/null)"
    ${builtins.readFile ../agent/oracle-doctor.sh}
  '';
  ntfy = {
    NTFY_URL = "https://ntfy.whvdjsi.duckdns.org";
    NTFY_TOPIC = "oracle";
  };
in
{
  environment.systemPackages = [
    oracle-power
    oracle-doctor
  ];

  system.checks = [
    (pkgs.runCommand "oracle-power-tests" { } ''
      ${pkgs.bash}/bin/bash ${../agent/test-oracle-power.sh} ${../agent/oracle-power.sh}
      touch $out
    '')
  ];

  # performance only on the barrel charger, see oracle-power.sh
  services.udev.extraRules = ''
    SUBSYSTEM=="power_supply", ACTION=="change", RUN+="${config.systemd.package}/bin/systemctl start --no-block oracle-power.service"
  '';
  systemd = {
    services = {
      oracle-power = {
        description = "Pick the platform profile from the power source";
        environment = ntfy;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${oracle-power}/bin/oracle-power";
          ImportCredential = [ "ntfy-token" ];
        };
      };
      oracle-doctor = {
        description = "Check oracle's health";
        environment = ntfy;
        serviceConfig = {
          Type = "oneshot";
          ImportCredential = [ "ntfy-token" ];
        };
        # push only when something's wrong
        script = ''
          if ! out=$(${oracle-doctor}/bin/oracle-doctor); then
            echo "$out"
            t=$CREDENTIALS_DIRECTORY/ntfy-token
            [ -s "$t" ] && printf 'header = "Authorization: Bearer %s"\n' "$(cat "$t")" |
              ${pkgs.curl}/bin/curl -s -m 10 --config - -H "Title: oracle doctor" -H "Priority: 4" \
              -d "$(echo "$out" | grep -E '^(FAIL|warn)')" "$NTFY_URL/$NTFY_TOPIC" >/dev/null
            exit 1
          fi
          echo "$out" | tail -1
        '';
      };
    };
    timers = {
      oracle-power = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "20s";
          OnUnitActiveSec = "2min";
        };
      };
      oracle-doctor = {
        wantedBy = [ "timers.target" ];
        timerConfig.OnCalendar = "*-*-* 03:00";
      };
    };
  };
}
