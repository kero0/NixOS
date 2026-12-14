{
  lib,
  config,
  ...
}:
let
  inherit (lib) mkIf optionalAttrs;
in
{
  config = mkIf config.my.home.hyprland.enable {
    wayland.windowManager.hyprland.settings = {
      window_rule =
        map
          (
            {
              class ? null,
              title ? null,
              sized ? false,
            }:
            {
              name = "float-${if title != null then title else class}";
              match.class = mkIf (class != null) class;
              match.title = mkIf (title != null) title;
              float = true;
            }
            // optionalAttrs sized {
              size = "(monitor_w*0.7) (monitor_h*0.7)";
              move = "(monitor_w*0.15) (monitor_h*0.1)";
            }
          )
          [
            {
              class = "Bitwarden";
              sized = true;
            }
            { class = ".*-nngceckbapebfimnlniiiahkandclblb-.*"; } # bitwarden browser ext
            { title = "^Bitwarden - Vivaldi$"; }
            { title = "^Vivaldi Settings:.*"; }
            { class = "com.onepassword.OnePassword"; }
            { class = "1Password"; }
            {
              class = "xdg-desktop-portal-gtk";
              sized = true;
            }
            { class = "^(org\\.gnome\\.FileRoller|[Ff]ile-roller)$"; }
          ];
    };
  };
}
