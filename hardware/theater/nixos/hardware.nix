{ pkgs, ... }:
{
  time.timeZone = "America/Detroit";
  boot = {
    initrd = {
      availableKernelModules = [
        "xhci_pci"
        "vmd"
        "nvme"
        "usb_storage"
        "sd_mod"
      ];
      compressor = "zstd";
      compressorArgs = [
        "-19"
        "-T0"
      ];
    };
    kernelModules = [ "kvm-intel" ];
    kernelPackages = pkgs.linuxKernel.packages.linux_xanmod;
    loader.systemd-boot = {
      enable = true;
      configurationLimit = 3;
    };
  };
  hardware = {
    # BT
    bluetooth.enable = true;
    # CPU
    cpu.intel.updateMicrocode = true;
    # Sensors
    sensor.iio.enable = true;
    enableAllFirmware = true;
    enableRedistributableFirmware = true;
  };
  networking.networkmanager.enable = true;
}
