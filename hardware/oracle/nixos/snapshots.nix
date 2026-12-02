{ pkgs, ... }:
{
  # the btrfs top level, for btrbk
  fileSystems."/run/btrfs-root" = {
    device = "/dev/mapper/crypted";
    fsType = "btrfs";
    options = [
      "subvolid=5"
      "noatime"
    ];
  };

  # local undo for state and home; models are their own subvolume so they're not in it
  services.btrbk.instances.local = {
    onCalendar = "hourly";
    settings = {
      timestamp_format = "long";
      snapshot_preserve_min = "6h";
      snapshot_preserve = "48h 14d 4w";
      volume."/run/btrfs-root" = {
        snapshot_dir = "snapshots";
        subvolume = {
          root = { };
          home = { };
        };
      };
    };
  };
  # on the volume itself, not /run's tmpfs under the mount
  systemd.services.btrbk-local = {
    unitConfig.RequiresMountsFor = "/run/btrfs-root";
    # btrbk runs as its own user, + makes just this step root
    serviceConfig.ExecStartPre = [
      "+${pkgs.coreutils}/bin/mkdir -p -m 0700 /run/btrfs-root/snapshots"
    ];
  };
}
