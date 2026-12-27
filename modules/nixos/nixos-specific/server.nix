{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkDefault
    mkEnableOption
    mkIf
    mkMerge
    mkOption
    types
    ;
  cfg = config.my.server;
in
{
  options.my.server = {
    enable = mkEnableOption "Common server preset";
    minimal = mkEnableOption "Low-overhead server preset";
    hardening.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable server hardening (auditd, fail2ban, firewall, strict SSH)";
    };
  };

  config = mkIf (pkgs.stdenv.hostPlatform.isLinux && cfg.enable) (mkMerge [
    {
      my = mkDefault {
        services = {
          ssh.enable = true;
          tailscale.enable = true;
        };
        user.enable = true;
      };
    }
    (mkIf cfg.minimal {
      catppuccin.enable = lib.mkForce false;
      my.user.shell = mkDefault "${pkgs.bashInteractive}/bin/bash";
      services.journald.settings.Journal.SystemMaxUse = mkDefault "100M";
    })
    (mkIf cfg.hardening.enable {
      security = {
        audit.enable = true;
        auditd.enable = true;
      };
      networking.firewall = {
        enable = true;
        logRefusedConnections = true;
      };

      services = {
        fail2ban = {
          enable = true;
          maxretry = 5;
          bantime = "12h";
        };
        openssh.settings = {
          KbdInteractiveAuthentication = false;
          PermitRootLogin = "no";
          X11Forwarding = false;
          AllowUsers = [ config.my.user.username ];
          MaxAuthTries = 3;
          LoginGraceTime = 20;
          AuthenticationMethods = "publickey";
          PermitTunnel = false;
        };
      };
    })
  ]);
}
