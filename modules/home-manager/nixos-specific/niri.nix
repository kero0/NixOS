{
  inputs,
  pkgs,
  lib,
  config,
  osConfig ? { },
  ...
}:
let
  inherit (lib)
    mapAttrsRecursiveCond
    mkDefault
    mkEnableOption
    mkIf
    mkOption
    optionalAttrs
    types
    ;
  cfg = config.my.home.niri;

  mkDefaultRecursive = mapAttrsRecursiveCond (v: v != { }) (_: mkDefault);
  spawn = cmd: { spawn = cmd; };
  spawn-sh = cmd: { spawn-sh = cmd; };
  spawn-sh-locked = cmd: {
    _props.allow-when-locked = true;
    spawn-sh = cmd;
  };

  terminal = "${config.programs.kitty.package}/bin/kitty";
  dropkitty = "${inputs.noctalia-community-plugins}/dropkitty/bin/dropkitty";
  fileManager = "thunar";
  picturesDir =
    if config.xdg.userDirs.enable then
      config.xdg.userDirs.pictures
    else
      "${config.home.homeDirectory}/Pictures";

  toKDL = lib.hm.generators.toKDL { escapeBackslashes = true; };

  kdlConfig = cfg.settings // {
    _children =
      (cfg.settings._children or [ ])
      ++ (map (rule: { window-rule = rule; }) cfg.windowRules)
      ++ (map (rule: { layer-rule = rule; }) cfg.layerRules)
      ++ (lib.mapAttrsToList (name: outCfg: {
        output = outCfg // {
          _args = [ name ];
        };
      }) cfg.outputs);
  };

  rawConfig = pkgs.writeText "niri-config.kdl" (toKDL kdlConfig);

  validatedConfig = pkgs.runCommand "niri-config.kdl" { } ''
    ${lib.getExe pkgs.niri} validate -c ${rawConfig}
    cp ${rawConfig} $out
  '';
in
{
  options.my.home.niri = {
    enable = mkEnableOption "Enable Niri scrollable-tiling Wayland compositor";

    cursor = {
      theme = mkOption {
        type = types.nullOr types.str;
        default = if config.home.pointerCursor.enable then config.home.pointerCursor.name else null;
        description = "XCursor theme name for Niri.";
      };

      size = mkOption {
        type = types.int;
        default = if config.home.pointerCursor.enable then config.home.pointerCursor.size else 24;
        description = "Cursor size in pixels (used for Niri cursor and XCURSOR_SIZE).";
      };
    };

    keyboard = {
      layout = mkOption {
        type = types.str;
        default = "us";
        description = "XKB keyboard layout.";
      };

      options = mkOption {
        type = types.nullOr types.str;
        default =
          if config.home.keyboard != null && config.home.keyboard.options != [ ] then
            lib.concatStringsSep "," config.home.keyboard.options
          else
            null;
        description = "Optional XKB keyboard options (defaults to home.keyboard.options).";
      };
    };

    touchpad = {
      tap = mkOption {
        type = types.bool;
        default = true;
        description = "Enable tap-to-click on the touchpad.";
      };

      dwt = mkOption {
        type = types.bool;
        default = true;
        description = "Disable touchpad while typing.";
      };

      naturalScroll = mkOption {
        type = types.bool;
        default = true;
        description = "Enable natural scrolling on the touchpad.";
      };

      accelProfile = mkOption {
        type = types.enum [
          "adaptive"
          "flat"
        ];
        default = "adaptive";
        description = "Touchpad pointer acceleration profile.";
      };

      accelSpeed = mkOption {
        type = types.float;
        default = 0.0;
        description = "Touchpad pointer acceleration speed (-1.0 to 1.0).";
      };

      scrollFactor = mkOption {
        type = types.float;
        default = 0.5;
        description = "Touchpad scroll speed multiplier.";
      };
    };

    mouse = {
      naturalScroll = mkOption {
        type = types.bool;
        default = false;
        description = "Enable natural scrolling on mice.";
      };

      accelProfile = mkOption {
        type = types.nullOr (
          types.enum [
            "adaptive"
            "flat"
          ]
        );
        default = null;
        description = "Optional mouse pointer acceleration profile.";
      };

      accelSpeed = mkOption {
        type = types.nullOr types.float;
        default = null;
        description = "Optional mouse pointer acceleration speed (-1.0 to 1.0).";
      };
    };

    outputs = mkOption {
      type = types.attrsOf (types.attrsOf types.anything);
      default = { };
      description = "Per-output Niri KDL configuration keyed by output name (e.g. eDP-1).";
    };

    windowRules = mkOption {
      type = types.listOf (types.attrsOf types.anything);
      default = [ ];
      description = "List of Niri window-rule KDL attribute sets.";
    };

    layerRules = mkOption {
      type = types.listOf (types.attrsOf types.anything);
      default = [ ];
      description = "List of Niri layer-rule KDL attribute sets.";
    };

    settings = mkOption {
      type = types.attrsOf types.anything;
      default = { };
      description = "Freeform Niri KDL configuration tree rendered with lib.hm.generators.toKDL.";
    };
  };

  config = mkIf cfg.enable {
    my.home.niri = {
      settings = mkDefaultRecursive {
        environment = {
          XCURSOR_SIZE = toString cfg.cursor.size;
          QT_QPA_PLATFORMTHEME = "qt5ct";
          NIXOS_OZONE_WL = "1";
          ELECTRON_OZONE_PLATFORM_HINT = "wayland";
        };

        cursor = {
          xcursor-size = cfg.cursor.size;
        }
        // optionalAttrs (cfg.cursor.theme != null) {
          xcursor-theme = cfg.cursor.theme;
        };

        input = {
          keyboard.xkb = {
            layout = cfg.keyboard.layout;
          }
          // optionalAttrs (cfg.keyboard.options != null) {
            options = cfg.keyboard.options;
          };

          touchpad = {
            accel-profile = cfg.touchpad.accelProfile;
            accel-speed = cfg.touchpad.accelSpeed;
            scroll-factor = cfg.touchpad.scrollFactor;
          }
          // optionalAttrs cfg.touchpad.tap { tap = { }; }
          // optionalAttrs cfg.touchpad.dwt { dwt = { }; }
          // optionalAttrs cfg.touchpad.naturalScroll { natural-scroll = { }; };

          mouse =
            optionalAttrs cfg.mouse.naturalScroll { natural-scroll = { }; }
            // optionalAttrs (cfg.mouse.accelProfile != null) {
              accel-profile = cfg.mouse.accelProfile;
            }
            // optionalAttrs (cfg.mouse.accelSpeed != null) {
              accel-speed = cfg.mouse.accelSpeed;
            };

          focus-follows-mouse._props.max-scroll-amount = "0%";
        };

        layout = {
          gaps = 4;
          center-focused-column = "never";

          preset-column-widths._children = [
            { proportion = 0.33; }
            { proportion = 0.5; }
            { proportion = 0.67; }
            { proportion = 1.0; }
          ];

          default-column-width.proportion = 1.0;

          focus-ring = {
            width = 2;
          };
        };

        prefer-no-csd = { };

        screenshot-path = "${picturesDir}/%Y-%m-%d-%H-%M-%S-screenshot.png";

        debug.honor-xdg-activation-with-invalid-serial = { };

        blur.off = { };

        binds = {
          # Noctalia panels & switcher
          "Mod+S" = spawn-sh "noctalia msg panel-toggle launcher";
          "Mod+Space" = spawn-sh "noctalia msg panel-toggle control-center";
          "Mod+Shift+C" = spawn-sh "noctalia msg panel-toggle session";
          "Mod+Shift+V" = spawn-sh "noctalia msg panel-toggle clipboard";
          "Mod+Comma" = spawn-sh "noctalia msg settings-toggle";
          "Alt+Tab" = spawn-sh "noctalia msg window-switcher hold";
          "Alt+Shift+Tab" = spawn-sh "noctalia msg window-switcher hold reverse";

          # Apps
          "Mod+Return" =
            spawn [
              dropkitty
              "toggle"
            ]
            // {
              _props.repeat = false;
            };
          "Mod+Alt+Return" =
            spawn [
              dropkitty
              "size"
            ]
            // {
              _props.repeat = false;
            };
          "Mod+Ctrl+Return" = spawn terminal;
          "Mod+Shift+Return" = spawn fileManager;

          # Window & overview controls
          "Mod+O" = {
            _props.repeat = false;
            toggle-overview = { };
          };
          "Mod+Shift+Q" = {
            _props.repeat = false;
            close-window = { };
          };
          "Mod+T".toggle-window-floating = { };
          "Mod+F".fullscreen-window = { };

          # Within-workspace column navigation & resizing
          "Mod+K".focus-column-left = { };
          "Mod+J".focus-column-right = { };
          "Mod+Shift+K".move-column-left = { };
          "Mod+Shift+J".move-column-right = { };
          "Mod+Ctrl+K".switch-preset-column-width = { };
          "Mod+Ctrl+J".switch-preset-column-width-back = { };

          # Between-workspace navigation
          "Mod+P".focus-workspace-up = { };
          "Mod+N".focus-workspace-down = { };
          "Mod+Shift+P".move-column-to-workspace-up = { };
          "Mod+Shift+N".move-column-to-workspace-down = { };
          "Mod+Ctrl+P".move-workspace-up = { };
          "Mod+Ctrl+N".move-workspace-down = { };

          # Numbered workspaces
          "Mod+1".focus-workspace = 1;
          "Mod+2".focus-workspace = 2;
          "Mod+3".focus-workspace = 3;
          "Mod+4".focus-workspace = 4;
          "Mod+5".focus-workspace = 5;
          "Mod+6".focus-workspace = 6;
          "Mod+7".focus-workspace = 7;
          "Mod+8".focus-workspace = 8;
          "Mod+9".focus-workspace = 9;
          "Mod+0".focus-workspace = 10;

          "Mod+Shift+1".move-column-to-workspace = 1;
          "Mod+Shift+2".move-column-to-workspace = 2;
          "Mod+Shift+3".move-column-to-workspace = 3;
          "Mod+Shift+4".move-column-to-workspace = 4;
          "Mod+Shift+5".move-column-to-workspace = 5;
          "Mod+Shift+6".move-column-to-workspace = 6;
          "Mod+Shift+7".move-column-to-workspace = 7;
          "Mod+Shift+8".move-column-to-workspace = 8;
          "Mod+Shift+9".move-column-to-workspace = 9;
          "Mod+Shift+0".move-column-to-workspace = 10;

          # Screenshots
          "Print" = spawn-sh "noctalia msg screenshot-region";
          "Shift+Print" = spawn-sh "noctalia msg screenshot-region";
          "Ctrl+Print" = spawn-sh "noctalia msg screenshot-fullscreen";
          "Alt+Print" = spawn-sh "noctalia msg screenshot-window";

          # Audio, brightness & media
          "XF86AudioRaiseVolume" = spawn-sh-locked "noctalia msg volume-up";
          "XF86AudioLowerVolume" = spawn-sh-locked "noctalia msg volume-down";
          "XF86AudioMute" = spawn-sh-locked "noctalia msg volume-mute";
          "XF86AudioMicMute" = spawn-sh-locked "noctalia msg mic-mute";
          "XF86MonBrightnessUp" = spawn-sh-locked "noctalia msg brightness-up";
          "XF86MonBrightnessDown" = spawn-sh-locked "noctalia msg brightness-down";

          "XF86AudioPlay" = spawn-sh-locked "noctalia msg media toggle";
          "XF86PickupPhone" = spawn-sh-locked "noctalia msg media toggle";
          "XF86HangupPhone" = spawn-sh-locked "noctalia msg media toggle";
          "XF86AudioNext" = spawn-sh-locked "noctalia msg media next";
          "XF86AudioPrev" = spawn-sh-locked "noctalia msg media previous";
          "Mod+A" = spawn-sh "audio-relay-toggle" // {
            _props.repeat = false;
          };
        };
      };

      windowRules = [
        {
          geometry-corner-radius = 10;
          clip-to-geometry = true;
        }
        {
          match._props.app-id = "^dev\\.noctalia\\.Noctalia$";
          open-floating = true;
          # default-column-width.fixed = 1080;
          # default-window-height.fixed = 920;
        }
        {
          _children = [
            { match._props.app-id = "^Bitwarden$"; }
            { match._props.app-id = "^xdg-desktop-portal-gtk$"; }
          ];
          open-floating = true;
          default-column-width.proportion = 0.7;
          default-window-height.proportion = 0.7;
        }
        {
          _children = [
            { match._props.app-id = ".*-nngceckbapebfimnlniiiahkandclblb-.*"; }
            { match._props.title = "^Bitwarden - Vivaldi$"; }
            { match._props.title = "^Vivaldi Settings:.*"; }
            { match._props.app-id = "^com\\.onepassword\\.OnePassword$"; }
            { match._props.app-id = "^1Password$"; }
            { match._props.app-id = "^xarchiver$"; }
          ];
          open-floating = true;
        }
      ];

      layerRules = [
        {
          match._props.namespace = "^noctalia-backdrop";
          place-within-backdrop = true;
        }
      ];
    };

    home.packages = with pkgs; [
      playerctl
      wdisplays
      wl-clipboard
      xwayland-satellite
    ];

    services = {
      udiskie = {
        enable = true;
        notify = true;
      };
      wluma = mkIf (osConfig.hardware.sensor.iio.enable or true) {
        enable = true;
        settings = {
          als.iio = {
            path = "";
            thresholds = {
              "0" = "night";
              "20" = "dark";
              "80" = "dim";
              "250" = "normal";
              "500" = "bright";
              "800" = "outdoors";
            };
          };
        };
      };
    };

    xdg = {
      configFile."niri/config.kdl".source = validatedConfig;
      mimeApps = {
        enable = mkDefault true;
        defaultApplications."inode/directory" = "thunar.desktop";
      };
    };
  };
}
