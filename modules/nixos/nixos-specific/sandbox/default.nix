{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkOption
    types
    ;
  cfg = config.my.sandboxes;
  vpns = lib.attrNames config.my.vpn.namespaces;

  json = pkgs.writeText "sandboxes.json" (
    builtins.toJSON {
      vpnRun = lib.getExe' config.my.vpn.package "vpn-run";
      steamRun = lib.getExe pkgs.steam-run;
      xwaylandSatellite = lib.getExe pkgs.xwayland-satellite;
      freshProc = true;
      sandboxes = lib.mapAttrs (
        _: sb:
        builtins.removeAttrs sb [
          "_module"
        ]
      ) cfg;
    }
  );

  mkSandbox =
    configFile:
    pkgs.writeShellApplication {
      name = "sandbox";
      runtimeInputs = with pkgs; [
        bubblewrap
        coreutils
        gnugrep
        jq
        util-linux
      ];
      text = builtins.replaceStrings [ "@config@" ] [ "${configFile}" ] (builtins.readFile ./sandbox.sh);
      derivationArgs.passthru.withConfig = mkSandbox;
    };
  sandbox-bin = mkSandbox json;
  sandbox = pkgs.symlinkJoin {
    name = "sandbox";
    paths = [
      sandbox-bin
      (pkgs.man-pages.fromFiles { "sandbox.1" = ./sandbox.1.md; })
    ]
    ++ lib.mapAttrsToList (
      name: _:
      pkgs.writeShellScriptBin "sandbox-${name}" ''
        exec ${lib.getExe sandbox-bin} run ${lib.escapeShellArg name} "$@"
      ''
    ) cfg;
    passthru.withConfig = mkSandbox;
    meta.mainProgram = "sandbox";
  };
in
{
  options.my.sandboxes = mkOption {
    default = { };
    description = ''
      Programs that only see their own home, run with bubblewrap as
      sandbox-NAME. For things like itch.io games: they can't overwrite your
      files, and by default can't reach the network.
    '';
    type = types.attrsOf (
      types.submodule (
        { name, ... }:
        {
          options = {
            command = mkOption {
              type = types.nullOr types.str;
              default = null;
              example = "~/Games/celeste/Celeste";
              description = "What sandbox-NAME runs, with its arguments after. null: the arguments are the command.";
            };
            home = mkOption {
              type = types.str;
              default = "~/.local/share/sandboxes/${name}";
              description = "Its home, mounted at your $HOME. ~ is your home.";
            };
            binds = mkOption {
              type = types.listOf types.str;
              default = [ ];
              example = [ "~/Games/celeste" ];
              description = "Paths it can read and write, at the same place.";
            };
            roBinds = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "Paths it can only read.";
            };
            network = mkOption {
              type = types.str;
              default = "none";
              description = ''
                none, host, or one of my.vpn.namespaces: then it runs through
                vpn-run and only gets out through that vpn.
              '';
            };
            gpu = mkOption {
              type = types.bool;
              default = true;
              description = "/dev/dri, the GL and Vulkan drivers and /sys.";
            };
            audio = mkOption {
              type = types.bool;
              default = true;
              description = ''
                PipeWire's and its PulseAudio server's sockets. That's all of
                PipeWire: microphones and cameras too, so off for anything you
                don't trust with them.
              '';
            };
            input = mkOption {
              type = types.bool;
              default = false;
              description = "Gamepads only: the event devices udev marks as joysticks, /dev/input/js* and udev's database. Not keyboards, hidraw or uinput.";
            };
            display = mkOption {
              type = types.enum [
                "wayland"
                "x11"
                "none"
              ];
              default = "x11";
              description = ''
                x11: a private X server (xwayland-satellite) for it, so it can't see
                other X11 programs' windows or keys. wayland trusts it with the
                compositor: Hyprland lets any client use the virtual keyboard,
                screencopy and clipboard protocols.
              '';
            };
            fhs = mkOption {
              type = types.bool;
              default = true;
              description = "Run it in steam-run, for prebuilt Linux binaries.";
            };
          };
        }
      )
    );
  };

  config = lib.mkIf (cfg != { }) {
    assertions = lib.mapAttrsToList (name: sb: {
      assertion = lib.elem sb.network (
        [
          "none"
          "host"
        ]
        ++ vpns
      );
      message = "my.sandboxes.${name}.network is ${sb.network}: none, host or one of my.vpn.namespaces (${toString vpns})";
    }) cfg;
    environment.systemPackages = [ sandbox ];
  };
}
