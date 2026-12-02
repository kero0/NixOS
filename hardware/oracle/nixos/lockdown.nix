{ lib, ... }:
let
  net = import ../networks.nix;
  trusted = net.trusted ++ [ "fe80::/10" ];
in
{
  # the nix daemon builds fixed-output derivations as nixbld, outside every
  # unit's network policy, so only wheel may ask it to
  nix.settings.allowed-users = [ "@wheel" ];

  boot = {
    # at the box: no editing the kernel line to get a root shell
    loader.systemd-boot.editor = false;

    # the unlock ssh: lan and vpn only, the unlock prompt and nothing else
    initrd.network.ssh.extraConfig = ''
      AllowUsers ${lib.concatMapStringsSep " " (n: "root@${n}") net.trusted}
      MaxAuthTries 3
      LoginGraceTime 20
      AllowTcpForwarding no
      AllowStreamLocalForwarding no
      AllowAgentForwarding no
      PermitTunnel no
      X11Forwarding no
      ForceCommand systemd-tty-ask-password-agent
    '';

    kernel.sysctl = {
      # "all" alone doesn't do it on a host that isn't forwarding
      "net.ipv4.conf.default.accept_redirects" = 0;
      "net.ipv4.conf.default.send_redirects" = 0;
      "net.ipv4.conf.all.secure_redirects" = 0;
      "net.ipv4.conf.default.secure_redirects" = 0;
    };
  };

  # ssh on the wired nic and tailscale, trusted peers only (the lan's ipv6 is
  # global)
  services.openssh.openFirewall = false;
  networking.firewall.interfaces = {
    enp0s31f6.allowedTCPPorts = [ 9639 ];
    tailscale0.allowedTCPPorts = [ 9639 ];
  };

  systemd = {
    services.sshd.serviceConfig = {
      IPAddressAllow = [ "localhost" ] ++ trusted;
      IPAddressDeny = "any";
    };
    # secrets made by hand or by nixos-anywhere keep whatever mode they came with
    tmpfiles.rules = [
      "d /etc/secrets 0700 root root -"
      "z /etc/secrets/llama-api-key 0600 root root -"
      "d /etc/secrets/initrd 0700 root root -"
      "z /etc/secrets/initrd/ssh_host_ed25519_key 0600 root root -"
      "d /etc/credstore 0700 root root -"
      "Z /etc/credstore - root root -"
    ];
  };

  # no cloudflare/google when dhcp hands out no dns
  services.resolved.settings.Resolve.FallbackDNS = lib.mkForce "";
}
