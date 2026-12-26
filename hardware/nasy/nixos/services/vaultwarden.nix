{
  config,
  mainaddr,
  configdir,
  mkTraefikLabels,
  containerImages,
  ...
}:
let
  inherit (config.virtualisation.quadlet) containers;
in
{
  virtualisation.quadlet.containers = {
    vaultwarden = {
      autoStart = true;
      serviceConfig = {
        Restart = "always";
        RestartSec = "10s";
      };
      containerConfig = {
        image = containerImages.vaultwarden;
        environments = {
          DOMAIN = "https://vaultwarden.${mainaddr}";
        };
        volumes = [
          "${configdir}/vaultwarden:/data:rw"
        ];
        labels = mkTraefikLabels { subdomain = "vaultwarden"; };
        logDriver = "journald";
      };
    };
    vaultwarden_backup = {
      autoStart = true;
      serviceConfig = {
        Restart = "always";
        RestartSec = "10s";
      };
      unitConfig = {
        Requires = [
          containers.vaultwarden.ref
        ];
        After = [
          containers.vaultwarden.ref
        ];
      };
      containerConfig = {
        image = containerImages.vaultwarden-backup;
        environments = {
          BACKUP_FILE_SUFFIX = "%s-%Y%m%d-%H%M%S";
          BACKUP_KEEP_DAYS = "100";
          CRON = "5 0 * * *";
          RCLONE_REMOTE_DIR = "/";
          RCLONE_REMOTE_NAME = "BitwardenBackup";
          TIMEZONE = config.time.timeZone;
          ZIP_ENABLE = "FALSE";
        };
        volumes = [
          "${configdir}/vaultwarden:/bitwarden/data:ro"
          "${configdir}/vaultwarden-rclone:/config:rw"
        ];
        labels = {
          "traefik.enable" = "false";
        };
        logDriver = "journald";
      };
    };
  };
}
