{
  config,
  mainaddr,
  pkgs,
  ...
}:
let
  home = "(ClientIP(`10.0.0.0/8`) || ClientIP(`100.64.0.0/10`) || ClientIP(`fc00::/7`) || ClientIP(`127.0.0.1/32`))";
in
{
  services = {
    prometheus = {
      enable = true;
      listenAddress = "127.0.0.1";
      retentionTime = "90d";
      extraFlags = [ "--web.enable-remote-write-receiver" ];
      globalConfig.scrape_interval = "15s";
    };
    traefik.dynamicConfigOptions.http = {
      routers.prometheus = {
        rule = "Host(`prometheus.${mainaddr}`) && ${home}";
        service = "prometheus";
        entryPoints = [
          "http"
          "https"
        ];
        tls = { };
      };
      services.prometheus.loadBalancer.servers = [
        { url = "http://127.0.0.1:${toString config.services.prometheus.port}"; }
      ];
    };
    grafana.provision = {
      datasources.settings = {
        deleteDatasources = [
          {
            name = "Prometheus";
            orgId = 1;
          }
        ];
        datasources = [
          {
            name = "Prometheus";
            uid = "prometheus";
            type = "prometheus";
            url = "http://127.0.0.1:${toString config.services.prometheus.port}";
            isDefault = true;
            editable = false;
          }
        ];
      };
      dashboards.settings.providers = [
        rec {
          name = "Prometheus";
          options.path =
            let
              src = pkgs.fetchFromGitHub {
                owner = "rfmoz";
                repo = "grafana-dashboards";
                rev = "76b2125f29757fc4886b8f25c6fa7ce96878fc4c";
                hash = "sha256-xRR2VQ/XkqSfhcON+idYgNQIZ5Sn1pSfYtqSdHKD4Bs=";
              };

            in
            pkgs.runCommand "Prometheus-Dashboard" { nativeBuildInputs = [ pkgs.jq ]; } ''
              mkdir $out
              jq '
                .templating.list |= map(
                  if .name == "job" then
                    .query = { query: "label_values(node_uname_info{job=\"node\"}, job)", refId: "Prometheus-job-Variable-Query" }
                    | .current = { selected: true, text: "node", value: "node" }
                  else . end
                )
              ' ${src}/prometheus/node-exporter-full.json > $out/prometheus.json
            '';
          updateIntervalSeconds = 60 * 60 * 24 * 365;
          disableDeletion = true;
        }
      ];
    };
  };
}
