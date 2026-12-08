{ mainaddr, ... }:
let
  port = 6167;
  subdomain = "matrix";
  home = "(ClientIP(`10.0.0.0/8`) || ClientIP(`100.64.0.0/10`) || ClientIP(`fc00::/7`))";
  router = rule: {
    inherit rule;
    service = "matrix";
    entryPoints = [
      "http"
      "https"
    ];
    tls = { };
  };
in
{
  services.matrix-tuwunel = {
    enable = true;
    settings.global = {
      server_name = mainaddr;
      address = [ "127.0.0.1" ];
      port = [ port ];
      allow_federation = false;
      trusted_servers = [ ];
      allow_registration = false;
      allow_encryption = true;
      url_preview_domain_contains_allowlist = [ ];
      url_preview_domain_explicit_allowlist = [ ];
      url_preview_url_contains_allowlist = [ ];
      max_request_size = 26214400;
      well_known.client = "https://${subdomain}.${mainaddr}";
    };
  };

  services.traefik.dynamicConfigOptions.http = {
    routers = {
      matrix = router "Host(`${subdomain}.${mainaddr}`) && ${home}";
      matrix-well-known = router "Host(`${mainaddr}`) && PathPrefix(`/.well-known/matrix`) && ${home}";
    };
    services.matrix.loadBalancer.servers = [ { url = "http://127.0.0.1:${toString port}"; } ];
  };
}
