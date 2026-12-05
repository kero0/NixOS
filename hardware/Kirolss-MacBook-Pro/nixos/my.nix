{ myuser, config, ... }:
{
  system.primaryUser = config.my.user.username;
  my = {
    fonts.enable = true;

    services = {
      ssh.enable = true;
    };

    user = {
      enable = true;
      username = myuser;
      realName = "Kirols Bakheat";
    };
  };
}
