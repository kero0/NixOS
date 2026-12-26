{ config, lib, ... }:
{
  my.zfsBackup = {
    enable = true;
    publicKey = builtins.head (lib.splitString "\n" (builtins.readFile ../../../syncoid.pub));
    interval = "*-*-* 03:15:00";
    datasets = lib.mapAttrs' (
      name: _:
      lib.nameValuePair name {
        destination = lib.replaceStrings [ "/" ] [ "__" ] name;
        recursive = true;
      }
    ) config.services.sanoid.datasets;
  };
}
