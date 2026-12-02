{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkEnableOption mkIf mkOption;
  cfg = config.my.services.tailscale;
  routes = cfg.exitNode || cfg.advertiseRoutes != [ ];
in
{
  options.my.services.tailscale = {
    enable = mkEnableOption "tailscale (log in once with sudo tailscale up --reset)";
    exitNode = mkEnableOption "advertising this machine as an exit node (ipv4 only)";
    advertiseRoutes = mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      example = [ "10.5.10.0/24" ];
      description = "IPv4 subnets to route for the tailnet. Each needs approving in the admin console.";
    };
  };
  config = mkIf cfg.enable {
    services.tailscale = {
      enable = true;
      openFirewall = true;
      # servers keep their own dns. the routes are always set, so taking one
      # out here stops advertising it
      extraSetFlags = [
        "--accept-dns=false"
        "--advertise-exit-node=${lib.boolToString cfg.exitNode}"
        "--advertise-routes=${lib.concatStringsSep "," cfg.advertiseRoutes}"
      ];
    };
    # "server" routing features would turn on ipv6 forwarding too, which
    # stops the kernel taking router advertisements
    boot.kernel.sysctl = mkIf routes { "net.ipv4.conf.all.forwarding" = true; };
  };
}
