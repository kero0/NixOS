{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.autoUpgrade;
  host = config.networking.hostName;

  postDeployScript = pkgs.writeShellScript "comin-post-deploy-darwin" ''
    set -euo pipefail
    status="''${COMIN_STATUS:-}"
    sha="''${COMIN_GIT_SHA:-unknown}"
    short_sha="''${sha:0:8}"
    ref="''${COMIN_GIT_REF:-}"

    if [ "$status" = "failed" ]; then
      err="''${COMIN_ERROR_MSG:-unknown error}"
      /usr/bin/osascript -e "display notification \"$ref ($short_sha): $err\" with title \"comin deploy failed\"" 2>/dev/null || true
    elif [ "$status" = "done" ]; then
      /usr/bin/osascript -e "display notification \"Switched to $ref ($short_sha)\" with title \"comin updated\"" 2>/dev/null || true
    fi
  '';
in
{
  options.my.autoUpgrade = {
    enable = lib.mkEnableOption "GitOps updates via comin from github:kero0/NixOS";
    branch = lib.mkOption {
      type = lib.types.str;
      default = "deployed";
      description = "Main branch tracked by comin (promoted by CI after Cachix push).";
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
  };

  config = lib.mkIf cfg.enable {
    services.comin = {
      enable = true;
      hostname = host;
      postDeploymentCommand = postDeployScript;
      remotes = [
        {
          name = "origin";
          url = "https://github.com/kero0/NixOS.git";
          poller.period = cfg.pollPeriod;
          branches = {
            main = {
              name = cfg.branch;
              operation = "switch";
            };
            testing = {
              name = cfg.testingBranch;
              operation = "test";
            };
          };
        }
      ];
    };
  };
}
