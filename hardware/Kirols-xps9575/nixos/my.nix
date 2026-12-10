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

    vpn.enable = true;

    sandbox = {
      enable = true;
      browsers = [
        {
          sandbox = "main";
          browser = "chromium";
        }
        {
          sandbox = "research";
          browser = "chromium";
        }
        {
          sandbox = "school";
          browser = "chromium";
        }
        {
          sandbox = "main";
          browser = "vivaldi";
        }
        {
          sandbox = "games";
          browser = "vivaldi";
        }
      ];
    };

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
