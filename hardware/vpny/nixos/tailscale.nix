{
  my.services.tailscale = {
    enable = true;
    exitNode = true;
  };
  services.tailscale.extraUpFlags = [
    "--advertise-tags=tag:exit"
  ];
}
