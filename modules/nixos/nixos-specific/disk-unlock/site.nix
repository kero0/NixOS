{ lib, public-keys, ... }:
{
  my.diskUnlock = {
    tang.url = lib.mkDefault "http://tang.localdomain:7654";
    ssh.authorizedKeys = lib.mkDefault public-keys;
  };
}
