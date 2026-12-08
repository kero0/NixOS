{ myuser, ... }:
{
  my = {
    desktop.enable = true;
    fonts.enable = true;
    gaming.enable = true;
    laptop.enable = true;
    samba.enable = true;
    scripts.enable = true;
    virtualization.enable = true;

    vpn.namespaces = {
      home.type = "wireguard";
      nord.type = "wireguard";
      school.type = "globalprotect";
      tailnet.type = "tailscale";
    };

    sandboxes.games.input = true;

    services = {
      basic.enable = true;
      ssh.enable = true;
    };

    user = {
      enable = true;
      username = myuser;
      realName = "Kirols Bakheat";
    };
  };
}
