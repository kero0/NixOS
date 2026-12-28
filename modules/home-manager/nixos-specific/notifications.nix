{
  pkgs,
  lib,
  config,
  ...
}:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.my.home.notification-manager;
in
{
  options.my.home.notification-manager.enable = mkEnableOption "Enable notification manager/center";
  config = mkIf cfg.enable {
    xdg.configFile."swaync/config.json".text = builtins.toJSON {
      "$schema" = "${pkgs.swaynotificationcenter}/etc/xdg/swaync/configSchema.json";
      widgets = [
        "inhibitors"
        "title"
        "dnd"
        "mpris"
        "notifications"
      ];
      widget-config = {
        inhibitors = {
          text = "Inhibitors";
          button-text = "Clear All";
          clear-all-button = true;
        };
        title = {
          text = "Notifications";
          clear-all-button = true;
          button-text = "Clear All";
        };
        dnd.text = "Do Not Disturb";
        mpris = {
          autohide = true;
          show-album-art = "always";
          loop-carousel = true;
        };
        notifications.vexpand = true;
      };
    };

    systemd.user.services.swaync = {
      Unit = {
        Description = "Notification center";
        PartOf = [ "wayland-session.target" ];
        After = [ "wayland-session.target" ];
        ConditionEnvironment = "WAYLAND_DISPLAY";
      };

      Service = {
        Type = "simple";
        ExecStart = "${pkgs.swaynotificationcenter}/bin/swaync";
        Restart = "always";
      };

      Install = {
        WantedBy = [ "wayland-session.target" ];
      };
    };
  };
}
