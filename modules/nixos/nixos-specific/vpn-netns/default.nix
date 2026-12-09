{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;
  cfg = config.my.vpn;

  tools = {
    ip = "${pkgs.iproute2}/bin/ip";
    wg = "${pkgs.wireguard-tools}/bin/wg";
    wgQuick = "${pkgs.wireguard-tools}/bin/wg-quick";
    nft = "${pkgs.nftables}/bin/nft";
    nsenter = "${pkgs.util-linux}/bin/nsenter";
    unshare = "${pkgs.util-linux}/bin/unshare";
    setpriv = "${pkgs.util-linux}/bin/setpriv";
    mount = "${pkgs.util-linux}/bin/mount";
    openconnect = "${pkgs.openconnect}/bin/openconnect";
    tailscale = "${pkgs.tailscale}/bin/tailscale";
    path = lib.makeBinPath (
      with pkgs;
      [
        coreutils
        iproute2
        nftables
        util-linux
        wireguard-tools
      ]
    );
  };

  mkVpnNetns =
    {
      configDir,
      state,
      systemctl,
      tailscaleState ? "/var/lib/vpn-netns",
      hide ? cfg.hide,
    }:
    let
      paths = tools // {
        inherit
          configDir
          state
          systemctl
          tailscaleState
          ;
        hide = "${pkgs.writeText "vpn-netns-hide.json" (builtins.toJSON hide)}";
      };
    in
    lib.extendDerivation true { withPaths = mkVpnNetns; } (
      pkgs.writers.writePython3Bin "vpn-netns" { flakeIgnore = [ "E501" ]; } (
        builtins.replaceStrings (map (name: "@${name}@") (lib.attrNames paths)) (lib.attrValues paths) (
          builtins.readFile ./vpn-netns.py
        )
      )
    );
  vpn-netns = mkVpnNetns {
    configDir = "/etc/vpn-netns";
    state = "/run/vpn-netns";
    systemctl = "${config.systemd.package}/bin/systemctl";
  };
  vpn-netns-exe = "${vpn-netns}/bin/vpn-netns";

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
      exec /run/wrappers/bin/sudo ${vpn-netns-exe} exec "$name" --env-file "$env_file" -- "$@"
    '';
  };
in
{
  options.my.vpn = {
    enable = mkEnableOption "network namespaces whose only way out is a vpn, for vpn-run";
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
  };

  config = mkIf cfg.enable {
    environment.systemPackages = [
      vpn-netns
      vpn-run
    ];

    systemd.generators.vpn-netns = pkgs.writeShellScript "vpn-netns-generator" ''
      exec ${vpn-netns-exe} _generator "$@"
    '';

    systemd.services = {
      "vpn-netns@" = {
        description = "%i vpn network namespace";
        documentation = [ "man:vpn-run(1)" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        unitConfig.ConditionPathExists = "/etc/vpn-netns/%i.json";
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${vpn-netns-exe} setup %i";
          ExecStop = "${vpn-netns-exe} teardown %i";
          Restart = "on-failure";
          RestartSec = 10;
        };
      };
      "vpn-netns-uplink@" = {
        description = "%i vpn namespace's uplink for tailscaled";
        bindsTo = [ "vpn-netns@%i.service" ];
        after = [ "vpn-netns@%i.service" ];
        unitConfig.ConditionPathExists = "/etc/vpn-netns/%i.json";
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
            "/run/netns/vpn-%i"
          ];
          Restart = "on-failure";
        };
      };
      "vpn-netns-tailscaled@" = {
        description = "%i vpn namespace's tailscaled";
        bindsTo = [ "vpn-netns@%i.service" ];
        after = [
          "vpn-netns@%i.service"
          "vpn-netns-uplink@%i.service"
        ];
        unitConfig.ConditionPathExists = "/etc/vpn-netns/%i.json";
        path = with pkgs; [
          iproute2
          iptables
        ];
        serviceConfig = {
          ExecStart = lib.escapeShellArgs [
            "${pkgs.tailscale}/bin/tailscaled"
            "--state=/var/lib/vpn-netns/%i/tailscaled.state"
            "--socket=/run/vpn-netns/%i/tailscaled.sock"
            "--tun=ts-%i"
            "--port=0"
          ];
          NetworkNamespacePath = "/run/netns/vpn-%i";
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
          StateDirectory = "vpn-netns/%i";
          Restart = "on-failure";
          RestartSec = 5;
        };
      };
    };

    security.sudo.extraRules = [
      {
        users = [ cfg.user ];
        runAs = "root";
        commands = [
          {
            command = "${vpn-netns-exe} exec *";
            options = [ "NOPASSWD" ];
          }
        ];
      }
    ];
  };
}
