{
  lib,
  config,
  mkTraefikLabels,
  containerImages,
  ...
}:
let
  inherit (config.virtualisation.quadlet) containers;
in
{
  virtualisation.quadlet = {
    containers.whoami.containerConfig = {
      image = containerImages.whoami;
      labels =
        mkTraefikLabels {
          subdomain = "whoami";
          public = true;
        }
        // {
          "traefik.http.services.whoami.loadbalancer.server.port" = "80";
          "traefik.http.routers.whoami.middlewares" = lib.mkIf (containers ? tinyauth) "tinyauth";
        };
    };
  };
}
