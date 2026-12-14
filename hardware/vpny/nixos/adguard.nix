{ lib, ... }:
let
  s = import ../settings.nix;
in
{
  my.services.adguardserver = {
    enable = true;
    bind_hosts = [ s.tailnet.dns ];
  };
  services.adguardhome.settings.dns = {
    upstream_dns = lib.mkForce [
      "103.86.96.100"
      "103.86.99.100"
      "[/localdomain/]100.110.55.115"
    ];
    bootstrap_dns = lib.mkForce [
      "103.86.96.100"
      "103.86.99.100"
    ];
    fallback_dns = lib.mkForce [ ];
  };
  boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;
}
