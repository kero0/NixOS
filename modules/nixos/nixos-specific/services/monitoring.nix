{
  config,
  lib,
  ...
}:
let
  inherit (lib)
    mkIf
    mkOption
    types
    ;
  cfg = config.my.services.monitoring;
  host = config.networking.hostName;
in
{
  options.my.services.monitoring = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Ship systemd journal logs and host metrics to nasy via Grafana Alloy.";
    };

    lokiUrl = mkOption {
      type = types.str;
      default = "https://loki.whvdjsi.duckdns.org/loki/api/v1/push";
      description = "Loki push endpoint URL.";
    };

    prometheusRemoteWriteUrl = mkOption {
      type = types.str;
      default = "https://prometheus.whvdjsi.duckdns.org/api/v1/write";
      description = "Prometheus remote_write endpoint URL.";
    };

    role = mkOption {
      type = types.enum [
        "server"
        "desktop"
      ];
      default = if config.my.server.enable then "server" else "desktop";
      description = "Host role label used by dashboards and alert rules (e.g. excluding laptops from host-down alerts).";
    };

    httpListenPort = mkOption {
      type = types.port;
      default = 12345;
      description = "Local loopback port for Alloy's HTTP UI/metrics endpoint.";
    };
  };

  config = mkIf cfg.enable {
    services.alloy = {
      enable = true;
      extraFlags = [
        "--server.http.listen-addr=127.0.0.1:${toString cfg.httpListenPort}"
        "--disable-reporting"
      ];
    };

    systemd.services.alloy = mkIf config.services.tailscale.enable {
      after = [ "tailscaled.service" ];
      wants = [ "tailscaled.service" ];
    };

    environment.etc."alloy/telemetry.alloy".text = ''
      loki.write "nasy" {
        endpoint {
          url = "${cfg.lokiUrl}"
        }
        external_labels = {
          host = "${host}",
          role = "${cfg.role}",
        }
      }

      loki.relabel "journal" {
        forward_to = []

        rule {
          source_labels = ["__journal__systemd_unit"]
          target_label  = "systemd_unit"
        }

        rule {
          source_labels = ["__journal_syslog_identifier"]
          target_label  = "syslog_identifier"
        }

        rule {
          source_labels = ["__journal_priority_keyword"]
          target_label  = "level"
        }

        rule {
          source_labels = ["__journal__transport"]
          target_label  = "transport"
        }
      }

      loki.process "journal_level" {
        forward_to = [loki.write.nasy.receiver]

        // Reclassify container/app INFO/WARN/DEBUG lines written to stderr
        stage.match {
          selector = "{level=\"error\"}"

          stage.regex {
            expression = "^(?:\\d{4}-\\d{2}-\\d{2}[T ]\\d{2}:\\d{2}:\\d{2}(?:[.,]\\d+)?(?:Z|[+-]\\d{2}:?\\d{2})?\\s+)?(?P<msg_level>INF|INFO|WRN|WARN|WARNING|DBG|DEBUG)(?:[:\\s]|$)"
          }

          stage.template {
            source   = "normalized_level"
            template = "{{ if or (eq .msg_level \"INF\") (eq .msg_level \"INFO\") }}info{{ else if or (eq .msg_level \"WRN\") (eq .msg_level \"WARN\") (eq .msg_level \"WARNING\") }}warning{{ else if or (eq .msg_level \"DBG\") (eq .msg_level \"DEBUG\") }}debug{{ end }}"
          }

          stage.labels {
            values = {
              level = "normalized_level",
            }
          }
        }
      }

      loki.source.journal "read" {
        forward_to    = [loki.process.journal_level.receiver]
        relabel_rules = loki.relabel.journal.rules
        labels        = {
          job       = "systemd-journal",
          component = "loki.source.journal",
        }
      }

      prometheus.exporter.unix "host" {
        enable_collectors = ["systemd"]
      }

      discovery.relabel "unix" {
        targets = prometheus.exporter.unix.host.targets

        rule {
          target_label = "instance"
          replacement  = "${host}"
        }

        rule {
          target_label = "host"
          replacement  = "${host}"
        }

        rule {
          target_label = "role"
          replacement  = "${cfg.role}"
        }

        rule {
          target_label = "job"
          replacement  = "node"
        }
      }

      prometheus.scrape "unix" {
        targets         = discovery.relabel.unix.output
        forward_to      = [prometheus.remote_write.nasy.receiver]
        scrape_interval = "15s"
      }

      ${lib.optionalString (config.services.comin.enable or false) ''
        prometheus.scrape "comin" {
          targets = [{
            __address__ = "127.0.0.1:${toString config.services.comin.exporter.port}",
            instance    = "${host}",
            host        = "${host}",
            role        = "${cfg.role}",
            job         = "comin",
          }]
          forward_to      = [prometheus.remote_write.nasy.receiver]
          scrape_interval = "30s"
        }
      ''}

      prometheus.remote_write "nasy" {
        endpoint {
          url = "${cfg.prometheusRemoteWriteUrl}"
        }
      }
    '';
  };
}
