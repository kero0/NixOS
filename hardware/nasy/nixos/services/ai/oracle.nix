{ mainaddr, ... }:
let
  subdomain = "oracle";
  router =
    extra:
    {
      entryPoints = [
        "http"
        "https"
      ];
      tls = { };
    }
    // extra;
  approvals =
    server:
    router {
      rule = "Host(`${subdomain}.${mainaddr}`) && PathPrefix(`/${server}/approval/`) && Method(`POST`)";
      service = "oracle-${server}";
      middlewares = [ "oracle-approvals" ];
      priority = 100;
    };
in
{
  services = {
    prometheus.scrapeConfigs = [
      {
        job_name = "oracle";
        static_configs = [ { targets = [ "oracle.localdomain:9100" ]; } ];
      }
      {
        job_name = "oracle-gpu";
        static_configs = [ { targets = [ "oracle.localdomain:9835" ]; } ];
      }
    ];
    traefik.dynamicConfigOptions.http = {
      routers = {
        oracle = router {
          rule = "Host(`${subdomain}.${mainaddr}`)";
          service = "oracle";
        };
        oracle-approvals-tools = approvals "tools";
        oracle-approvals-net = approvals "net";
      };
      middlewares.oracle-approvals.stripPrefix.prefixes = [
        "/tools"
        "/net"
      ];
      services = {
        oracle.loadBalancer.servers = [ { url = "http://oracle.localdomain:8012"; } ];
        oracle-tools.loadBalancer.servers = [ { url = "http://oracle.localdomain:8020"; } ];
        oracle-net.loadBalancer.servers = [ { url = "http://oracle.localdomain:8021"; } ];
      };
    };
  };
}
