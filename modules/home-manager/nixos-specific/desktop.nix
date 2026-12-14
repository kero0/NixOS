{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkDefault mkIf;
  cfg = config.my.home.desktop;
in
{
  config = mkIf (cfg.enable && cfg.gui.enable) {
    my.home = mkDefault {
      applets.enable = true;
      clipboard-manager.enable = true;
      downloaders.enable = true;
      notification-manager.enable = true;
      rofi.enable = true;
      theme.cursor.enable = true;

      hyprland = {
        enable = true;
        lock.enable = true;
        pyprland.enable = true;
        waybar.enable = true;
      };
    };
  };
}
