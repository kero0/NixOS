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

  bootstrapAddress =
    address:
    let
      octet = "(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])";
      ipv4 = builtins.match "${octet}\\.${octet}\\.${octet}\\.${octet}" address != null;
      halves = lib.splitString "::" address;
      groups = lib.filter (group: group != "") (lib.splitString ":" address);
      nonzero = lib.filter (group: builtins.match "0*" group == null) groups;
      hexGroups = builtins.all (
        half:
        half == ""
        || builtins.all (group: builtins.match "[0-9a-fA-F]{1,4}" group != null) (lib.splitString ":" half)
      ) halves;
      ipv6 =
        hexGroups
        && (
          (builtins.length halves == 1 && builtins.length groups == 8)
          || (builtins.length halves == 2 && builtins.length groups < 8)
        );
      loopback6 = builtins.length nonzero == 1 && builtins.match "0*1" (builtins.head nonzero) != null;
      mapped6 = builtins.length nonzero >= 2 && lib.toLower (builtins.head nonzero) == "ffff";
      magicDns6 = builtins.match "fd7a:115c:a1e0:(0*:)*0*53" (lib.toLower address) != null;
    in
    (
      ipv4
      && !(lib.hasPrefix "127." address)
      && !(builtins.elem address [
        "0.0.0.0"
        "100.100.100.100"
      ])
    )
    || (ipv6 && nonzero != [ ] && !loopback6 && !mapped6 && !magicDns6);

  bootstrapResolv = pkgs.writeText "vpn-netns-bootstrap-resolv.conf" (
    lib.concatMapStrings (address: "nameserver ${address}\n") cfg.tailscaleBootstrapDns
  );

  tailscaledStart = pkgs.writeShellScript "vpn-netns-tailscaled-start" ''
    set -eu
    ${pkgs.coreutils}/bin/install -m 0644 ${bootstrapResolv} /etc/resolv.conf
    exec "$@"
  '';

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
    tailscaleBootstrapDns = mkOption {
      type = types.addCheck (types.listOf (types.addCheck types.str bootstrapAddress)) (
        addresses: addresses != [ ]
      );
      default = [
        "1.1.1.1"
        "9.9.9.9"
      ];
      description = ''
        DNS servers for tailscaled before it connects, reachable through the
        namespace's uplink. Defaults send these queries to Cloudflare and Quad9.
        A nonempty list of IPv4 or hexadecimal IPv6 addresses, without loopback,
        unspecified, IPv4-mapped or Tailscale's MagicDNS addresses. This only
        sets the daemon's private resolver, not host DNS or vpn-run's MagicDNS.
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
      "vpn-netns-lan@" = {
        description = "%i vpn namespace's LAN allowlist";
        bindsTo = [ "vpn-netns@%i.service" ];
        after = [ "vpn-netns@%i.service" ];
        unitConfig.ConditionPathExists = "/etc/vpn-netns/%i.json";
        serviceConfig = {
          ExecStart = lib.escapeShellArgs [
            "${pkgs.passt}/bin/pasta"
            "--foreground"
            "--quiet"
            "--runas"
            "0:0"
            "--ns-ifname"
            "lan"
            "--address"
            "192.0.2.2"
            "--netmask"
            "30"
            "--gateway"
            "192.0.2.1"
            "--ipv4-only"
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
          ExecStartPost = "${vpn-netns-exe} _lan_setup %i";
          ExecStopPost = "${vpn-netns-exe} _lan_teardown %i";
          TimeoutStartSec = 15;
          Restart = "on-failure";
          RestartSec = 5;
        };
      };
      "vpn-netns-uplink@" = {
        description = "%i vpn namespace's uplink for tailscaled";
        bindsTo = [ "vpn-netns@%i.service" ];
        after = [ "vpn-netns@%i.service" ];
        wants = [ "vpn-netns-tailscaled@%i.service" ];
        unitConfig.ConditionPathExists = "/etc/vpn-netns/%i.json";
        serviceConfig = {
          ExecStart = lib.escapeShellArgs [
            "${pkgs.passt}/bin/pasta"
            "--foreground"
            "--quiet"
            "--runas"
            "0:0"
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
          ExecStartPost = "${pkgs.writeShellScript "vpn-netns-uplink-ready" ''
            name=$1
            ready() {
              local address route
              address=$(${tools.ip} -n "vpn-$name" "$1" -o address show dev uplink scope global 2>/dev/null) &&
                [ -n "$address" ] &&
                route=$(${tools.ip} -n "vpn-$name" "$1" route show default dev uplink 2>/dev/null) &&
                [ -n "$route" ]
            }
            for attempt in {1..50}; do
              if ready -4 || ready -6; then
                exit 0
              fi
              ${pkgs.coreutils}/bin/sleep 0.2
            done
            echo "vpn-netns-uplink@$name.service: timed out waiting for uplink address and default route" >&2
            exit 1
          ''} %i";
          TimeoutStartSec = 15;
          Restart = "on-failure";
          RestartSec = 5;
        };
      };
      "vpn-netns-tailscaled@" = {
        description = "%i vpn namespace's tailscaled";
        bindsTo = [
          "vpn-netns@%i.service"
          "vpn-netns-uplink@%i.service"
        ];
        requires = [ "vpn-netns-uplink@%i.service" ];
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
            "${tailscaledStart}"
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
