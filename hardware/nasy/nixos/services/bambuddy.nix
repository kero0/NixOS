{
  config,
  configdir,
  mainaddr,
  mkTraefikLabels,
  genericServiceUser,
  containerImages,
  ...
}:
let
  inherit (config.virtualisation.quadlet) containers;
  bambuddyDataDir = "${configdir}/bambuddy/data";
  bambuddyLogsDir = "${configdir}/bambuddy/logs";
  slicerApiDir = "${configdir}/bambuddy/orca-slicer-api";
  orcaslicerDir = "${configdir}/orcaslicer";
in
{
  systemd.tmpfiles.rules = [
    "d '${configdir}/bambuddy' 0750 ${genericServiceUser.name} ${genericServiceUser.group} - -"
    "d '${bambuddyDataDir}' 0750 ${genericServiceUser.name} ${genericServiceUser.group} - -"
    "d '${bambuddyLogsDir}' 0750 ${genericServiceUser.name} ${genericServiceUser.group} - -"
    "d '${slicerApiDir}' 0750 ${genericServiceUser.name} ${genericServiceUser.group} - -"
    "d '${orcaslicerDir}' 0750 ${genericServiceUser.name} ${genericServiceUser.group} - -"
  ];

  virtualisation.quadlet.containers = {
    orca-slicer-api = {
      serviceConfig = {
        Restart = "always";
        RestartSec = "10s";
      };
      unitConfig.RequiresMountsFor = [ slicerApiDir ];
      containerConfig = {
        image = containerImages.orca-slicer-api;
        environments = {
          NODE_ENV = "production";
          PORT = "3000";
          MAX_MODEL_UPLOAD_MB = "512";
        };
        volumes = [
          "${slicerApiDir}:/app/data:rw"
        ];
        labels = {
          "traefik.enable" = "false";
        };
        healthCmd = "curl -f http://localhost:3000/health";
        healthInterval = "30s";
        healthTimeout = "5s";
        healthStartPeriod = "10s";
        healthRetries = 3;
        logDriver = "journald";
      };
    };

    bambuddy = {
      serviceConfig = {
        Restart = "always";
        RestartSec = "10s";
        TimeoutStopSec = 30;
      };
      unitConfig = {
        Requires = [ containers.orca-slicer-api.ref ];
        After = [ containers.orca-slicer-api.ref ];
        RequiresMountsFor = [
          bambuddyDataDir
          bambuddyLogsDir
        ];
      };
      containerConfig = {
        image = containerImages.bambuddy;
        addCapabilities = [ "NET_BIND_SERVICE" ];
        environments = {
          TZ = config.time.timeZone;
          PUID = toString genericServiceUser.uid;
          PGID = toString genericServiceUser.gid;
          PORT = "8000";
          SLICER_API_URL = "http://orca-slicer-api:3000";
          BAMBUDDY_OIDC_NAME = "Pocket ID";
          BAMBUDDY_OIDC_ISSUER_URL = "https://pocket-id.${mainaddr}";
          BAMBUDDY_OIDC_SCOPES = "openid email profile groups";
          BAMBUDDY_OIDC_ENABLED = "true";
          BAMBUDDY_OIDC_AUTO_CREATE_USERS = "true";
          BAMBUDDY_OIDC_AUTOLOGIN = "true";
          BAMBUDDY_OIDC_AUTOLOGIN_REMEMBER = "true";
          BAMBUDDY_OIDC_GROUP_CLAIM = "groups";
          BAMBUDDY_OIDC_GROUP_MAPPING = builtins.toJSON {
            "3dprinteradmin" = "Administrators";
            "3dprinter" = "Operators";
          };
        };
        networks = [ "host" ];
        environmentFiles = [
          config.sops.secrets.bambuddy-env.path
        ];
        volumes = [
          "${bambuddyDataDir}:/app/data:rw"
          "${bambuddyLogsDir}:/app/logs:rw"
        ];
        labels = mkTraefikLabels {
          subdomain = "bambuddy";
          port = 8000;
        };
        logDriver = "journald";
      };
    };

    orcaslicer = {
      serviceConfig = {
        Restart = "always";
        RestartSec = "10s";
      };
      unitConfig.RequiresMountsFor = [ orcaslicerDir ];
      containerConfig = {
        image = containerImages.orcaslicer;
        environments = {
          TZ = config.time.timeZone;
          PUID = toString genericServiceUser.uid;
          PGID = toString genericServiceUser.gid;
          NVIDIA_VISIBLE_DEVICES = "all";
        };
        volumes = [
          "${orcaslicerDir}:/config:rw"
        ];
        shmSize = "1g";
        devices = [
          "/dev/dri:/dev/dri:rwm"
          "nvidia.com/gpu=all"
        ];
        labels = mkTraefikLabels {
          subdomain = "orcaslicer";
          port = 3000;
          oauth-groups = "3dprinter,3dprinteradmin";
        };
        logDriver = "journald";
      };
    };
  };
}
