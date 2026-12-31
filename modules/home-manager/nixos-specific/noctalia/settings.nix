{
  lib,
  config,
  ...
}:
let
  inherit (lib) mkIf;
  picturesDir =
    if config.xdg.userDirs.enable then
      config.xdg.userDirs.pictures
    else
      "${config.home.homeDirectory}/Pictures";
in
{
  config = mkIf config.my.home.noctalia.enable {
    programs.noctalia.settings = {
      shell = {
        polkit_agent = true;
        niri_overview_type_to_launch_enabled = true;
        clipboard_enabled = true;
        clipboard_keep_from_closed_apps = true;
        shadow.alpha = 0.0;
        panel.shadow = false;
        offline_mode = false;
        external_ip_enabled = false;
        telemetry_enabled = false;
        show_location = false;
        launcher.fetch_exchange_rates = false;
        launch_apps_as_systemd_services = true;
        screenshot = {
          directory = picturesDir;
          confirm_region = true;
          remember_last_region = true;
        };
      };

      theme = {
        mode = "light";
        source = "builtin";
        builtin = "Catppuccin";
      };

      wallpaper = {
        enabled = true;
        directory = "${config.xdg.configHome}/wallpapers";
        automation = {
          enabled = true;
          interval_seconds = 45 * 60;
          order = "random";
        };
      };

      backdrop = {
        enabled = true;
        blur_intensity = 0.0;
      };

      nightlight = {
        enabled = false;
        temperature_day = 6500;
        temperature_night = 4500;
      };

      hooks = {
        started = "noctalia msg caffeine-enable";
      };
    };
  };
}
