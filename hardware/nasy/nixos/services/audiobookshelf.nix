{
  config,
  configdir,
  sharesdir,
  mainaddr,
  genericServiceUser,
  ...
}:
let
  httpPort = 3517;
  subdomain = "audiobookshelf";
  dataPath = "${configdir}/audiobookshelf";
  booksDir = "${sharesdir}/Books";
in
{
  services.audiobookshelf = {
    enable = true;
    user = genericServiceUser.name;
    inherit (genericServiceUser) group;
    dataDir = "audiobookshelf";
    port = httpPort;
    host = "127.0.0.1";
  };
  systemd = {
    tmpfiles.rules = [
      "d ${dataPath} 0750 ${genericServiceUser.name} ${genericServiceUser.group} -"
    ];
    services.audiobookshelf = {
      unitConfig.RequiresMountsFor = [
        dataPath
        booksDir
      ];
      serviceConfig.BindPaths = [
        "${dataPath}:/var/lib/${config.services.audiobookshelf.dataDir}"
      ];
    };
  };
  services.traefik.dynamicConfigOptions.http = {
    routers.${subdomain} = {
      rule = "Host(`${subdomain}.${mainaddr}`)";
      service = "${subdomain}";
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
}
