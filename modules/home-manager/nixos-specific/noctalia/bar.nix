{
  lib,
  config,
  ...
}:
let
  inherit (lib) mkIf;
in
{
  config = mkIf config.my.home.noctalia.enable {
    programs.noctalia.settings = {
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
}
