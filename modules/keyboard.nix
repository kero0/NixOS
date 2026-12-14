{
  config,
  lib,
  options,
  pkgs,
  osConfig ? { },
  ...
}:
let
  inherit (lib)
    mkIf
    mkMerge
    mkOption
    optionalAttrs
    types
    ;
  cfg = config.my.keyboard;
  isDarwinSystem = options ? system && options.system ? keyboard;
  isNixosSystem = options ? services && options.services ? keyd;
  isHomeManager = options ? home && options.home ? keyboard;
in
{
  options.my.keyboard.enable = mkOption {
    type = types.bool;
    default = true;
    description = "Map Caps Lock to Escape on tap and Control on hold across macOS, NixOS, and standalone Linux Home Manager";
  };

  config = mkMerge [
    (mkIf cfg.enable (
      optionalAttrs isDarwinSystem {
        system.keyboard = {
          enableKeyMapping = true;
          userKeyMapping = [
            # caps lock to ctrl
            {
              HIDKeyboardModifierMappingSrc = 30064771129;
              HIDKeyboardModifierMappingDst = 30064771296;
            }
            # swap ctrl and fn
            {
              HIDKeyboardModifierMappingSrc = 30064771296;
              HIDKeyboardModifierMappingDst = 1095216660483;
            }
            {
              HIDKeyboardModifierMappingSrc = 1095216660483;
              HIDKeyboardModifierMappingDst = 30064771296;
            }
          ];
        };
      }
      // optionalAttrs isNixosSystem {
        services.keyd = {
          enable = true;
          keyboards.default = {
            ids = [ "*" ];
            settings.main.capslock = "overload(control, esc)";
          };
        };
      }
    ))
    (mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux && !(osConfig.services.keyd.enable or false))
      (
        optionalAttrs isHomeManager {
          dconf.settings."org/gnome/desktop/input-sources".xkb-options = [ "ctrl:nocaps" ];
          home.keyboard.options = [ "ctrl:nocaps" ];
        }
      )
    )
  ];
}
