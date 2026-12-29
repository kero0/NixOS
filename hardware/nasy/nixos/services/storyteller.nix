{
  config,
  pkgs,
  configdir,
  sharesdir,
  mainaddr,
  mkTraefikLabels,
  genericServiceUser,
  containerImages,
  ...
}:
let
  subdomain = "storyteller";
  dataDir = "${configdir}/storyteller";
  booksDir = "${sharesdir}/Books";
  secretKeyFile = "${dataDir}/secret_key";
  storytellerConfig = pkgs.writeText "storyteller.json" (
    builtins.toJSON {
      webUrl = "https://${subdomain}.${mainaddr}";
      authProviders = [
        {
          kind = "custom";
          name = "Pocket ID";
          type = "oidc";
          issuer = "https://pocket-id.${mainaddr}";
          clientId_file = "/run/secrets/oidc_client_id";
          clientSecret_file = "/run/secrets/oidc_client_secret";
        }
      ];
    }
  );
in
{
  sops.secrets = {
    storyteller-oidc-client-id.owner = genericServiceUser.name;
    storyteller-oidc-client-secret.owner = genericServiceUser.name;
  };

  system.activationScripts.storyteller-secret-key = {
    deps = [ "users" ];
    text = ''
      if ${pkgs.util-linux}/bin/mountpoint -q ${configdir} && [ ! -s ${secretKeyFile} ]; then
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
      image = containerImages.storyteller;
      environments = {
        AUTH_URL = "https://${subdomain}.${mainaddr}/api/v2/auth";
        STORYTELLER_CONFIG = "/config/storyteller.json";
        STORYTELLER_SECRET_KEY_FILE = "/run/secrets/secret_key";
        NVIDIA_VISIBLE_DEVICES = "all";
        PUID = toString genericServiceUser.uid;
        PGID = toString genericServiceUser.gid;
        TZ = config.time.timeZone;
      };
      volumes = [
        "${dataDir}:/data:rw"
        "${booksDir}:/library:rw"
        "${storytellerConfig}:/config/storyteller.json:ro"
        "${secretKeyFile}:/run/secrets/secret_key:ro"
        "${config.sops.secrets.storyteller-oidc-client-id.path}:/run/secrets/oidc_client_id:ro"
        "${config.sops.secrets.storyteller-oidc-client-secret.path}:/run/secrets/oidc_client_secret:ro"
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
