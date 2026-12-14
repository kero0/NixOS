{ config, ... }:
{
  system.primaryUser = config.my.user.username;
  my.desktop.enable = true;
}
