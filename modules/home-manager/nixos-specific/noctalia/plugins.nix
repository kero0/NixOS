{
  inputs,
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
    };
  };
}
