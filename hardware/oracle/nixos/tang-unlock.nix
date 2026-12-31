{
  my.tangZfsUnlock.enable = true;

  # Query the LAN router directly in initrd so oracle can resolve tang.localdomain
  # even when hass (DHCP primary DNS) is down after a power outage.
  boot.initrd.systemd.network.networks."10-ether" = {
    networkConfig.DNS = [ "10.5.10.1" ];
    dhcpV4Config.UseDNS = false;
    ipv6AcceptRAConfig.UseDNS = false;
  };
}
