{
  disko.devices = {
    disk.main = {
      type = "disk";
      device = "/dev/nvme0n1";
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            size = "1G";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [ "umask=0077" ];
            };
          };
          # its own partition, a new key every boot: swap on a zvol can
          # deadlock when memory's short, and that's when it's needed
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
        # everything under it is encrypted with the passphrase asked for at
        # boot (ssh oracle-unlock). syncoid sends it raw, backy never has the key
        crypt = {
          type = "zfs_fs";
          options = {
            mountpoint = "none";
            encryption = "aes-256-gcm";
            keyformat = "passphrase";
            # only read at install time (nixos-anywhere --disk-encryption-keys)
            keylocation = "file:///tmp/secret.key";
          };
          postCreateHook = "zfs set keylocation=prompt zroot/crypt";
        };
        # snapshotted and sent to backy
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
        # neither: it comes back from the cache, the models download again,
        # the repo mirrors clone again
        "crypt/nix" = {
          type = "zfs_fs";
          mountpoint = "/nix";
          options.mountpoint = "legacy";
        };
        # gguf files don't compress, and llama.cpp mmaps them: metadata only
        # in the arc so they aren't cached twice
        "crypt/models" = {
          type = "zfs_fs";
          mountpoint = "/var/lib/llama/models";
          options = {
            mountpoint = "legacy";
            compression = "off";
            recordsize = "1M";
            primarycache = "metadata";
          };
        };
        "crypt/srv" = {
          type = "zfs_fs";
          mountpoint = "/srv";
          options.mountpoint = "legacy";
        };
      };
    };
  };
}
