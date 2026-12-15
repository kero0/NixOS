{
  config,
  pkgs,
  configdir,
  sharesdir,
  mkTraefikLabels,
  genericServiceUser,
  ...
}:
let
  subdomain = "storyteller";
  dataDir = "${configdir}/storyteller";
  booksDir = "${sharesdir}/Books";
  secretKeyFile = "${dataDir}/secret_key";
in
{
  system.activationScripts.storyteller-secret-key = {
    deps = [ "users" ];
    text = ''
      if [ ! -s ${secretKeyFile} ]; then
        install -d -m 0750 -o ${genericServiceUser.name} -g ${genericServiceUser.group} ${dataDir}
        ${pkgs.openssl}/bin/openssl rand -base64 32 | tr -d '\n' > ${secretKeyFile}
        chown ${genericServiceUser.name}:${genericServiceUser.group} ${secretKeyFile}
        chmod 0600 ${secretKeyFile}
      fi
    '';
  };

  systemd.tmpfiles.rules = [
    "d '${dataDir}' 0750 ${genericServiceUser.name} ${genericServiceUser.group} - -"
  ];

  virtualisation.quadlet.containers.storyteller = {
    serviceConfig = {
      Restart = "always";
      RestartSec = "10s";
    };
    unitConfig.RequiresMountsFor = [
      dataDir
      booksDir
    ];
    containerConfig = {
      image = "registry.gitlab.com/storyteller-platform/storyteller:latest-cuda-12.9.0";
      environments = {
        STORYTELLER_SECRET_KEY_FILE = "/run/secrets/secret_key";
        NVIDIA_VISIBLE_DEVICES = "all";
        PUID = toString genericServiceUser.uid;
        PGID = toString genericServiceUser.gid;
        TZ = config.time.timeZone;
      };
      volumes = [
        "${dataDir}:/data:rw"
        "${booksDir}:/library:rw"
        "${secretKeyFile}:/run/secrets/secret_key:ro"
      ];
      devices = [
        "nvidia.com/gpu=all"
      ];
      labels = mkTraefikLabels {
        inherit subdomain;
        port = 8001;
        public = false;
      };
      logDriver = "journald";
    };
  };
}
