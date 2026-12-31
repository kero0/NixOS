{ lib, ... }:
let
  backupPubKey = ../../backy/nixos/hass-backup.pub;
in
{
  networking.hostId = "a84f3c21";
  boot = {
    supportedFilesystems = [ "zfs" ];
    initrd.supportedFilesystems = [ "zfs" ];
    zfs = {
      requestEncryptionCredentials = true;
      forceImportRoot = false;
    };
    kernelParams = [ "zfs.zfs_arc_max=${toString (2 * 1024 * 1024 * 1024)}" ];
  };

  services = {
    zfs = {
      autoScrub = {
        enable = true;
        interval = "monthly";
      };
      trim.enable = true;
    };

    sanoid = {
      enable = true;
      templates.hass = {
        hourly = 48;
        daily = 14;
        weekly = 4;
        monthly = 0;
        autosnap = true;
        autoprune = true;
      };
      datasets."zroot/crypt/data" = {
        useTemplate = [ "hass" ];
        recursive = true;
      };
    };
  };

  my.zfsBackup = lib.mkIf (builtins.pathExists backupPubKey) {
    enable = true;
    publicKey = builtins.readFile backupPubKey;
    datasets."zroot/crypt/data" = {
      destination = "data";
      recursive = true;
    };
  };
}
