{ config, ... }:
{
  system.primaryUser = config.my.user.username;
  my = {
    autoUpgrade.enable = true;
    desktop.enable = true;
  };
}
