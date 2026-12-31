{
  disko.devices = {
    disk.main = {
      type = "disk";
      device = "/dev/nvme0n1";
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            priority = 1;
            name = "ESP";
            start = "1M";
            end = "512M";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [ "umask=0077" ];
            };
          };
          swap = {
            size = "16G";
            content = {
              type = "swap";
              randomEncryption = true;
            };
          };
          zfs = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "zroot";
            };
          };
        };
      };
    };

    zpool.zroot = {
      type = "zpool";
      options = {
        ashift = "12";
        autotrim = "on";
      };
      rootFsOptions = {
        mountpoint = "none";
        compression = "zstd";
        acltype = "posixacl";
        xattr = "sa";
        atime = "off";
        "com.sun:auto-snapshot" = "false";
      };
      datasets = {
        # Everything under it is encrypted; unlocked via Tang in initrd or `ssh hass-unlock`.
        # syncoid sends raw encrypted snapshots to backy so backy never has the key.
        crypt = {
          type = "zfs_fs";
          options = {
            mountpoint = "none";
            encryption = "aes-256-gcm";
            keyformat = "passphrase";
            # Only read at install time (nixos-anywhere --disk-encryption-keys)
            keylocation = "file:///tmp/secret.key";
          };
          postCreateHook = "zfs set keylocation=prompt zroot/crypt";
        };
        "crypt/root" = {
          type = "zfs_fs";
          mountpoint = "/";
          options.mountpoint = "legacy";
        };
        "crypt/home" = {
          type = "zfs_fs";
          mountpoint = "/home";
          options.mountpoint = "legacy";
        };
        "crypt/nix" = {
          type = "zfs_fs";
          mountpoint = "/nix";
          options.mountpoint = "legacy";
        };
        # Dedicated dataset tree for stateful smart-home services; only this
        # subtree is snapshotted by sanoid and replicated to backy.
        "crypt/data" = {
          type = "zfs_fs";
          options.mountpoint = "none";
        };
        "crypt/data/homeassistant" = {
          type = "zfs_fs";
          mountpoint = "/var/lib/hass";
          options.mountpoint = "legacy";
        };
        "crypt/data/esphome" = {
          type = "zfs_fs";
          mountpoint = "/var/lib/esphome";
          options.mountpoint = "legacy";
        };
        "crypt/data/matterjs-server" = {
          type = "zfs_fs";
          mountpoint = "/var/lib/private/matterjs-server";
          options.mountpoint = "legacy";
        };
      };
    };
  };
}
