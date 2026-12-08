{
  config,
  lib,
  pkgs,
  ...
}:
let
  s = import ../settings.nix;
  nordTable = 1000;
  tailnet = "100.64.0.0/10";
in
{
  boot.kernel.sysctl."net.ipv4.ip_forward" = 1;

  my.services.tailscale.advertiseRoutes = [
    "${s.tailnet.loopback}/32"
    "${s.tailnet.dns}/32"
  ];

  systemd = {
    network = {
      # tailscaled's own rules, networkd would delete them
      config.networkConfig.ManageForeignRoutingPolicyRules = false;
      netdevs = {
        "30-tailnet0".netdevConfig = {
          Kind = "dummy";
          Name = "tailnet0";
        };

        "30-nord" = {
          netdevConfig = {
            Kind = "wireguard";
            Name = "nord";
            MTUBytes = "1420";
          };
          wireguardConfig.PrivateKeyFile = config.sops.secrets.nord.path;
          wireguardPeers = [
            {
              PublicKey = s.nord.publicKey;
              Endpoint = s.nord.endpoint;
              AllowedIPs = [ "0.0.0.0/0" ];
              PersistentKeepalive = 25;
            }
          ];
        };
      };
      networks = {
        "05-tailnet0" = {
          matchConfig.Name = "tailnet0";
          linkConfig.RequiredForOnline = "no";
          address = [ "${s.tailnet.dns}/32" ];
          routes = [
            {
              Destination = "0.0.0.0/0";
              Type = "unreachable";
              Table = nordTable;
              Metric = 4096;
            }
          ];
          routingPolicyRules = [
            # exit node traffic goes out nord. tailnet peers stay on
            # tailscale's table, for vpny's own replies and strict rpfilter
            {
              To = tailnet;
              Table = 52;
              Priority = 90;
            }
            {
              From = tailnet;
              Table = nordTable;
              Priority = 200;
            }
          ];
        };
        "30-nord" = {
          matchConfig.Name = "nord";
          address = [ s.nord.address ];
          routes = [
            {
              Destination = "0.0.0.0/0";
              Table = nordTable;
            }
          ];
          # strict rpfilter drops nord's replies without this
          routingPolicyRules = [
            {
              From = s.nord.address;
              Table = nordTable;
              Priority = 200;
            }
          ];
        };
      };
    };

    # networkd doesn't seem to re-resolve endpoint hostnames (ddns)
    services.wireguard-endpoint-refresh = {
      description = "Re-resolve WireGuard peer endpoint hostnames";
      after = [
        "systemd-networkd.service"
        "network-online.target"
      ];
      wants = [ "network-online.target" ];
      wantedBy = [ "systemd-networkd.service" ];
      path = [ pkgs.wireguard-tools ];
      serviceConfig.Type = "oneshot";
      script = "wg set nord peer ${lib.escapeShellArg s.nord.publicKey} endpoint ${lib.escapeShellArg s.nord.endpoint}";
    };
    timers.wireguard-endpoint-refresh = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = "5min";
      };
    };
  };

  networking = {
    nftables.enable = true;
    firewall = {
      enable = true;
      checkReversePath = lib.mkForce "strict";
    };

    nftables.tables.vpn = {
      family = "inet";
      content = ''
        chain forward {
          type filter hook forward priority filter; policy drop;
          ct state established,related accept
          # the exit node: nord only. nord has no ipv6, so that fails fast
          iifname "tailscale0" oifname "nord" accept
          iifname "tailscale0" meta nfproto ipv6 reject
          iifname "tailscale0" oifname "tailscale0" ct original ip daddr ${s.tailnet.loopback} accept
        }
        chain mangle-forward {
          type filter hook forward priority mangle;
          tcp flags syn tcp option maxseg size set rt mtu
        }
        chain postrouting {
          type nat hook postrouting priority srcnat;
          ip saddr ${tailnet} oifname "nord" masquerade
        }
        # sidestore: what localdevvpn/em_proxy do on the phone. a connection to
        # ${s.tailnet.loopback} goes back to the phone that made it, from ${s.tailnet.loopback},
        # so the phone reaches its own lockdownd while the vpn is up
        chain loopback {
          type nat hook prerouting priority dstnat;
          iifname "tailscale0" ip daddr ${s.tailnet.loopback} dnat ip to ip saddr
        }
        # before tailscaled's own masquerade, which would take them otherwise
        chain loopback-snat {
          type nat hook postrouting priority srcnat - 10;
          oifname "tailscale0" ct original ip daddr ${s.tailnet.loopback} snat ip to ${s.tailnet.loopback}
        }
      '';
    };
  };
}
