{
  config,
  pkgs,
  configdir,
  sharesdir,
  mainaddr,
  genericServiceUser,
  ...
}:
let
  httpPort = 5000;
  subdomain = "books";
  dataDir = "${configdir}/kavita";
  booksDir = "${sharesdir}/Books";
  tokenKeyFile = "${dataDir}/token_key";
in
{
  services = {
    kavita = {
      enable = true;
      inherit dataDir;
      settings = {
        Port = httpPort;
        IpAddresses = "127.0.0.1";
        TokenKey = "@token_key@";
        OpenIdConnectSettings = {
          Authority = "https://pocket-id.${mainaddr}";
          ClientId = "@oidc_client_id@";
          Secret = "@oidc_client_secret@";
        };
      };
      credentials = {
        token_key = tokenKeyFile;
        oidc_client_id = config.sops.secrets.kavita-oidc-client-id.path;
        oidc_client_secret = config.sops.secrets.kavita-oidc-client-secret.path;
      };
    };

    samba.settings.Books = {
      path = booksDir;
      "read only" = "no";
      browseable = "yes";
      "guest ok" = "no";
      "valid users" = "@users @samba";
      "create mask" = "0664";
      "directory mask" = "0775";
      "fruit:veto_appledouble" = "yes";
      "force user" = genericServiceUser.name;
      "force group" = genericServiceUser.group;
    };

    traefik.dynamicConfigOptions.http = {
      routers.${subdomain} = {
        rule = "Host(`${subdomain}.${mainaddr}`)";
        service = subdomain;
        entryPoints = [
          "http"
          "https"
        ];
        tls = { };
      };
      services.${subdomain}.loadBalancer.servers = [
        {
          url = "http://127.0.0.1:${toString httpPort}/";
        }
      ];
    };
  };

  users.users.${config.services.kavita.user}.extraGroups = [ genericServiceUser.group ];

  system.activationScripts.kavita-token-key = {
    deps = [ "users" ];
    text = ''
      if ${pkgs.util-linux}/bin/mountpoint -q ${configdir} && [ ! -s ${tokenKeyFile} ]; then
        install -d -m 0750 -o ${config.services.kavita.user} -g ${config.services.kavita.user} ${dataDir}
        ${pkgs.openssl}/bin/openssl rand -base64 64 | tr -d '\n' > ${tokenKeyFile}
        chmod 0600 ${tokenKeyFile}
      fi
    '';
  };

  systemd = {
    tmpfiles.rules = [
      "d '${booksDir}' 0775 ${genericServiceUser.name} ${genericServiceUser.group} - -"
    ];
    services.kavita.unitConfig.RequiresMountsFor = [
      dataDir
      booksDir
    ];
  };
}
