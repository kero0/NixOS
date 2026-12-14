{ lib, ... }:
{
  catppuccin.enable = lib.mkForce false;

  my.home = {
    server.enable = true;
    atuin.enable = false;
    gpg.enable = true;
    ssh.enable = true;
    shell = {
      bash.enable = false;
      tools.enable = true;
    };
  };
}
