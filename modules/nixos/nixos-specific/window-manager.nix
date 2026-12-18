{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkDefault mkIf;
  cfg = config.my.desktop;
in
{
  config = mkIf cfg.enable {
    my = mkDefault {
      gaming.enable = true;
      samba.enable = true;
      scripts.enable = true;
      virtualization.enable = true;
      vpn.enable = true;
      services = {
        basic.enable = true;
        tailscale.enable = true;
      };

      sandbox = {
        enable = true;
        packages.main = with pkgs; [
          python3
          nodejs
        ];
        fileManagers = [
          "games"
          "games-offline"
        ];
        browsers = [
          {
            sandbox = "main";
            browser = "chromium";
          }
          {
            sandbox = "research";
            browser = "chromium";
          }
          {
            sandbox = "school";
            browser = "chromium";
          }
          {
            sandbox = "main";
            browser = "vivaldi";
          }
          {
            sandbox = "games";
            browser = "vivaldi";
          }
        ];
      };
    };

    programs = {
      hyprland = {
        enable = true;
        withUWSM = true;
      };
      seahorse.enable = true;
      nix-ld.enable = true;
    };
    systemd.oomd.enableUserSlices = true;
    security.pam.services = {
      hyprlock = { };
      ${config.my.user.username}.enableGnomeKeyring = true;
    };
    services = {
      devmon.enable = true;
      gnome.gnome-keyring.enable = true;
      udisks2.enable = true;
      displayManager = {
        autoLogin = {
          enable = false;
          user = config.my.user.username;
        };
        defaultSession = "hyprland-uwsm";
        gdm.enable = true;
      };
    };
  };
}
