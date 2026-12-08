{ config, pkgs, ... }:
{
  users.users.oracle-backup = {
    isSystemUser = true;
    group = "oracle-backup";
    shell = pkgs.bash;
    openssh.authorizedKeys.keyFiles = [ ./oracle-backup.pub ];
  };
  users.groups.oracle-backup = { };

  systemd.services.oracle-backup-dataset = {
    description = "storage/backups/oracle and what oracle may do there";
    wantedBy = [ "multi-user.target" ];
    after = [ "zfs.target" ];
    path = [ config.boot.zfs.package ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      zfs list storage/backups/oracle >/dev/null 2>&1 ||
        zfs create -o canmount=off -o mountpoint=none storage/backups/oracle
      zfs allow -u oracle-backup create,receive,mount,hold,release,userprop storage/backups/oracle
    '';
  };

  services.sanoid = {
    enable = true;
    templates.oracle = {
      autosnap = false;
      autoprune = true;
      hourly = 48;
      daily = 30;
      weekly = 8;
      monthly = 12;
    };
    datasets."storage/backups/oracle" = {
      useTemplate = [ "oracle" ];
      recursive = true;
    };
  };
}
