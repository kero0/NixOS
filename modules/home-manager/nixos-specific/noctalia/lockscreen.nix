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
      lockscreen = {
        enabled = true;
        lock_before_suspend = true;
        grace_period_seconds = 5;
        fingerprint = true;
        blurred_desktop = false;
        blur_intensity = 0.0;
      };

      lockscreen_widgets = {
        enabled = false;
        schema_version = 2;
        widget_order = [ "lockscreen-login-box@eDP-1" ];
        widget."lockscreen-login-box@eDP-1" = {
          type = "login_box";
          output = "eDP-1";
          cx = 960.0;
          cy = 898.0;
          box_width = 810.0;
          box_height = 196.0;
          placement_width = 1920.0;
          placement_height = 1080.0;
          rotation = 0.0;
          settings = {
            show_media = false;
            show_media_controls = false;
          };
        };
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
    };
  };
}
