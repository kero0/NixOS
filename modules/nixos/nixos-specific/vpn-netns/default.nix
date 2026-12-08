{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkIf
    mkOption
    types
    ;
  cfg = config.my.vpn;

  json = pkgs.writeText "vpn-netns.json" (
    builtins.toJSON {
      inherit (cfg) hide;
      namespaces = lib.mapAttrs (_: ns: { inherit (ns) type config dns; }) cfg.namespaces;
    }
  );

  mkVpnNetns =
    { configFile, state }:
    pkgs.writeShellApplication {
      name = "vpn-netns";
      runtimeInputs = with pkgs; [
        coreutils
        gawk
        getent
        gnugrep
        iproute2
        jq
        nftables
        openconnect
        tailscale
        util-linux
        wireguard-tools
      ];
      text = builtins.replaceStrings [ "@config@" "@state@" ] [ "${configFile}" state ] (
        builtins.readFile ./vpn-netns.sh
      );
      derivationArgs.passthru.withPaths = mkVpnNetns;
    };
  vpn-netns = mkVpnNetns {
    configFile = json;
    state = "/run/vpn-netns";
  };

  vpn-run = pkgs.symlinkJoin {
    name = "vpn-run";
    paths = [
      vpn-run-bin
      (pkgs.man-pages.fromFiles { "vpn-run.1" = ./vpn-run.1.md; })
    ];
    meta.mainProgram = "vpn-run";
  };

  vpn-run-bin = pkgs.writeShellApplication {
    name = "vpn-run";
    text = ''
      if [ $# -lt 2 ]; then
        echo "usage: vpn-run NAME COMMAND [ARG...]" >&2
        exit 2
      fi
      name=$1
      shift
      # the command gets this environment back after sudo resets it. in a file, not
      # arguments: sudo logs those, and they show in /proc while it runs
      env_file=$(mktemp "''${XDG_RUNTIME_DIR:-/tmp}/vpn-run.XXXXXXXX")
      env -0 >"$env_file"
      exec /run/wrappers/bin/sudo ${lib.getExe vpn-netns} exec "$name" --env-file "$env_file" -- "$@"
    '';
  };
in
{
  options.my.vpn = {
    package = mkOption {
      type = types.package;
      readOnly = true;
      default = vpn-run;
      description = "vpn-run, for other modules (the sandbox runs through it).";
    };
    user = mkOption {
      type = types.str;
      default = config.my.user.username;
      description = "Who can run programs in the namespaces with vpn-run.";
    };
    hide = mkOption {
      type = types.listOf types.str;
      default = [
        "/run/user/%u/bus"
        "/run/user/%u/systemd"
        "/run/dbus"
        "/nix/var/nix/daemon-socket"
        "/run/podman"
        "/run/user/%u/podman"
        "/run/libvirt"
        "/run/user/%u/hypr"
        "/run/tailscale"
        "/run/avahi-daemon"
        "/run/cups"
        "/run/user/%u/gnupg/S.dirmngr"
        "/run/user/%u/emacs"
        "/run/user/%u/zellij"
        "/tmp/tmux-%u"
        "~/.local/share/ssh-control"
      ];
      description = ''
        Paths hidden from programs in a namespace: unix sockets to host
        services that would do their networking outside it. The session bus
        (a running firefox, xdg-open, gvfs), systemd --user, the system bus,
        nix-daemon, rootful podman and libvirt (containers and VMs on the host's
        network), Hyprland's IPC (hyprctl dispatch exec), the host's tailscaled,
        avahi, cups, gpg's dirmngr, the emacs daemon, zellij and tmux (which run
        code for whoever asks) and ssh's ControlMaster sockets. It's a list of
        what's known, for programs that aren't trying to get out. ~ is the
        user's home,
        %u their uid.
      '';
    };
    namespaces = mkOption {
      default = { };
      description = ''
        Network namespaces whose only way out is a vpn, for vpn-run. Each one
        needs its config on the host; without it the namespace isn't set up.
      '';
      type = types.attrsOf (
        types.submodule (
          { name, config, ... }:
          {
            options = {
              type = mkOption {
                type = types.enum [
                  "wireguard"
                  "tailscale"
                  "globalprotect"
                ];
                description = ''
                  wireguard: a wg-quick config. tailscale: its own tailscaled,
                  logged in with vpn-netns tailscale NAME up. globalprotect:
                  openconnect, connected with vpn-netns connect NAME.
                '';
              };
              config = mkOption {
                type = types.str;
                default = "/etc/vpn-netns/${name}.conf";
                description = ''
                  Its config on the host, kept out of the repo: a wg-quick
                  config, or an openconnect --config file (server=...). For
                  tailscale it only has to exist (empty is fine), to turn the
                  namespace on; its login is in /var/lib/vpn-netns/NAME.
                '';
              };
              dns = mkOption {
                type = types.listOf types.str;
                default = lib.optional (config.type == "tailscale") "100.100.100.100";
                defaultText = lib.literalExpression ''[ ], [ "100.100.100.100" ] for tailscale'';
                description = ''
                  DNS servers and search domains in the namespace, instead of
                  the vpn's. tailscale's is its own resolver; add the tailnet's
                  domain to resolve bare names.
                '';
              };
            };
          }
        )
      );
    };
  };

  config = mkIf (cfg.namespaces != { }) {
    assertions = lib.mapAttrsToList (name: _: {
      # wg-<name> has to fit in an interface name
      assertion = builtins.match "[a-z0-9][a-z0-9-]{0,11}" name != null;
      message = "my.vpn.namespaces.${name}: names are up to 12 of a-z, 0-9 and -";
    }) cfg.namespaces;

    environment.systemPackages = [
      vpn-netns
      vpn-run
    ];

    systemd.services = lib.concatMapAttrs (
      name: ns:
      {
        "vpn-netns-${name}" = {
          description = "${name} vpn network namespace";
          documentation = [ "man:vpn-run(1)" ];
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          unitConfig.ConditionPathExists = ns.config;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${lib.getExe vpn-netns} setup ${name}";
            ExecStop = "${lib.getExe vpn-netns} teardown ${name}";
            Restart = "on-failure";
            RestartSec = 10;
          };
        };
      }
      // lib.optionalAttrs (ns.type == "tailscale") {
        "vpn-netns-${name}-uplink" = {
          description = "${name} vpn namespace's uplink for tailscaled";
          bindsTo = [ "vpn-netns-${name}.service" ];
          unitConfig.ConditionPathExists = ns.config;
          after = [ "vpn-netns-${name}.service" ];
          wantedBy = [ "vpn-netns-${name}.service" ];
          serviceConfig = {
            ExecStart = lib.escapeShellArgs [
              "${pkgs.passt}/bin/pasta"
              "--foreground"
              "--quiet"
              "--config-net"
              "--ns-ifname"
              "uplink"
              "--no-map-gw"
              "-t"
              "none"
              "-u"
              "none"
              "-T"
              "none"
              "-U"
              "none"
              "--netns"
              "/run/netns/vpn-${name}"
            ];
            Restart = "on-failure";
          };
        };
        "vpn-netns-${name}-tailscaled" = {
          description = "${name} vpn namespace's tailscaled";
          bindsTo = [ "vpn-netns-${name}.service" ];
          unitConfig.ConditionPathExists = ns.config;
          after = [
            "vpn-netns-${name}.service"
            "vpn-netns-${name}-uplink.service"
          ];
          wantedBy = [ "vpn-netns-${name}.service" ];
          path = with pkgs; [
            iproute2
            iptables
          ];
          serviceConfig = {
            ExecStart = lib.escapeShellArgs [
              "${pkgs.tailscale}/bin/tailscaled"
              "--state=/var/lib/vpn-netns/${name}/tailscaled.state"
              "--socket=/run/vpn-netns/${name}/tailscaled.sock"
              "--tun=ts-${name}"
              "--port=0"
            ];
            NetworkNamespacePath = "/run/netns/vpn-${name}";
            TemporaryFileSystem = "/etc";
            BindReadOnlyPaths = [
              "/etc/ssl"
              "/etc/static"
              "/etc/hosts"
              "/etc/nsswitch.conf"
              "/etc/passwd"
              "/etc/group"
              "/etc/services"
              "/etc/protocols"
              "/etc/os-release"
            ];
            StateDirectory = "vpn-netns/${name}";
            Restart = "on-failure";
            RestartSec = 5;
          };
        };
      }
    ) cfg.namespaces;

    security.sudo.extraRules = [
      {
        users = [ cfg.user ];
        runAs = "root";
        commands = [
          {
            command = "${lib.getExe vpn-netns} exec *";
            options = [ "NOPASSWD" ];
          }
        ];
      }
    ];
  };
}
