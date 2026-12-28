{
  pkgs,
  lib,
  config,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;
  cfg = config.my.home.clipboard-manager;
  cliphistCfg = config.services.cliphist;
  extraOptionsStr = lib.escapeShellArgs cliphistCfg.extraOptions;
  excludePattern = lib.concatStringsSep "|" cfg.excludedApps;

  cliphistStoreFiltered = pkgs.writeShellApplication {
    name = "cliphist-store-filtered";
    runtimeInputs = [
      cliphistCfg.package
      pkgs.gnugrep
      pkgs.hyprland
      pkgs.jq
    ];
    text = ''
      if [ "''${CLIPBOARD_STATE:-}" = "sensitive" ]; then
        exit 0
      fi

      ${lib.optionalString (cfg.excludedApps != [ ]) ''
        active_classes="$(
          hyprctl activewindow -j 2>/dev/null \
            | jq -r '[.class, .initialClass] | map(select(. != null and . != "")) | join("\n")' \
            || true
        )"
        if [ -n "$active_classes" ] && printf '%s\n' "$active_classes" | grep -iEq ${lib.escapeShellArg excludePattern}; then
          exit 0
        fi
      ''}

      exec cliphist ${extraOptionsStr} store
    '';
  };

  clipboardErase = pkgs.writeShellApplication {
    name = "clipboard-erase";
    runtimeInputs = [
      cliphistCfg.package
      cliphistCfg.clipboardPackage
      config.programs.rofi.finalPackage
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.libnotify
    ];
    text = ''
      entries="$(cliphist list || true)"

      if [ -z "$entries" ]; then
        notify-send -a clipboard-erase "Clipboard history is already empty"
        exit 0
      fi

      selected="$(
        {
          printf '%s\n' "$entries"
        } | rofi -dmenu -multi-select -i -p "Erase clipboard (Shift+Enter: multi)"
      )" || exit 0

      [ -n "$selected" ] || exit 0

      current_hash="$(wl-paste 2>/dev/null | sha256sum | cut -d' ' -f1 || true)"
      cleared_live=0
      count=0

      while IFS= read -r line; do
        [ -n "$line" ] || continue
        if [ "$cleared_live" -eq 0 ] && [ -n "$current_hash" ]; then
          item_hash="$(printf '%s\n' "$line" | cliphist decode 2>/dev/null | sha256sum | cut -d' ' -f1 || true)"
          if [ "$item_hash" = "$current_hash" ]; then
            wl-copy --clear || true
            wl-copy --primary --clear || true
            cleared_live=1
          fi
        fi
        printf '%s\n' "$line" | cliphist delete
        count=$((count + 1))
      done <<< "$selected"

      if [ "$count" -gt 0 ]; then
        suffix=""
        [ "$count" -ne 1 ] && suffix="s"
        notify-send -a clipboard-erase "Erased $count item$suffix from clipboard history"
      fi
    '';
  };
in
{
  options.my.home.clipboard-manager = {
    enable = mkEnableOption "Enable clipboard-manager";
    excludedApps = mkOption {
      type = types.listOf types.str;
      default = [
        "emacs"
        "vivaldi"
        "bitwarden"
        "keepassxc"
        "1password"
      ];
      description = "Case-insensitive regex patterns matched against Hyprland active window class/initialClass to exclude from cliphist.";
    };
  };

  config = mkIf cfg.enable {
    services.cliphist.enable = true;
    home.packages = [ clipboardErase ];

    systemd.user.services = {
      cliphist.Service.ExecStart = lib.mkForce "${lib.getExe' cliphistCfg.clipboardPackage "wl-paste"} --watch ${lib.getExe cliphistStoreFiltered}";
      cliphist-images = mkIf cliphistCfg.allowImages {
        Service.ExecStart = lib.mkForce "${lib.getExe' cliphistCfg.clipboardPackage "wl-paste"} --type image --watch ${lib.getExe cliphistStoreFiltered}";
      };
      wl-clip-persist = {
        Unit = {
          Description = "Persist clipboard when application exits";
          PartOf = [ "wayland-session.target" ];
          After = [ "wayland-session.target" ];
          ConditionEnvironment = "WAYLAND_DISPLAY";
        };

        Service = {
          Type = "simple";
          ExecStart = "${pkgs.wl-clip-persist}/bin/wl-clip-persist --clipboard both";
          Restart = "always";
        };

        Install = {
          WantedBy = [ "wayland-session.target" ];
        };
      };
    };

    wayland.windowManager.hyprland.settings.bind = [
      {
        _args = [
          (lib.mkLuaInline "mod .. \" + SHIFT + V\"")
          (lib.mkLuaInline ''hl.dsp.exec_cmd("rofi -modi clipboard:${pkgs.cliphist}/bin/cliphist-rofi-img -show clipboard -show-icons")'')
        ];
      }
      {
        _args = [
          (lib.mkLuaInline "mod .. \" + ALT + V\"")
          (lib.mkLuaInline ''hl.dsp.exec_cmd("${lib.getExe clipboardErase}")'')
        ];
      }
    ];
  };
}
