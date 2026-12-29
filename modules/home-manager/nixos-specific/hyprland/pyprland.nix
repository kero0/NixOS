{
  pkgs,
  lib,
  config,
  ...
}:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.my.home.hyprland.pyprland;
in
{
  options.my.home.hyprland.pyprland.enable = mkEnableOption "Enable pyprland utility";
  config = mkIf cfg.enable {
    home.packages = [ pkgs.pyprland ];
    systemd.user.services.pyprland = {
      Unit = {
        Description = "Helper tool for Hyprland";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
        ConditionEnvironment = "WAYLAND_DISPLAY";
      };

      Service = {
        Type = "simple";
        ExecStart = "${pkgs.pyprland}/bin/pypr";
        ExecStop = "${pkgs.bash}/bin/bash -c 'rm /tmp/hypr/*/.pyprland.sock'";
        Restart = "always";
      };

      Install = {
        WantedBy = [ "graphical-session.target" ];
      };
    };
    xdg.configFile."pypr/config.toml".source = (pkgs.formats.toml { }).generate "config.toml" {
      pyprland.plugins = [ "scratchpads" ];
      scratchpads = {
        bluetooth = {
          animation = "fromRight";
          command = "blueman-manager";
          class = "blueman-manager";
          max_size = "40% 70%";
          unfocus = "hide";
          lazy = true;
          smart_focus = true;
          preserve_aspect = true;
          margin = 0;
          multi = false;
        };
        term = {
          animation = "fromTop";
          command = "kitty --class kitty-dropterm";
          class = "kitty-dropterm";
          size = "100% 100%";
          max_size = "100% 100%";
          margin = 0;
          multi = false;
          preserve_aspect = true;
          smart_focus = true;
        };
        volume = {
          animation = "fromRight";
          command = "pavucontrol";
          class = "org.pulseaudio.pavucontrol";
          max_size = "40% 70%";
          unfocus = "hide";
          lazy = true;
          preserve_aspect = true;
          smart_focus = true;
          margin = 0;
          multi = false;
        };
      };
    };
  };
}
