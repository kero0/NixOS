{ config, pkgs, ... }:
let
  unlock = import ../../../utils/initrd-unlock.nix { inherit config pkgs; };
  ether = {
    matchConfig.Type = "ether";
    networkConfig = {
      DHCP = "yes";
      DNS = [ "10.5.10.1" ];
    };
    dhcpV4Config = {
      ClientIdentifier = "mac";
      Hostname = config.networking.hostName;
      UseDNS = false;
    };
    ipv6AcceptRAConfig.UseDNS = false;
  };
in
{
  my.tangZfsUnlock.enable = true;

  systemd.tmpfiles.rules = [
    "d /etc/secrets/initrd 0700 root root -"
    "z /etc/secrets/initrd/ssh_host_ed25519_key 0600 root root -"
  ];

  boot.initrd = {
    availableKernelModules = [ "igc" ];

    systemd = {
      network = {
        enable = true;
        networks."10-ether" = ether;
      };
      storePaths = [
        unlock
        unlock.reply
      ];
    };

    network = {
      enable = true;
      ssh = {
        enable = true;
        port = 2222;
        hostKeys = [ "/etc/secrets/initrd/ssh_host_ed25519_key" ];
        authorizedKeys = config.users.users.${config.my.user.username}.openssh.authorizedKeys.keys;
        extraConfig = ''
          MaxAuthTries 3
          LoginGraceTime 20
          AllowTcpForwarding no
          AllowStreamLocalForwarding no
          AllowAgentForwarding no
          PermitTunnel no
          X11Forwarding no
          ForceCommand ${unlock}
        '';
      };
    };
  };
}
