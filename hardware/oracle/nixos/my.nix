{ myuser, ... }:
{
  my = {
    # off until I've checked it
    autoUpgrade.enable = false;
    desktop.enable = false;
    fonts.enable = false;
    gaming.enable = false;
    samba.enable = false;
    scripts.enable = false;
    server.enable = true;

    services = {
      basic.enable = false;
      ssh.enable = true;
      tailscale.enable = true;
    };

    user = {
      enable = true;
      username = myuser;
      realName = "Kirols Bakheat";
    };
  };
}
