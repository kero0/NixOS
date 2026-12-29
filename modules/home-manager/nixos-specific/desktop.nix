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
      downloaders.enable = true;
      niri.enable = true;
      noctalia.enable = true;
      theme.cursor.enable = true;
    };
  };
}
