{
  config,
  lib,
  pkgs,
  ...
}:
let
  backy = "209.209.10.60";
  target = name: "oracle-backup@${backy}:storage/backups/oracle/${name}";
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
    # own copies (homelab's backy), oracle can't delete them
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

    # raw: backy gets ciphertext and never the key. its user there may only
    # create and receive under storage/backups/oracle, never destroy, so no
    # rollback and no pruning from here
    syncoid = {
      enable = true;
      interval = "*-*-* 04:15:00";
      sshKey = "/var/lib/syncoid/id_ed25519";
      commonArgs = [
        "--no-sync-snap"
        "--no-rollback"
        "--no-privilege-elevation"
        "--sshport=9639"
        "--sshoption=UserKnownHostsFile=/var/lib/syncoid/known_hosts"
        # the first run learns backy's key, after that it has to match
        "--sshoption=StrictHostKeyChecking=accept-new"
      ];
      commands = lib.mapAttrs (_: name: {
        target = target name;
        sendOptions = "w";
        recvOptions = "u";
      }) sent;
    };
  };

  systemd = {
    tmpfiles.rules = [ "d /var/lib/syncoid 0700 syncoid syncoid -" ];
    services = {
      # its key, made on oracle; the public half goes in homelab's backy
      syncoid-key = {
        description = "Create syncoid's ssh key";
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = "syncoid";
          UMask = "0077";
        };
        script = ''
          [ -s /var/lib/syncoid/id_ed25519 ] || ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -C oracle-syncoid -f /var/lib/syncoid/id_ed25519
          touch /var/lib/syncoid/known_hosts
        '';
      };
    }
    // lib.mapAttrs' (
      src: _:
      lib.nameValuePair "syncoid-${lib.replaceStrings [ "/" ] [ "-" ] src}" {
        requires = [ "syncoid-key.service" ];
        after = [ "syncoid-key.service" ];
        # backy and nothing else
        serviceConfig = {
          IPAddressAllow = [
            "localhost"
            backy
          ];
          IPAddressDeny = "any";
          ReadWritePaths = [ "/var/lib/syncoid" ];
        };
      }
    ) sent;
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
