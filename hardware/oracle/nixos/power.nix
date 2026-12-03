{
  config,
  lib,
  pkgs,
  ...
}:
let
  oracle-power = pkgs.writeShellScriptBin "oracle-power" ''
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.curl
      ]
    }:$PATH
    ${builtins.readFile ../power/oracle-power.sh}
  '';
  inherit (config.services.oracle) ntfy;
in
{
  environment.systemPackages = [ oracle-power ];

  system.checks = [
    (pkgs.runCommand "oracle-power-tests" { } ''
      ${pkgs.bash}/bin/bash ${../power/test-oracle-power.sh} ${../power/oracle-power.sh}
      touch $out
    '')
  ];

  # what's only true of this laptop, for oracle-doctor
  services.oracle.doctor.extraChecks = ''
    export PATH=${oracle-power}/bin:$PATH
    ${builtins.readFile ../power/doctor-checks.sh}
  '';

  # performance only on the barrel charger, see oracle-power.sh
  services.udev.extraRules = ''
    SUBSYSTEM=="power_supply", ACTION=="change", RUN+="${config.systemd.package}/bin/systemctl start --no-block oracle-power.service"
  '';
  systemd = {
    services.oracle-power = {
      description = "Pick the platform profile from the power source";
      environment = {
        NTFY_URL = ntfy.url;
        NTFY_TOPIC = ntfy.topic;
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${oracle-power}/bin/oracle-power";
        ImportCredential = [ "ntfy-token" ];
      };
    };
    timers.oracle-power = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "20s";
        OnUnitActiveSec = "2min";
      };
    };
  };
}
