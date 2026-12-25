{ lib, ... }:
let
  s = import ../settings.nix;
in
{
  my.services.adguardserver = {
    enable = true;
    bind_hosts = [ s.tailnet.dns ];
    lan-tld = "adelie-wrasse.ts.net";
  };
  services.adguardhome.settings = {
    dns = {
      upstream_dns = lib.mkForce [
        "103.86.96.100"
        "103.86.99.100"
        "[/adelie-wrasse.ts.net/]100.100.100.100"
      ];
      bootstrap_dns = lib.mkForce [
        "103.86.96.100"
        "103.86.99.100"
      ];
      fallback_dns = lib.mkForce [ ];
    };
  };
  boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;
}
