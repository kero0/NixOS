{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  python = config.services.oracle.python.withPackages (ps: [ ps.httpx ]);
  command = pkgs.writeShellScript "oracle-remote-chat-with-pr-overviews" ''
    export ORACLE_LIB=${inputs.oracle}/agent
    exec ${python}/bin/python3 -I ${./remote-pr-overviews.py}
  '';
  tests = pkgs.runCommand "oracle-pr-overviews-tests" { } ''
    export ORACLE_LIB=${inputs.oracle}/agent
    export PR_OVERVIEW_SCRIPT=${./remote-pr-overviews.py}
    ${python}/bin/python3 -I -B ${./test-remote-pr-overviews.py}
    touch "$out"
  '';
in
lib.mkIf config.services.oracle.remoteChat.enable {
  systemd.services.oracle-remote-chat.serviceConfig.ExecStart = lib.mkForce command;
  system.checks = [ tests ];
}
