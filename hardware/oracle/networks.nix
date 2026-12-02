rec {
  lan = "10.5.0.0/16";

  # vpn clients, from homelab's hardware/vpny/clients. once vpny routes them
  # home (its settings.nix home.routed, after the router knows 10.100.0.0/24)
  # oracle sees these addresses and trusts exactly them
  devices = {
    iphone = "10.100.0.2/32";
  };
  # until then they all arrive as vpny's end of the router link
  routed = false;
  vpn = if routed then builtins.attrValues devices else [ "10.200.0.0/24" ];

  # my devices on the tailnet, by their tailscale ip (tailscale ip -4 on each,
  # or the admin console). only these get in over tailscale0
  tailnet = {
    iphone = "100.86.166.96/32";
    nasy = "100.105.147.126/32";
  };

  # who may use oracle directly: ssh, unlock, the models, speech. the tool
  # servers and wyoming stay lan only, their clients (open webui, the jobs,
  # ha) are all home, and IPAddressAllow works both ways so allowing vpny
  # would give them a host with internet
  trusted = [ lan ] ++ vpn ++ builtins.attrValues tailnet;
}
