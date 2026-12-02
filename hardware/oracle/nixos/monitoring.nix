{ lib, ... }:
let
  nasy = "10.5.10.147";
  ports = [
    9100
    9835
  ];
  # only nasy's prometheus, in the firewall and in the unit. ipv4 only, the
  # exporters' firewallFilter goes through ip46tables and -s breaks ip6tables
  rule =
    op: port:
    "iptables -${op} nixos-fw -i enp0s31f6 -p tcp -s ${nasy} --dport ${toString port} -j nixos-fw-accept";
  scrapers = {
    IPAddressAllow = [
      "localhost"
      nasy
    ];
    IPAddressDeny = [ "any" ];
  };
in
{
  services.prometheus.exporters = {
    node = {
      enable = true;
      enabledCollectors = [
        "systemd"
        "processes"
      ];
    };
    nvidia-gpu.enable = true;
  };
  networking.firewall = {
    extraCommands = lib.concatMapStringsSep "\n" (rule "A") ports;
    extraStopCommands = lib.concatMapStringsSep "\n" (p: "${rule "D" p} || true") ports;
  };
  systemd.services = {
    prometheus-node-exporter.serviceConfig = scrapers;
    prometheus-nvidia-gpu-exporter.serviceConfig = scrapers // {
      # nvidia-smi needs the gpu nodes
      DeviceAllow = lib.mkForce [
        "/dev/nvidiactl rw"
        "/dev/nvidia0 rw"
      ];
    };
  };
}
