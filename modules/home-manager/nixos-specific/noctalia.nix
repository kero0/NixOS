{
  inputs,
  pkgs,
  lib,
  config,
  ...
}:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.my.home.noctalia;
  picturesDir =
    if config.xdg.userDirs.enable then
      config.xdg.userDirs.pictures
    else
      "${config.home.homeDirectory}/Pictures";
in
{
  options.my.home.noctalia.enable = mkEnableOption "Enable Noctalia desktop shell";

  config = mkIf cfg.enable {
    home.packages = with pkgs; [
      jq
      util-linux
    ];

    programs.noctalia = {
      enable = true;
      systemd.enable = true;
      checkConfig = true;
      settings = {
        shell = {
          polkit_agent = true;
          niri_overview_type_to_launch_enabled = true;
          clipboard_enabled = true;
          clipboard_keep_from_closed_apps = true;
          shadow.alpha = 0.0;
          panel.shadow = false;
          offline_mode = true;
          external_ip_enabled = false;
          telemetry_enabled = false;
          show_location = false;
          launch_apps_as_systemd_services = true;
          screenshot = {
            directory = picturesDir;
            confirm_region = true;
            remember_last_region = true;
          };
        };

        plugins = {
          enabled = [ "lowcache/dropkitty" ];
          source = [
            {
              name = "official";
              kind = "git";
              location = "https://github.com/noctalia-dev/official-plugins";
              enabled = true;
            }
            {
              name = "community";
              kind = "path";
              location = "${inputs.noctalia-community-plugins}";
              enabled = true;
            }
          ];
        };

        plugin_settings."lowcache/dropkitty" = {
          orientation = "landscape";
          edge_h = "top";
          size = "full";
          normal_height = 50;
          bar_aware = true;
          opacity = 1.0;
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

        weather = {
          enabled = false;
        };

        lockscreen = {
          enabled = true;
          lock_before_suspend = true;
          grace_period_seconds = 5;
          fingerprint = true;
          blurred_desktop = false;
          blur_intensity = 0.0;
        };

        idle.behavior = {
          lock = {
            timeout = 300;
            action = "lock";
            enabled = true;
          };
          screen-off = {
            timeout = 380;
            action = "screen_off";
            enabled = true;
          };
          suspend = {
            timeout = 1800;
            action = "suspend";
            enabled = true;
          };
        };

        bar.main = {
          position = "top";
          radius = 10;
          margin_ends = 0;
          margin_edge = 0;
          concave_edge_corners = false;
          shadow = false;
          compositor_blur = false;
          start = [
            "taskbar"
            "active_window"
          ];
          center = [
            "media"
          ];
          end = [
            "caffeine"
            "network"
            "bluetooth"
            "volume"
            "brightness"
            "cpu"
            "ram"
            "power-profile"
            "battery"
            "clock"
            "control-center"
            "tray"
          ];
        };

        hooks = {
          started = "noctalia msg caffeine-enable";
        };

        widget = {
          clock = {
            format = "{:%_I:%M %p}";
            tooltip_format = "{:%A}\n{:%m-%d-%Y}";
          };

          cpu = {
            show_value = true;
            label_show_units = true;
            visualization = "none";
          };
          ram = {
            show_value = true;
            label_show_units = true;
            visualization = "none";
          };
          network = {
            show_label = false;
          };

          taskbar = {
            group_by_workspace = true;
            show_workspace_label = true;
            workspace_group_content = "icons";
          };
        };
      };
    };
  };
}
