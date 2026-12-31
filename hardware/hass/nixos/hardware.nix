{ pkgs, ... }:
{
  time.timeZone = "America/Detroit";
  boot = {
    kernelPackages = pkgs.linuxKernel.packages.linux_xanmod;
    loader.systemd-boot.enable = true;
  };
  networking.networkmanager = {
    enable = true;
    insertNameservers = [ "10.5.10.1" ];
  };
}
