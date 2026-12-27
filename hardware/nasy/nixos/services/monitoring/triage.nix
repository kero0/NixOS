{
  config,
  mainaddr,
  pkgs,
  ...
}:
let
  port = 6114;
  lokiPort = config.services.loki.configuration.server.http_listen_port;
in
{
  systemd.services.grafana-oracle-triage = {
    description = "Grafana to Oracle failed-unit triage bridge";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "loki.service"
    ];
    wants = [ "network-online.target" ];
    environment = {
      TRIAGE_BIND = "127.0.0.1";
      TRIAGE_PORT = toString port;
      LOKI_URL = "http://127.0.0.1:${toString lokiPort}";
      ORACLE_TRIAGE_URL = "http://oracle.localdomain:8025";
      GRAFANA_URL = "https://grafana.${mainaddr}";
    };
    serviceConfig = {
      ExecStart = "${pkgs.python3}/bin/python3 -I ${./triage-bridge.py}";
      DynamicUser = true;
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      Restart = "always";
      RestartSec = "5s";
    };
  };

  services.traefik.dynamicConfigOptions.http = {
    routers.grafana-triage = {
      rule = "Host(`grafana.${mainaddr}`) && PathPrefix(`/triage`)";
      service = "grafana-triage";
      entryPoints = [
        "http"
        "https"
      ];
      middlewares = [ "tinyauth@docker" ];
      priority = 100;
      tls = { };
    };
    services.grafana-triage.loadBalancer.servers = [
      { url = "http://127.0.0.1:${toString port}"; }
    ];
  };
}
