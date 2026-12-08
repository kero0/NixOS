let
  s = import ../settings.nix;
in
{
  my.services.adguardserver = {
    enable = true;
    bind_hosts = [ s.tailnet.dns ];
  };
  boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;
}
