{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.my.services.tailscale;
in
{
  options.my.services.tailscale = {
    enable = mkEnableOption "tailscale (log in once with sudo tailscale up --accept-dns=false)";
    exitNode = mkEnableOption "advertising this machine as an exit node (ipv4 only)";
  };
  config = mkIf cfg.enable {
    services.tailscale = {
      enable = true;
      openFirewall = true;
      # servers keep their own dns
      extraSetFlags = [ "--accept-dns=false" ] ++ lib.optional cfg.exitNode "--advertise-exit-node";
    };
    # "server" routing features would turn on ipv6 forwarding too, which
    # stops the kernel taking router advertisements
    boot.kernel.sysctl = mkIf cfg.exitNode { "net.ipv4.conf.all.forwarding" = true; };
  };
}
