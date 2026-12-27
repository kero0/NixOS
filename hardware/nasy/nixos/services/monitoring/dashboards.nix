{
  pkgs,
  ...
}:
let
  promDs = {
    type = "prometheus";
    uid = "prometheus";
  };
  lokiDs = {
    type = "loki";
    uid = "loki";
  };

  fleetOverviewDashboard = {
    uid = "fleet-overview";
    title = "Fleet Overview & Performance";
    tags = [
      "fleet"
      "prometheus"
      "nixos"
    ];
    timezone = "browser";
    schemaVersion = 39;
    refresh = "30s";
    time = {
      from = "now-3h";
      to = "now";
    };
    links = [
      {
        title = "Host Performance Details (Node Exporter Full)";
        type = "link";
        icon = "dashboard";
        url = "/d/rYdddlPWk?var-job=node&var-nodename=\${host:percentencode}&var-node=\${host:percentencode}&\${__url_time_range}";
        targetBlank = false;
      }
    ];
    templating.list = [
      {
        name = "role";
        label = "Role";
        type = "query";
        datasource = promDs;
        query = "label_values(node_uname_info, role)";
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
        refresh = 1;
      }
      {
        name = "host";
        label = "Host";
        type = "query";
        datasource = promDs;
        query = ''label_values(node_uname_info{role=~"$role"}, host)'';
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
        refresh = 1;
      }
    ];
    panels = [
      {
        id = 1;
        type = "stat";
        title = "Hosts Reporting";
        datasource = promDs;
        gridPos = {
          x = 0;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''count(node_uname_info{role=~"$role", host=~"$host"})'';
            instant = true;
          }
        ];
        fieldConfig.defaults = {
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "red";
                value = null;
              }
              {
                color = "green";
                value = 1;
              }
            ];
          };
        };
      }
      {
        id = 2;
        type = "stat";
        title = "Failed Systemd Units";
        datasource = promDs;
        gridPos = {
          x = 6;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum(node_systemd_unit_state{state="failed", role=~"$role", host=~"$host"}) or vector(0)'';
            instant = true;
          }
        ];
        fieldConfig.defaults = {
          color.mode = "thresholds";
          links = [
            {
              title = "Open Failed Systemd Units & Diagnostics";
              url = "/d/failed-units?var-role=\${role}&var-host=\${host}&\${__url_time_range}";
            }
          ];
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "red";
                value = 1;
              }
            ];
          };
        };
      }
      {
        id = 3;
        type = "stat";
        title = "Peak Memory Usage";
        datasource = promDs;
        gridPos = {
          x = 12;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''max((1 - (node_memory_MemAvailable_bytes{role=~"$role", host=~"$host"} / node_memory_MemTotal_bytes{role=~"$role", host=~"$host"})) * 100)'';
            instant = true;
          }
        ];
        fieldConfig.defaults = {
          unit = "percent";
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "orange";
                value = 80;
              }
              {
                color = "red";
                value = 90;
              }
            ];
          };
        };
      }
      {
        id = 4;
        type = "stat";
        title = "Peak Disk Usage";
        datasource = promDs;
        gridPos = {
          x = 18;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''max((1 - (node_filesystem_avail_bytes{role=~"$role", host=~"$host", fstype!~"tmpfs|ramfs|overlay|squashfs|nsfs|tracefs|cgroup2|proc|sysfs|devtmpfs|fuse\\..*"} / node_filesystem_size_bytes{role=~"$role", host=~"$host", fstype!~"tmpfs|ramfs|overlay|squashfs|nsfs|tracefs|cgroup2|proc|sysfs|devtmpfs|fuse\\..*"})) * 100)'';
            instant = true;
          }
        ];
        fieldConfig.defaults = {
          unit = "percent";
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "orange";
                value = 75;
              }
              {
                color = "red";
                value = 85;
              }
            ];
          };
        };
      }
      {
        id = 5;
        type = "timeseries";
        title = "CPU Usage (%) by Host";
        datasource = promDs;
        gridPos = {
          x = 0;
          y = 4;
          w = 12;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''(1 - avg by (host) (rate(node_cpu_seconds_total{mode="idle", role=~"$role", host=~"$host"}[5m]))) * 100'';
            legendFormat = "{{host}}";
          }
        ];
        fieldConfig.defaults = {
          unit = "percent";
          min = 0;
          max = 100;
        };
      }
      {
        id = 6;
        type = "timeseries";
        title = "Memory Usage (%) by Host";
        datasource = promDs;
        gridPos = {
          x = 12;
          y = 4;
          w = 12;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''(1 - (node_memory_MemAvailable_bytes{role=~"$role", host=~"$host"} / node_memory_MemTotal_bytes{role=~"$role", host=~"$host"})) * 100'';
            legendFormat = "{{host}}";
          }
        ];
        fieldConfig.defaults = {
          unit = "percent";
          min = 0;
          max = 100;
        };
      }
      {
        id = 7;
        type = "timeseries";
        title = "System Load (5m) by Host";
        datasource = promDs;
        gridPos = {
          x = 0;
          y = 12;
          w = 24;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''node_load5{role=~"$role", host=~"$host"}'';
            legendFormat = "{{host}}";
          }
        ];
      }
      {
        id = 8;
        type = "timeseries";
        title = "Network Traffic (RX) by Host";
        datasource = promDs;
        gridPos = {
          x = 0;
          y = 20;
          w = 12;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum by (host) (rate(node_network_receive_bytes_total{device!="lo", role=~"$role", host=~"$host"}[5m]))'';
            legendFormat = "{{host}}";
          }
        ];
        fieldConfig.defaults = {
          unit = "Bps";
          min = 0;
        };
      }
      {
        id = 11;
        type = "timeseries";
        title = "Network Traffic (TX) by Host";
        datasource = promDs;
        gridPos = {
          x = 12;
          y = 20;
          w = 12;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum by (host) (rate(node_network_transmit_bytes_total{device!="lo", role=~"$role", host=~"$host"}[5m]))'';
            legendFormat = "{{host}}";
          }
        ];
        fieldConfig.defaults = {
          unit = "Bps";
          min = 0;
        };
      }
      {
        id = 9;
        type = "table";
        title = "Filesystem Usage";
        datasource = promDs;
        gridPos = {
          x = 0;
          y = 28;
          w = 12;
          h = 8;
        };
        targets =
          let
            fsSel = ''role=~"$role", host=~"$host", fstype!~"tmpfs|ramfs|overlay|squashfs|nsfs|tracefs|cgroup2|proc|sysfs|devtmpfs|fuse\\..*", mountpoint!~"/nix/store|/run/.*|/var/lib/containers/.*" '';
          in
          [
            {
              refId = "A";
              expr = "max by (host, mountpoint, fstype) ((1 - (node_filesystem_avail_bytes{${fsSel}} / node_filesystem_size_bytes{${fsSel}})) * 100)";
              instant = true;
              format = "table";
            }
            {
              refId = "B";
              expr = "max by (host, mountpoint, fstype) (node_filesystem_size_bytes{${fsSel}} - node_filesystem_avail_bytes{${fsSel}})";
              instant = true;
              format = "table";
            }
            {
              refId = "C";
              expr = "max by (host, mountpoint, fstype) (node_filesystem_size_bytes{${fsSel}})";
              instant = true;
              format = "table";
            }
          ];
        transformations = [
          {
            id = "merge";
            options = { };
          }
          {
            id = "organize";
            options = {
              excludeByName.Time = true;
              indexByName = {
                host = 0;
                mountpoint = 1;
                fstype = 2;
                "Value #B" = 3;
                "Value #C" = 4;
                "Value #A" = 5;
              };
              renameByName = {
                host = "Host";
                mountpoint = "Mountpoint";
                fstype = "Type";
                "Value #B" = "Used";
                "Value #C" = "Size";
                "Value #A" = "Usage %";
              };
            };
          }
        ];
        options = {
          cellHeight = "sm";
          showHeader = true;
          sortBy = [
            {
              displayName = "Usage %";
              desc = true;
            }
          ];
        };
        fieldConfig = {
          defaults.custom.filterable = true;
          overrides = [
            {
              matcher = {
                id = "byName";
                options = "Host";
              };
              properties = [
                {
                  id = "custom.width";
                  value = 100;
                }
              ];
            }
            {
              matcher = {
                id = "byName";
                options = "Type";
              };
              properties = [
                {
                  id = "custom.width";
                  value = 75;
                }
              ];
            }
            {
              matcher = {
                id = "byName";
                options = "Used";
              };
              properties = [
                {
                  id = "unit";
                  value = "bytes";
                }
                {
                  id = "custom.width";
                  value = 95;
                }
              ];
            }
            {
              matcher = {
                id = "byName";
                options = "Size";
              };
              properties = [
                {
                  id = "unit";
                  value = "bytes";
                }
                {
                  id = "custom.width";
                  value = 95;
                }
              ];
            }
            {
              matcher = {
                id = "byName";
                options = "Usage %";
              };
              properties = [
                {
                  id = "unit";
                  value = "percent";
                }
                {
                  id = "decimals";
                  value = 1;
                }
                {
                  id = "min";
                  value = 0;
                }
                {
                  id = "max";
                  value = 100;
                }
                {
                  id = "custom.cellOptions";
                  value = {
                    type = "gauge";
                    mode = "gradient";
                    valueDisplayMode = "text";
                  };
                }
                {
                  id = "thresholds";
                  value = {
                    mode = "absolute";
                    steps = [
                      {
                        color = "green";
                        value = null;
                      }
                      {
                        color = "orange";
                        value = 75;
                      }
                      {
                        color = "red";
                        value = 85;
                      }
                    ];
                  };
                }
              ];
            }
          ];
        };
      }
      {
        id = 10;
        type = "table";
        title = "Failed Systemd Units";
        datasource = promDs;
        gridPos = {
          x = 12;
          y = 28;
          w = 12;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''node_systemd_unit_state{state="failed", role=~"$role", host=~"$host"} == 1'';
            instant = true;
            format = "table";
          }
        ];
        transformations = [
          {
            id = "organize";
            options = {
              excludeByName = {
                Time = true;
                __name__ = true;
                instance = true;
                job = true;
                state = true;
                Value = true;
              };
              renameByName = {
                host = "Host";
                name = "Unit";
                role = "Role";
                type = "Type";
              };
            };
          }
        ];
        fieldConfig.defaults.links = [
          {
            title = "Inspect failure & logs";
            url = "/d/failed-units?var-host=\${__data.fields.Host}&var-unit=\${__data.fields.Unit}&\${__url_time_range}";
          }
          {
            title = "Send to Remote Copilot (Oracle)";
            url = "/triage?host=\${__data.fields.Host}&unit=\${__data.fields.Unit}&from=\${__from}&to=\${__to}&target=remote";
            targetBlank = true;
          }
          {
            title = "Send to Local Oracle";
            url = "/triage?host=\${__data.fields.Host}&unit=\${__data.fields.Unit}&from=\${__from}&to=\${__to}&target=local";
            targetBlank = true;
          }
        ];
      }
    ];
  };

  fleetLogsDashboard = {
    uid = "fleet-logs";
    title = "Fleet Logs & Traceability";
    tags = [
      "fleet"
      "loki"
      "logs"
    ];
    timezone = "browser";
    schemaVersion = 39;
    refresh = "30s";
    time = {
      from = "now-3h";
      to = "now";
    };
    links = [
      {
        title = "Send to Remote Copilot (Oracle)";
        type = "link";
        url = "/triage?host=\${host:percentencode}&unit=\${unit:percentencode}&from=\${__from}&to=\${__to}&target=remote";
        targetBlank = true;
        icon = "external link";
      }
      {
        title = "Send to Local Oracle";
        type = "link";
        url = "/triage?host=\${host:percentencode}&unit=\${unit:percentencode}&from=\${__from}&to=\${__to}&target=local";
        targetBlank = true;
        icon = "external link";
      }
    ];
    templating.list = [
      {
        name = "host";
        label = "Host";
        type = "query";
        datasource = lokiDs;
        query = {
          type = 1;
          label = "host";
          stream = "";
          refId = "LokiVariableQueryEditor-VariableQuery";
        };
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
        refresh = 1;
      }
      {
        name = "unit";
        label = "Systemd Unit";
        type = "query";
        datasource = lokiDs;
        query = {
          type = 1;
          label = "systemd_unit";
          stream = ''{host=~"$host"}'';
          refId = "LokiVariableQueryEditor-VariableQuery";
        };
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
        refresh = 2;
      }
      {
        name = "level";
        label = "Severity";
        type = "custom";
        query = "emerg,alert,crit,err,warning,notice,info,debug";
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
      }
      {
        name = "search";
        label = "Search (regex)";
        type = "textbox";
        current = {
          selected = false;
          text = "";
          value = "";
        };
      }
    ];
    panels = [
      {
        id = 1;
        type = "timeseries";
        title = "Log Volume by Severity";
        datasource = lokiDs;
        gridPos = {
          x = 0;
          y = 0;
          w = 12;
          h = 7;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum by (level) (count_over_time({host=~"$host", systemd_unit=~"$unit", level=~"$level"} |~ "$search" [$__interval]))'';
            legendFormat = "{{level}}";
          }
        ];
        fieldConfig.defaults.custom = {
          drawStyle = "bars";
          stacking.mode = "normal";
        };
      }
      {
        id = 2;
        type = "timeseries";
        title = "Errors & Critical Logs by Host";
        datasource = lokiDs;
        gridPos = {
          x = 12;
          y = 0;
          w = 12;
          h = 7;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum by (host) (count_over_time({host=~"$host", level=~"emerg|alert|crit|err"} [$__interval]))'';
            legendFormat = "{{host}}";
          }
        ];
      }
      {
        id = 5;
        type = "text";
        title = "Send to Oracle";
        gridPos = {
          x = 0;
          y = 7;
          w = 24;
          h = 2;
        };
        options = {
          mode = "html";
          content = ''<p><strong>Diagnose selected host/unit in Oracle (Matrix):</strong> <a href="/triage?host=''${host:percentencode}&amp;unit=''${unit:percentencode}&amp;from=''${__from}&amp;to=''${__to}&amp;target=remote" target="_blank" rel="noopener">Send to Remote Copilot (Oracle)</a> &nbsp;|&nbsp; <a href="/triage?host=''${host:percentencode}&amp;unit=''${unit:percentencode}&amp;from=''${__from}&amp;to=''${__to}&amp;target=local" target="_blank" rel="noopener">Send to Local Oracle</a></p>'';
        };
      }
      {
        id = 3;
        type = "logs";
        title = "Recent Errors & Critical Events";
        datasource = lokiDs;
        gridPos = {
          x = 0;
          y = 9;
          w = 24;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''{host=~"$host", systemd_unit=~"$unit", level=~"emerg|alert|crit|err"} |~ "$search"'';
          }
        ];
        options = {
          showTime = true;
          showLabels = true;
          wrapLogMessage = true;
          enableLogDetails = true;
          sortOrder = "Descending";
        };
      }
      {
        id = 4;
        type = "logs";
        title = "Live Log Explorer";
        datasource = lokiDs;
        gridPos = {
          x = 0;
          y = 17;
          w = 24;
          h = 12;
        };
        targets = [
          {
            refId = "A";
            expr = ''{host=~"$host", systemd_unit=~"$unit", level=~"$level"} |~ "$search"'';
          }
        ];
        options = {
          showTime = true;
          showLabels = true;
          wrapLogMessage = true;
          enableLogDetails = true;
          sortOrder = "Descending";
        };
      }
    ];
  };

  esphomeLogsDashboard = {
    uid = "esphome-logs";
    title = "ESPHome Devices";
    tags = [
      "esphome"
      "iot"
      "loki"
      "syslog"
    ];
    timezone = "browser";
    schemaVersion = 39;
    refresh = "30s";
    time = {
      from = "now-3h";
      to = "now";
    };
    links = [
      {
        title = "Send to Remote Copilot (Oracle)";
        type = "link";
        url = "/triage?source=esphome&host=\${device:percentencode}&unit=\${component:percentencode}&from=\${__from}&to=\${__to}&target=remote";
        targetBlank = true;
        icon = "external link";
      }
      {
        title = "Send to Local Oracle";
        type = "link";
        url = "/triage?source=esphome&host=\${device:percentencode}&unit=\${component:percentencode}&from=\${__from}&to=\${__to}&target=local";
        targetBlank = true;
        icon = "external link";
      }
    ];
    templating.list = [
      {
        name = "device";
        label = "Device";
        type = "query";
        datasource = lokiDs;
        query = {
          type = 1;
          label = "host";
          stream = ''{cluster="esphome"}'';
          refId = "LokiVariableQueryEditor-VariableQuery";
        };
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
        refresh = 1;
      }
      {
        name = "component";
        label = "Component";
        type = "query";
        datasource = lokiDs;
        query = {
          type = 1;
          label = "application";
          stream = ''{cluster="esphome", host=~"$device"}'';
          refId = "LokiVariableQueryEditor-VariableQuery";
        };
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
        refresh = 2;
      }
      {
        name = "level";
        label = "Severity";
        type = "custom";
        query = "emerg,alert,crit,err,warning,notice,info,debug";
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
      }
      {
        name = "search";
        label = "Search (regex)";
        type = "textbox";
        current = {
          selected = false;
          text = "";
          value = "";
        };
      }
    ];
    panels = [
      {
        id = 1;
        type = "stat";
        title = "Devices Reporting";
        datasource = lokiDs;
        gridPos = {
          x = 0;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''count(sum by (host) (count_over_time({cluster="esphome", host=~"$device"} [$__range])))'';
            queryType = "instant";
          }
        ];
        fieldConfig.defaults.noValue = "0";
      }
      {
        id = 2;
        type = "stat";
        title = "Errors & Criticals";
        datasource = lokiDs;
        gridPos = {
          x = 6;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum(count_over_time({cluster="esphome", host=~"$device", level=~"emerg|emergency|alert|crit|critical|err|error"} [$__range]))'';
            queryType = "instant";
          }
        ];
        fieldConfig.defaults = {
          noValue = "0";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "yellow";
                value = 1;
              }
              {
                color = "red";
                value = 10;
              }
            ];
          };
        };
      }
      {
        id = 3;
        type = "stat";
        title = "Warnings";
        datasource = lokiDs;
        gridPos = {
          x = 12;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum(count_over_time({cluster="esphome", host=~"$device", level="warning"} [$__range]))'';
            queryType = "instant";
          }
        ];
        fieldConfig.defaults = {
          noValue = "0";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "yellow";
                value = 1;
              }
            ];
          };
        };
      }
      {
        id = 4;
        type = "stat";
        title = "Reboots / Crashes";
        datasource = lokiDs;
        gridPos = {
          x = 18;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum(count_over_time({cluster="esphome", host=~"$device"} |~ "(?i)(ESPHome version|Reset reason|Guru Meditation|Task watchdog|Brownout)" [$__range]))'';
            queryType = "instant";
          }
        ];
        fieldConfig.defaults = {
          noValue = "0";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "yellow";
                value = 1;
              }
              {
                color = "red";
                value = 3;
              }
            ];
          };
        };
      }
      {
        id = 5;
        type = "timeseries";
        title = "Log Volume by Severity";
        datasource = lokiDs;
        gridPos = {
          x = 0;
          y = 4;
          w = 12;
          h = 7;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum by (level) (count_over_time({cluster="esphome", host=~"$device", application=~"$component", level=~"$level"} |~ "$search" [$__interval]))'';
            legendFormat = "{{level}}";
          }
        ];
        fieldConfig.defaults.custom = {
          drawStyle = "bars";
          stacking.mode = "normal";
        };
      }
      {
        id = 6;
        type = "timeseries";
        title = "Errors & Warnings by Device";
        datasource = lokiDs;
        gridPos = {
          x = 12;
          y = 4;
          w = 12;
          h = 7;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum by (host) (count_over_time({cluster="esphome", host=~"$device", level=~"emerg|emergency|alert|crit|critical|err|error|warning"} [$__interval]))'';
            legendFormat = "{{host}}";
          }
        ];
      }
      {
        id = 7;
        type = "timeseries";
        title = "WiFi / API / MQTT Connectivity Events";
        datasource = lokiDs;
        gridPos = {
          x = 0;
          y = 11;
          w = 12;
          h = 6;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum by (host) (count_over_time({cluster="esphome", host=~"$device"} |~ "(?i)(Lost WiFi|Disconnected|Error while connecting|Connection closed|Reconnecting|WiFi.*failed|MQTT.*disconnect)" [$__interval]))'';
            legendFormat = "{{host}}";
          }
        ];
      }
      {
        id = 8;
        type = "timeseries";
        title = "Log Rate by Device";
        datasource = lokiDs;
        gridPos = {
          x = 12;
          y = 11;
          w = 12;
          h = 6;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum by (host) (count_over_time({cluster="esphome", host=~"$device"} [$__interval]))'';
            legendFormat = "{{host}}";
          }
        ];
      }
      {
        id = 11;
        type = "text";
        title = "Send to Oracle";
        gridPos = {
          x = 0;
          y = 17;
          w = 24;
          h = 2;
        };
        options = {
          mode = "html";
          content = ''<p><strong>Diagnose selected ESPHome device in Oracle (Matrix):</strong> <a href="/triage?source=esphome&amp;host=''${device:percentencode}&amp;unit=''${component:percentencode}&amp;from=''${__from}&amp;to=''${__to}&amp;target=remote" target="_blank" rel="noopener">Send to Remote Copilot (Oracle)</a> &nbsp;|&nbsp; <a href="/triage?source=esphome&amp;host=''${device:percentencode}&amp;unit=''${component:percentencode}&amp;from=''${__from}&amp;to=''${__to}&amp;target=local" target="_blank" rel="noopener">Send to Local Oracle</a></p>'';
        };
      }
      {
        id = 9;
        type = "logs";
        title = "Recent Errors & Warnings";
        datasource = lokiDs;
        gridPos = {
          x = 0;
          y = 19;
          w = 24;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''{cluster="esphome", host=~"$device", application=~"$component", level=~"emerg|emergency|alert|crit|critical|err|error|warning"} |~ "$search"'';
          }
        ];
        options = {
          showTime = true;
          showLabels = true;
          wrapLogMessage = true;
          enableLogDetails = true;
          sortOrder = "Descending";
        };
      }
      {
        id = 10;
        type = "logs";
        title = "Live ESPHome Log Explorer";
        datasource = lokiDs;
        gridPos = {
          x = 0;
          y = 27;
          w = 24;
          h = 12;
        };
        targets = [
          {
            refId = "A";
            expr = ''{cluster="esphome", host=~"$device", application=~"$component", level=~"$level"} |~ "$search"'';
          }
        ];
        options = {
          showTime = true;
          showLabels = true;
          wrapLogMessage = true;
          enableLogDetails = true;
          sortOrder = "Descending";
        };
      }
    ];
  };

  failedUnitsDashboard = {
    uid = "failed-units";
    title = "Failed Systemd Units & Diagnostics";
    tags = [
      "fleet"
      "systemd"
      "prometheus"
      "loki"
      "nixos"
    ];
    timezone = "browser";
    schemaVersion = 39;
    refresh = "30s";
    time = {
      from = "now-6h";
      to = "now";
    };
    links = [
      {
        title = "Send to Remote Copilot (Oracle)";
        type = "link";
        url = "/triage?host=\${host:percentencode}&unit=\${unit:percentencode}&from=\${__from}&to=\${__to}&target=remote";
        targetBlank = true;
        icon = "external link";
      }
      {
        title = "Send to Local Oracle";
        type = "link";
        url = "/triage?host=\${host:percentencode}&unit=\${unit:percentencode}&from=\${__from}&to=\${__to}&target=local";
        targetBlank = true;
        icon = "external link";
      }
    ];
    templating.list = [
      {
        name = "role";
        label = "Role";
        type = "query";
        datasource = promDs;
        query = "label_values(node_uname_info, role)";
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
        refresh = 1;
      }
      {
        name = "host";
        label = "Host";
        type = "query";
        datasource = promDs;
        query = ''label_values(node_uname_info{role=~"$role"}, host)'';
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
        refresh = 1;
      }
      {
        name = "unit";
        label = "Failed Unit";
        type = "query";
        datasource = promDs;
        query = ''query_result(max by (name) (max_over_time(node_systemd_unit_state{state="failed", role=~"$role", host=~"$host"}[$__range])) == 1)'';
        regex = ''/name="([^"]+)"/'';
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
        refresh = 2;
      }
      {
        name = "level";
        label = "Severity";
        type = "custom";
        query = "emerg,alert,crit,err,warning,notice,info,debug";
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
      }
      {
        name = "search";
        label = "Search (regex)";
        type = "textbox";
        current = {
          selected = false;
          text = "";
          value = "";
        };
      }
    ];
    panels = [
      {
        id = 1;
        type = "stat";
        title = "Currently Failed Units";
        datasource = promDs;
        gridPos = {
          x = 0;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum(node_systemd_unit_state{state="failed", role=~"$role", host=~"$host"}) or vector(0)'';
            instant = true;
          }
        ];
        fieldConfig.defaults = {
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "red";
                value = 1;
              }
            ];
          };
        };
      }
      {
        id = 2;
        type = "stat";
        title = "Hosts with Failed Units";
        datasource = promDs;
        gridPos = {
          x = 6;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''count(sum by (host) (node_systemd_unit_state{state="failed", role=~"$role", host=~"$host"}) > 0) or vector(0)'';
            instant = true;
          }
        ];
        fieldConfig.defaults = {
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "red";
                value = 1;
              }
            ];
          };
        };
      }
      {
        id = 3;
        type = "stat";
        title = "Units Failed in Time Range";
        datasource = promDs;
        gridPos = {
          x = 12;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''count(max by (host, name) (max_over_time(node_systemd_unit_state{state="failed", role=~"$role", host=~"$host"}[$__range])) == 1) or vector(0)'';
            instant = true;
          }
        ];
        fieldConfig.defaults = {
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "yellow";
                value = 1;
              }
            ];
          };
        };
      }
      {
        id = 4;
        type = "stat";
        title = "Error Logs for Failed Units";
        datasource = lokiDs;
        gridPos = {
          x = 18;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum(count_over_time({job="systemd-journal", host=~"$host", systemd_unit=~"$unit", level=~"emerg|alert|crit|err"} [$__range]))'';
            queryType = "instant";
          }
        ];
        fieldConfig.defaults = {
          noValue = "0";
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "yellow";
                value = 1;
              }
              {
                color = "red";
                value = 10;
              }
            ];
          };
        };
      }
      {
        id = 9;
        type = "text";
        title = "Send to Oracle";
        gridPos = {
          x = 0;
          y = 4;
          w = 24;
          h = 2;
        };
        options = {
          mode = "html";
          content = ''<p><strong>Diagnose selected failure in Oracle (Matrix):</strong> <a href="/triage?host=''${host:percentencode}&amp;unit=''${unit:percentencode}&amp;from=''${__from}&amp;to=''${__to}&amp;target=remote" target="_blank" rel="noopener">Send to Remote Copilot (Oracle)</a> &nbsp;|&nbsp; <a href="/triage?host=''${host:percentencode}&amp;unit=''${unit:percentencode}&amp;from=''${__from}&amp;to=''${__to}&amp;target=local" target="_blank" rel="noopener">Send to Local Oracle</a> &nbsp;<em>(or click any row in the Failed Systemd Units table below)</em></p>'';
        };
      }
      {
        id = 5;
        type = "table";
        title = "Failed Systemd Units (Click a row to inspect logs or send to Oracle)";
        datasource = promDs;
        gridPos = {
          x = 0;
          y = 6;
          w = 12;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''node_systemd_unit_state{state="failed", role=~"$role", host=~"$host"} == 1'';
            instant = true;
            format = "table";
          }
        ];
        transformations = [
          {
            id = "organize";
            options = {
              excludeByName = {
                Time = true;
                __name__ = true;
                instance = true;
                job = true;
                state = true;
                Value = true;
              };
              indexByName = {
                host = 0;
                name = 1;
                role = 2;
                type = 3;
              };
              renameByName = {
                host = "Host";
                name = "Unit";
                role = "Role";
                type = "Type";
              };
            };
          }
        ];
        options = {
          cellHeight = "sm";
          showHeader = true;
          sortBy = [
            {
              displayName = "Host";
              desc = false;
            }
          ];
        };
        fieldConfig.defaults = {
          custom.filterable = true;
          links = [
            {
              title = "Filter logs to this unit";
              url = "/d/failed-units?var-host=\${__data.fields.Host}&var-unit=\${__data.fields.Unit}&\${__url_time_range}";
            }
            {
              title = "Send to Remote Copilot (Oracle)";
              url = "/triage?host=\${__data.fields.Host}&unit=\${__data.fields.Unit}&from=\${__from}&to=\${__to}&target=remote";
              targetBlank = true;
            }
            {
              title = "Send to Local Oracle";
              url = "/triage?host=\${__data.fields.Host}&unit=\${__data.fields.Unit}&from=\${__from}&to=\${__to}&target=local";
              targetBlank = true;
            }
            {
              title = "Open in Fleet Logs";
              url = "/d/fleet-logs?var-host=\${__data.fields.Host}&var-unit=\${__data.fields.Unit}&\${__url_time_range}";
            }
          ];
        };
      }
      {
        id = 6;
        type = "timeseries";
        title = "Failed Units Timeline";
        datasource = promDs;
        gridPos = {
          x = 12;
          y = 6;
          w = 12;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''node_systemd_unit_state{state="failed", role=~"$role", host=~"$host", name=~"$unit"} == 1'';
            legendFormat = "{{host}} — {{name}}";
          }
        ];
        fieldConfig.defaults = {
          min = 0;
          max = 1;
          custom = {
            drawStyle = "bars";
            fillOpacity = 70;
          };
        };
      }
      {
        id = 7;
        type = "logs";
        title = "Systemd Lifecycle & Failure Reasons (Exit Codes / Timeouts / OOM)";
        datasource = lokiDs;
        gridPos = {
          x = 0;
          y = 14;
          w = 24;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''{job="systemd-journal", host=~"$host", syslog_identifier="systemd"} |~ "$unit" |~ "(?i)(fail|error|exit|killed|oom|timeout|start-limit|core-dump|signal|result)"'';
          }
        ];
        options = {
          showTime = true;
          showLabels = true;
          wrapLogMessage = true;
          enableLogDetails = true;
          sortOrder = "Descending";
        };
      }
      {
        id = 8;
        type = "logs";
        title = "Failed Unit Logs (Journal Output)";
        datasource = lokiDs;
        gridPos = {
          x = 0;
          y = 22;
          w = 24;
          h = 12;
        };
        targets = [
          {
            refId = "A";
            expr = ''{job="systemd-journal", host=~"$host", systemd_unit=~"$unit", level=~"$level"} |~ "$search"'';
          }
        ];
        options = {
          showTime = true;
          showLabels = true;
          wrapLogMessage = true;
          enableLogDetails = true;
          sortOrder = "Descending";
        };
      }
    ];
  };

  cominGitopsDashboard = {
    uid = "comin-gitops";
    title = "Comin GitOps Status";
    tags = [
      "fleet"
      "gitops"
      "comin"
      "nixos"
    ];
    timezone = "browser";
    schemaVersion = 39;
    refresh = "30s";
    time = {
      from = "now-24h";
      to = "now";
    };
    links = [
      {
        title = "Fleet Overview";
        type = "link";
        icon = "dashboard";
        url = "/d/fleet-overview";
        targetBlank = false;
      }
      {
        title = "Send Comin Failure to Remote Copilot";
        type = "link";
        icon = "external link";
        url = "/triage?host=\${host:percentencode}&unit=comin.service&from=\${__from}&to=\${__to}&target=remote";
        targetBlank = true;
      }
      {
        title = "Send Comin Failure to Local Oracle";
        type = "link";
        icon = "external link";
        url = "/triage?host=\${host:percentencode}&unit=comin.service&from=\${__from}&to=\${__to}&target=local";
        targetBlank = true;
      }
    ];
    templating.list = [
      {
        name = "role";
        label = "Role";
        type = "query";
        datasource = promDs;
        query = "label_values(comin_build_info, role)";
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
        refresh = 1;
      }
      {
        name = "host";
        label = "Host";
        type = "query";
        datasource = promDs;
        query = ''label_values(comin_build_info{role=~"$role"}, host)'';
        includeAll = true;
        multi = true;
        current = {
          selected = true;
          text = "All";
          value = "$__all";
        };
        refresh = 1;
      }
    ];
    panels = [
      {
        id = 1;
        type = "stat";
        title = "Hosts Running Comin";
        datasource = promDs;
        gridPos = {
          x = 0;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''count(comin_build_info{role=~"$role", host=~"$host"})'';
            instant = true;
          }
        ];
        fieldConfig.defaults = {
          noValue = "0";
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "red";
                value = null;
              }
              {
                color = "green";
                value = 1;
              }
            ];
          };
        };
      }
      {
        id = 2;
        type = "stat";
        title = "Hosts Needing Reboot";
        datasource = promDs;
        gridPos = {
          x = 6;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''count(comin_need_to_reboot{role=~"$role", host=~"$host"} == 1) or vector(0)'';
            instant = true;
          }
        ];
        fieldConfig.defaults = {
          noValue = "0";
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "orange";
                value = 1;
              }
            ];
          };
        };
      }
      {
        id = 3;
        type = "stat";
        title = "Hosts Suspended";
        datasource = promDs;
        gridPos = {
          x = 12;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''count(comin_is_suspended{role=~"$role", host=~"$host"} == 1) or vector(0)'';
            instant = true;
          }
        ];
        fieldConfig.defaults = {
          noValue = "0";
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "yellow";
                value = 1;
              }
            ];
          };
        };
      }
      {
        id = 4;
        type = "stat";
        title = "Failing Hosts (Fetch/Eval/Build/Deploy)";
        datasource = promDs;
        gridPos = {
          x = 18;
          y = 0;
          w = 6;
          h = 4;
        };
        targets = [
          {
            refId = "A";
            expr = ''count((max by (host) (comin_last_fetch_failed{role=~"$role", host=~"$host"}) == 1) or (comin_last_eval_failed{role=~"$role", host=~"$host"} == 1) or (comin_last_build_failed{role=~"$role", host=~"$host"} == 1) or (comin_last_deployment_failed{role=~"$role", host=~"$host"} == 1)) or vector(0)'';
            instant = true;
          }
        ];
        fieldConfig.defaults = {
          noValue = "0";
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "red";
                value = 1;
              }
            ];
          };
        };
      }
      {
        id = 5;
        type = "table";
        title = "GitOps Status by Host";
        datasource = promDs;
        gridPos = {
          x = 0;
          y = 4;
          w = 24;
          h = 8;
        };
        targets = [
          {
            refId = "A";
            expr = ''max by (host, commit_id, status) (comin_deployment_info{role=~"$role", host=~"$host"})'';
            instant = true;
            format = "table";
          }
          {
            refId = "B";
            expr = ''max by (host) (comin_need_to_reboot{role=~"$role", host=~"$host"})'';
            instant = true;
            format = "table";
          }
          {
            refId = "C";
            expr = ''max by (host) (comin_is_suspended{role=~"$role", host=~"$host"})'';
            instant = true;
            format = "table";
          }
          {
            refId = "D";
            expr = ''max by (host) (comin_last_fetch_failed{role=~"$role", host=~"$host"})'';
            instant = true;
            format = "table";
          }
          {
            refId = "E";
            expr = ''max by (host) (comin_last_eval_failed{role=~"$role", host=~"$host"})'';
            instant = true;
            format = "table";
          }
          {
            refId = "F";
            expr = ''max by (host) (comin_last_build_failed{role=~"$role", host=~"$host"})'';
            instant = true;
            format = "table";
          }
          {
            refId = "G";
            expr = ''max by (host) (comin_last_deployment_failed{role=~"$role", host=~"$host"})'';
            instant = true;
            format = "table";
          }
        ];
        transformations = [
          {
            id = "merge";
            options = { };
          }
          {
            id = "organize";
            options = {
              excludeByName = {
                Time = true;
                "Value #A" = true;
              };
              indexByName = {
                host = 0;
                commit_id = 1;
                status = 2;
                "Value #B" = 3;
                "Value #C" = 4;
                "Value #D" = 5;
                "Value #E" = 6;
                "Value #F" = 7;
                "Value #G" = 8;
              };
              renameByName = {
                host = "Host";
                commit_id = "Commit";
                status = "Last Status";
                "Value #B" = "Reboot Needed";
                "Value #C" = "Suspended";
                "Value #D" = "Fetch Fail";
                "Value #E" = "Eval Fail";
                "Value #F" = "Build Fail";
                "Value #G" = "Deploy Fail";
              };
            };
          }
        ];
        options = {
          cellHeight = "sm";
          showHeader = true;
        };
        fieldConfig = {
          defaults = {
            custom.filterable = true;
            links = [
              {
                title = "Inspect comin.service logs";
                url = "/d/fleet-logs?var-host=\${__data.fields.Host}&var-unit=comin.service&\${__url_time_range}";
              }
              {
                title = "Send to Remote Copilot (Oracle)";
                url = "/triage?host=\${__data.fields.Host}&unit=comin.service&from=\${__from}&to=\${__to}&target=remote";
                targetBlank = true;
              }
              {
                title = "Send to Local Oracle";
                url = "/triage?host=\${__data.fields.Host}&unit=comin.service&from=\${__from}&to=\${__to}&target=local";
                targetBlank = true;
              }
            ];
          };
          overrides = [
            {
              matcher = {
                id = "byRegexp";
                options = "^(Reboot Needed|Suspended|Fetch Fail|Eval Fail|Build Fail|Deploy Fail)$";
              };
              properties = [
                {
                  id = "mappings";
                  value = [
                    {
                      type = "value";
                      options = {
                        "0" = {
                          text = "OK";
                          color = "green";
                        };
                        "1" = {
                          text = "YES";
                          color = "red";
                        };
                      };
                    }
                  ];
                }
                {
                  id = "custom.cellOptions";
                  value = {
                    type = "color-text";
                  };
                }
              ];
            }
          ];
        };
      }
      {
        id = 6;
        type = "timeseries";
        title = "Git Fetch Rate by Host & Status";
        datasource = promDs;
        gridPos = {
          x = 0;
          y = 12;
          w = 12;
          h = 7;
        };
        targets = [
          {
            refId = "A";
            expr = ''sum by (host, status) (rate(comin_fetch_count{role=~"$role", host=~"$host"}[15m]))'';
            legendFormat = "{{host}} ({{status}})";
          }
        ];
        fieldConfig.defaults = {
          unit = "ops";
          min = 0;
        };
      }
      {
        id = 7;
        type = "timeseries";
        title = "Reboot Pending & Stage Failures Over Time";
        datasource = promDs;
        gridPos = {
          x = 12;
          y = 12;
          w = 12;
          h = 7;
        };
        targets = [
          {
            refId = "A";
            expr = ''comin_need_to_reboot{role=~"$role", host=~"$host"}'';
            legendFormat = "{{host}} reboot";
          }
          {
            refId = "B";
            expr = ''comin_last_eval_failed{role=~"$role", host=~"$host"}'';
            legendFormat = "{{host}} eval-fail";
          }
          {
            refId = "C";
            expr = ''comin_last_build_failed{role=~"$role", host=~"$host"}'';
            legendFormat = "{{host}} build-fail";
          }
          {
            refId = "D";
            expr = ''comin_last_deployment_failed{role=~"$role", host=~"$host"}'';
            legendFormat = "{{host}} deploy-fail";
          }
        ];
        fieldConfig.defaults = {
          min = 0;
          max = 1;
          custom = {
            drawStyle = "line";
            lineInterpolation = "stepAfter";
            fillOpacity = 20;
          };
        };
      }
      {
        id = 8;
        type = "logs";
        title = "Comin & GitOps Logs (Switch / Reboot Queue / Failures)";
        datasource = lokiDs;
        gridPos = {
          x = 0;
          y = 19;
          w = 24;
          h = 10;
        };
        targets = [
          {
            refId = "A";
            expr = ''{job="systemd-journal", role=~"$role", host=~"$host", syslog_identifier=~"comin|comin-gitops"}'';
          }
        ];
        options = {
          showTime = true;
          showLabels = true;
          wrapLogMessage = true;
          enableLogDetails = true;
          sortOrder = "Descending";
        };
      }
    ];
  };

  dashboardsDir = pkgs.runCommand "fleet-grafana-dashboards" { } ''
    mkdir -p $out
    cp ${pkgs.writeText "fleet-overview.json" (builtins.toJSON fleetOverviewDashboard)} $out/fleet-overview.json
    cp ${pkgs.writeText "fleet-logs.json" (builtins.toJSON fleetLogsDashboard)} $out/fleet-logs.json
    cp ${pkgs.writeText "esphome-logs.json" (builtins.toJSON esphomeLogsDashboard)} $out/esphome-logs.json
    cp ${pkgs.writeText "failed-units.json" (builtins.toJSON failedUnitsDashboard)} $out/failed-units.json
    cp ${pkgs.writeText "comin-gitops.json" (builtins.toJSON cominGitopsDashboard)} $out/comin-gitops.json
  '';
in
{
  services.grafana.provision.dashboards.settings.providers = [
    {
      name = "Fleet";
      folder = "Fleet";
      options.path = dashboardsDir;
      updateIntervalSeconds = 60 * 60 * 24;
      disableDeletion = true;
    }
  ];
}
