{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.zfsBackup;
  key = "/var/lib/syncoid/id_ed25519";
in
{
  options.my.zfsBackup = {
    enable = lib.mkEnableOption "ZFS replication to backy";
    publicKey = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Public SSH key for this host's backup receiver account.";
    };
    interval = lib.mkOption {
      type = lib.types.str;
      default = "*-*-* 04:15:00";
    };
    datasets = lib.mkOption {
      default = { };
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            destination = lib.mkOption { type = lib.types.str; };
            recursive = lib.mkEnableOption "recursive replication";
          };
        }
      );
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.publicKey != "";
        message = "my.zfsBackup.publicKey must be set";
      }
    ];
    services.syncoid = {
      enable = true;
      inherit (cfg) interval;
      sshKey = key;
      commonArgs = [
        "--no-sync-snap"
        "--no-rollback"
        "--no-privilege-elevation"
        "--sshport=9639"
        "--sshoption=UserKnownHostsFile=/var/lib/syncoid/known_hosts"
        "--sshoption=StrictHostKeyChecking=accept-new"
      ];
      commands = lib.mapAttrs (_: dataset: {
        target = "${config.networking.hostName}-backup@209.209.10.60:storage/backups/${config.networking.hostName}/${dataset.destination}";
        inherit (dataset) recursive;
        sendOptions = "w";
        recvOptions = "u";
      }) cfg.datasets;
    };
    systemd = {
      tmpfiles.rules = [
        "d /var/lib/syncoid 0700 syncoid syncoid -"
        "z /var/lib/syncoid/id_ed25519 0600 syncoid syncoid -"
      ];
      services = {
        syncoid-key = {
          description = "Create syncoid's SSH key";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            User = "syncoid";
            UMask = "0077";
          };
          script = ''
            [ -s ${key} ] || ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -C ${lib.escapeShellArg "syncoid@${config.networking.hostName}"} -f ${key}
            touch /var/lib/syncoid/known_hosts
          '';
        };
      }
      // lib.mapAttrs' (
        src: _:
        lib.nameValuePair "syncoid-${lib.replaceStrings [ "/" ] [ "-" ] src}" {
          requires = [ "syncoid-key.service" ];
          after = [ "syncoid-key.service" ];
          serviceConfig = {
            IPAddressAllow = [
              "localhost"
              "209.209.10.60"
            ];
            IPAddressDeny = "any";
            ReadWritePaths = [ "/var/lib/syncoid" ];
          };
        }
      ) cfg.datasets;
    };
  };
}
