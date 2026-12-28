{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.my.deploy;
in
{
  options.my.deploy = {
    hostname = mkOption {
      type = types.str;
      default = config.networking.hostName;
      description = "SSH target hostname used for deployment.";
    };
    sshUser = mkOption {
      type = types.str;
      default = config.my.services.ssh.user;
      description = "SSH user used to connect to the target host during deployment.";
    };
    sshPort = mkOption {
      type = types.port;
      default = config.my.services.ssh.port;
      description = "SSH port used to connect to the target host during deployment.";
    };
    sshOpts = mkOption {
      type = types.listOf types.str;
      default = [
        "-p"
        (toString cfg.sshPort)
      ];
      description = "Extra SSH options passed during deployment.";
    };
    user = mkOption {
      type = types.str;
      default = "root";
      description = "System user to activate the profile as (deploy-rs).";
    };
    interactiveSudo = mkOption {
      type = types.bool;
      default = config.security.sudo.wheelNeedsPassword;
      description = "Whether privilege escalation on the target host requires a password prompt.";
    };
    remoteBuild = mkOption {
      type = types.bool;
      default = true;
      description = "Build the system configuration on the target host during deployment instead of on the local machine.";
    };
  };
}
