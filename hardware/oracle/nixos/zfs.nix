{
  config,
  lib,
  ...
}:
let
  sent = {
    "zroot/crypt/root" = "root";
    "zroot/crypt/home" = "home";
  };
in
{
  networking.hostId = "c9eaf592";
  boot = {
    supportedFilesystems = [ "zfs" ];
    initrd.supportedFilesystems = [ "zfs" ];
    # asked for at the console or over ssh oracle-unlock (lockdown.nix)
    zfs = {
      requestEncryptionCredentials = true;
      forceImportRoot = false;
    };
    # the models are in ram already (mmap), the arc is for everything else
    kernelParams = [ "zfs.zfs_arc_max=${toString (6 * 1024 * 1024 * 1024)}" ];
  };

  services = {
    zfs = {
      autoScrub = {
        enable = true;
        interval = "monthly";
      };
      trim.enable = true;
    };

    # local undo for root and home. backy prunes its
    # own copies (hardware/backy), oracle can't delete them
    sanoid = {
      enable = true;
      templates.oracle = {
        hourly = 48;
        daily = 14;
        weekly = 4;
        monthly = 0;
        autosnap = true;
        autoprune = true;
      };
      datasets = lib.mapAttrs (_: _: { useTemplate = [ "oracle" ]; }) sent;
    };

  };

  my.zfsBackup = {
    enable = true;
    publicKey = builtins.readFile ../../backy/nixos/oracle-backup.pub;
    datasets = lib.mapAttrs (_: destination: { inherit destination; }) sent;
  };

  services.oracle.doctor.extraChecks = ''
    export PATH=${config.boot.zfs.package}/bin:$PATH
    for d in ${lib.concatStringsSep " " (lib.attrNames sent)}; do
      last=$(zfs list -H -p -t snapshot -o creation -s creation "$d" 2>/dev/null | tail -1)
      [ -n "$last" ] && [ $(( $(date +%s) - last )) -lt 7200 ] && ok "$d snapshotted" || warn "$d has no snapshot from the last 2h (sanoid)"
    done
    for u in ${
      lib.concatMapStringsSep " " (s: "syncoid-${lib.replaceStrings [ "/" ] [ "-" ] s}") (
        lib.attrNames sent
      )
    }; do
      r=$(systemctl show -p Result --value "$u")
      [ "$r" = success ] && ok "$u" || warn "$u: $r (journalctl -u $u)"
    done
  '';
}
