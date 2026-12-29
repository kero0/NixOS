{
  config,
  lib,
  ...
}:
let
  ntfyEnabled = config.services.grafana-to-ntfy.enable;
  ntfyPort = config.services.grafana-to-ntfy.settings.port;

  # Remote always-on servers monitored for heartbeat loss (laptops excluded)
  alwaysOnServers = [
    "oracle"
    "backy"
    "hass"
    "tang"
    "theater"
    "vpny"
  ];

  mkPromRule =
    {
      uid,
      title,
      expr,
      for ? "5m",
      noDataState ? "OK",
      severity ? "warning",
      summary,
      description,
      dashboardUid ? "fleet-overview",
    }:
    {
      inherit
        uid
        title
        for
        noDataState
        dashboardUid
        ;
      condition = "C";
      execErrState = "KeepLast";
      annotations = {
        inherit summary description;
      };
      labels = {
        inherit severity;
      };
      data = [
        {
          refId = "A";
          relativeTimeRange = {
            from = 600;
            to = 0;
          };
          datasourceUid = "prometheus";
          model = {
            inherit expr;
            instant = true;
            range = false;
            refId = "A";
          };
        }
        {
          refId = "C";
          relativeTimeRange = {
            from = 600;
            to = 0;
          };
          datasourceUid = "__expr__";
          model = {
            type = "threshold";
            expression = "A";
            refId = "C";
            conditions = [
              {
                evaluator = {
                  params = [ 0 ];
                  type = "gt";
                };
                operator.type = "and";
                query.params = [ "C" ];
                reducer.type = "last";
                type = "query";
              }
            ];
          };
        }
      ];
    };

  mkLokiRule =
    {
      uid,
      title,
      expr,
      threshold ? 0,
      rangeSeconds ? 300,
      for ? "1m",
      severity ? "warning",
      summary,
      description,
      dashboardUid ? "fleet-logs",
    }:
    {
      inherit
        uid
        title
        for
        dashboardUid
        ;
      condition = "C";
      noDataState = "OK";
      execErrState = "KeepLast";
      annotations = {
        inherit summary description;
      };
      labels = {
        inherit severity;
      };
      data = [
        {
          refId = "A";
          relativeTimeRange = {
            from = rangeSeconds;
            to = 0;
          };
          datasourceUid = "loki";
          model = {
            inherit expr;
            queryType = "instant";
            refId = "A";
          };
        }
        {
          refId = "C";
          relativeTimeRange = {
            from = rangeSeconds;
            to = 0;
          };
          datasourceUid = "__expr__";
          model = {
            type = "threshold";
            expression = "A";
            refId = "C";
            conditions = [
              {
                evaluator = {
                  params = [ threshold ];
                  type = "gt";
                };
                operator.type = "and";
                query.params = [ "C" ];
                reducer.type = "last";
                type = "query";
              }
            ];
          };
        }
      ];
    };

  fsFilter = ''fstype!~"tmpfs|ramfs|overlay|squashfs|nsfs|tracefs|cgroup2|proc|sysfs|devtmpfs|fuse\\..*"'';
in
{
  config = lib.mkIf ntfyEnabled {
    systemd.services.grafana.serviceConfig.LoadCredential = [
      "ntfy-pass:${config.sops.secrets.ntfy-default-pass.path}"
    ];

    services.grafana.provision.alerting = {
      contactPoints.settings = {
        apiVersion = 1;
        contactPoints = [
          {
            orgId = 1;
            name = "ntfy";
            receivers = [
              {
                uid = "ntfy-webhook";
                type = "webhook";
                settings = {
                  url = "http://127.0.0.1:${toString ntfyPort}";
                  httpMethod = "POST";
                  username = config.services.grafana-to-ntfy.settings.bauthUser;
                  password = "$__file{/run/credentials/grafana.service/ntfy-pass}";
                };
                disableResolveMessage = false;
              }
            ];
          }
        ];
      };

      policies.settings = {
        apiVersion = 1;
        policies = [
          {
            orgId = 1;
            receiver = "ntfy";
            group_by = [
              "grafana_folder"
              "alertname"
              "host"
            ];
            group_wait = "30s";
            group_interval = "5m";
            repeat_interval = "4h";
          }
        ];
      };

      rules.settings = {
        apiVersion = 1;
        groups = [
          {
            orgId = 1;
            name = "fleet-availability";
            folder = "Fleet Alerts";
            interval = "1m";
            rules = map (
              host:
              mkPromRule {
                uid = "host-down-${host}";
                title = "Server down: ${host}";
                expr = ''absent_over_time(node_uname_info{host="${host}"}[1h])'';
                for = "1m";
                severity = "critical";
                summary = "Server ${host} is unreachable";
                description = "No metrics have been received from ${host} for over 1 hour.";
              }
            ) alwaysOnServers;
          }
          {
            orgId = 1;
            name = "fleet-resources";
            folder = "Fleet Alerts";
            interval = "1m";
            rules = [
              (mkPromRule {
                uid = "failed-systemd-unit";
                title = "Failed systemd unit";
                expr = ''node_systemd_unit_state{state="failed"} == 1'';
                for = "2m";
                severity = "critical";
                summary = "Systemd unit {{ $labels.name }} failed on {{ $labels.host }}";
                description = "Unit {{ $labels.name }} on {{ $labels.host }} has been in failed state for 2 minutes.";
                dashboardUid = "failed-units";
              })
              (mkPromRule {
                uid = "high-disk-usage";
                title = "High disk usage (>85%)";
                expr = "((1 - (node_filesystem_avail_bytes{${fsFilter}} / node_filesystem_size_bytes{${fsFilter}})) * 100) > 85";
                for = "5m";
                severity = "warning";
                summary = "Disk {{ $labels.mountpoint }} on {{ $labels.host }} is >85% full";
                description = "Filesystem {{ $labels.mountpoint }} ({{ $labels.fstype }}) on {{ $labels.host }} has exceeded 85% usage.";
              })
              (mkPromRule {
                uid = "high-memory-usage";
                title = "High memory usage (>90%)";
                expr = "((1 - (node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)) * 100) > 90";
                for = "5m";
                severity = "warning";
                summary = "Memory usage >90% on {{ $labels.host }}";
                description = "Available memory on {{ $labels.host }} has been below 10% for 5 minutes.";
              })
              (mkPromRule {
                uid = "high-cpu-usage";
                title = "Sustained high CPU (>90%)";
                expr = ''((1 - avg by (host) (rate(node_cpu_seconds_total{mode="idle"}[5m]))) * 100) > 90'';
                for = "10m";
                severity = "warning";
                summary = "Sustained high CPU (>90%) on {{ $labels.host }}";
                description = "CPU utilization on {{ $labels.host }} has stayed above 90% for 10 minutes.";
              })
            ];
          }
          {
            orgId = 1;
            name = "fleet-logs";
            folder = "Fleet Alerts";
            interval = "1m";
            rules = [
              (mkLokiRule {
                uid = "oom-killer";
                title = "OOM killer triggered";
                expr = ''sum by (host) (count_over_time({job="systemd-journal", transport="kernel"} |~ "(?i)(Out of memory: Killed process|oom-kill:constraint=|invoked oom-killer)" [5m]))'';
                threshold = 0;
                for = "0s";
                severity = "critical";
                summary = "OOM killer triggered on {{ $labels.host }}";
                description = "The kernel OOM killer terminated a process on {{ $labels.host }}. Check Fleet Logs for details.";
              })
              (mkLokiRule {
                uid = "critical-kernel-errors";
                title = "Critical log event (emerg/alert/crit)";
                expr = ''sum by (host) (count_over_time({job="systemd-journal", level=~"emerg|alert|crit"} [5m]))'';
                threshold = 0;
                for = "1m";
                severity = "critical";
                summary = "Critical/emergency journal errors on {{ $labels.host }}";
                description = "One or more emerg/alert/crit journal entries were logged on {{ $labels.host }} in the last 5 minutes.";
              })
              (mkLokiRule {
                uid = "error-log-burst";
                title = "Error log burst (>20 errs in 5m)";
                expr = ''sum by (host, systemd_unit) (count_over_time({job="systemd-journal", level="error"} [5m]))'';
                threshold = 20;
                for = "2m";
                severity = "warning";
                summary = "Error log burst from {{ $labels.systemd_unit }} on {{ $labels.host }}";
                description = "More than 20 error-level log lines were emitted by {{ $labels.systemd_unit }} on {{ $labels.host }} in 5 minutes.";
              })
              (mkLokiRule {
                uid = "comin-reboot-queued";
                title = "GitOps update queued for reboot";
                expr = ''sum by (host) (count_over_time({job="systemd-journal", syslog_identifier="comin-gitops", role="server"} |= "REBOOT_QUEUED" [5m]))'';
                threshold = 0;
                for = "0s";
                severity = "info";
                summary = "NixOS update queued for reboot on {{ $labels.host }}";
                description = "comin queued a new NixOS generation on {{ $labels.host }} requiring a reboot (kernel/systemd/GPU change).";
              })
              (mkLokiRule {
                uid = "comin-deploy-failed";
                title = "GitOps deploy failed";
                expr = ''sum by (host) (count_over_time({job="systemd-journal", syslog_identifier="comin-gitops", role="server"} |= "DEPLOY_FAILED" [5m]))'';
                threshold = 0;
                for = "0s";
                severity = "critical";
                summary = "comin GitOps deploy failed on {{ $labels.host }}";
                description = "comin failed to build or deploy the latest generation on {{ $labels.host }}. Check journalctl -u comin.";
              })
            ];
          }
          {
            orgId = 1;
            name = "esphome-logs";
            folder = "Fleet Alerts";
            interval = "1m";
            rules = [
              (mkLokiRule {
                uid = "esphome-crash-watchdog";
                title = "ESPHome crash / watchdog / brownout";
                expr = ''sum by (host) (count_over_time({cluster="esphome"} |~ "(?i)(Guru Meditation|Task watchdog|Interrupt wdt|Brownout detector|LoadProhibited|StoreProhibited|InstrFetchProhibited|stack overflow|Unhandled exception|assert failed)" [5m]))'';
                threshold = 0;
                for = "0s";
                severity = "critical";
                dashboardUid = "esphome-logs";
                summary = "ESPHome device {{ $labels.host }} crashed or hit watchdog/brownout";
                description = "Crash, watchdog reset, or brownout detected in syslog from {{ $labels.host }}.";
              })
              (mkLokiRule {
                uid = "esphome-boot-loop";
                title = "ESPHome boot loop (>2 boots in 15m)";
                expr = ''sum by (host) (count_over_time({cluster="esphome"} |~ "(?i)(ESPHome version|Starting log output from)" [15m]))'';
                threshold = 2;
                rangeSeconds = 900;
                for = "0s";
                severity = "critical";
                dashboardUid = "esphome-logs";
                summary = "ESPHome device {{ $labels.host }} is boot-looping";
                description = "Device {{ $labels.host }} logged more than 2 startups within 15 minutes.";
              })
              (mkLokiRule {
                uid = "esphome-error-burst";
                title = "ESPHome error burst (>10 errs in 5m)";
                expr = ''sum by (host) (count_over_time({cluster="esphome", level=~"emerg|emergency|alert|crit|critical|err|error"} [5m]))'';
                threshold = 10;
                for = "2m";
                severity = "warning";
                dashboardUid = "esphome-logs";
                summary = "ESPHome error burst on {{ $labels.host }}";
                description = "More than 10 error-level syslog messages received from {{ $labels.host }} in 5 minutes.";
              })
              (mkLokiRule {
                uid = "esphome-connectivity-flap";
                title = "ESPHome WiFi/API/MQTT disconnect flapping";
                expr = ''sum by (host) (count_over_time({cluster="esphome"} |~ "(?i)(Lost WiFi|Disconnected from|Error while connecting to network|Connection closed|Auth Expired|MQTT.*disconnected)" [10m]))'';
                threshold = 5;
                rangeSeconds = 600;
                for = "2m";
                severity = "warning";
                dashboardUid = "esphome-logs";
                summary = "ESPHome device {{ $labels.host }} is repeatedly disconnecting";
                description = "More than 5 WiFi/API/MQTT disconnect events logged by {{ $labels.host }} in 10 minutes.";
              })
            ];
          }
        ];
      };
    };
  };
}
