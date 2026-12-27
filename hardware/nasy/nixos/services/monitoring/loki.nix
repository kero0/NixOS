{
  config,
  configdir,
  mainaddr,
  pkgs,
  ...
}:
let
  home = "(ClientIP(`10.0.0.0/8`) || ClientIP(`100.64.0.0/10`) || ClientIP(`fc00::/7`) || ClientIP(`127.0.0.1/32`))";
  lokiPort = config.services.loki.configuration.server.http_listen_port;
in
{
  services = {
    loki = {
      enable = true;
      dataDir = "${configdir}/loki";
      configuration = {
        analytics.reporting_enabled = false;
        auth_enabled = false;

        server = {
          http_listen_address = "127.0.0.1";
          http_listen_port = 31300;
          grpc_listen_port = 9123;
        };
        ingester = rec {
          lifecycler = {
            address = "127.0.0.1";
            ring = {
              kvstore.store = "inmemory";
              replication_factor = 1;
            };
          };
          chunk_idle_period = max_chunk_age;
          max_chunk_age = "1h";
          chunk_target_size = 1 * 1024 * 1024;
          chunk_retain_period = "30s";
        };
        common = {
          ring = {
            instance_addr = "127.0.0.1";
            kvstore.store = "inmemory";
          };
          replication_factor = 1;
          path_prefix = config.services.loki.dataDir;
        };
        schema_config.configs = [
          {
            from = "2026-03-01";
            store = "tsdb";
            object_store = "filesystem";
            schema = "v13";
            index = {
              prefix = "index_";
              period = "24h";
            };
          }
        ];
        storage_config = {
          tsdb_shipper = {
            active_index_directory = "${config.services.loki.dataDir}/tsdb-index";
            cache_location = "${config.services.loki.dataDir}/tsdb-cache";
            cache_ttl = "24h";
          };
          filesystem.directory = "${config.services.loki.dataDir}/chunks";
        };
        limits_config = {
          reject_old_samples = true;
          reject_old_samples_max_age = "168h";
          retention_period = "2160h";
        };

        compactor = {
          working_directory = config.services.loki.dataDir;
          compactor_ring.kvstore.store = "inmemory";
          retention_enabled = true;
          delete_request_store = "filesystem";
        };
      };
    };
    traefik.dynamicConfigOptions.http = {
      routers.loki = {
        rule = "Host(`loki.${mainaddr}`) && ${home}";
        service = "loki";
        entryPoints = [
          "http"
          "https"
        ];
        tls = { };
      };
      services.loki.loadBalancer.servers = [
        { url = "http://127.0.0.1:${toString lokiPort}"; }
      ];
    };
    grafana.provision = {
      datasources.settings = {
        deleteDatasources = [
          {
            name = "Loki";
            orgId = 1;
          }
        ];
        datasources = [
          {
            name = "Loki";
            uid = "loki";
            type = "loki";
            access = "proxy";
            url = "http://127.0.0.1:${toString config.services.loki.configuration.server.http_listen_port}";
          }
        ];
      };
      dashboards.settings.providers = [
        {
          name = "Loki";
          options.path =
            let
              src =
                let
                  inherit (builtins)
                    attrNames
                    attrValues
                    fetchurl
                    readFile
                    replaceStrings
                    ;
                  replacements = {
                    "\${DS_LOKI}" = "Loki";
                  };
                in
                pkgs.writeText "loki.json"
                <| replaceStrings (attrNames replacements) (attrValues replacements)
                <| readFile
                <| fetchurl {
                  url = "https://grafana.com/api/dashboards/13639/revisions/2/download";
                  sha256 = "101lai075g45sspbnik2drdqinzmgv1yfq6888s520q8ia959m6r";
                };
            in
            pkgs.runCommand "Loki-Dashboard" { } ''
              mkdir $out;
              cp ${src} $out/loki.json
            '';
          updateIntervalSeconds = 60 * 60 * 24 * 365;
          disableDeletion = true;
        }
      ];
    };
  };
}
