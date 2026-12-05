{ config, ... }:
let
  # same client id in the initrd and after, so both get one lease and one name
  ether = {
    matchConfig.Type = "ether";
    networkConfig.DHCP = "yes";
    dhcpV4Config = {
      ClientIdentifier = "mac";
      Hostname = config.networking.hostName;
    };
  };
in
{
  time.timeZone = "America/Detroit";
  boot = {
    loader.systemd-boot.enable = true;
    # turn the panel off, it's always open on a shelf
    kernelParams = [ "consoleblank=60" ];
  };

  # A3000 mobile, compute only
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware = {
    enableRedistributableFirmware = true;
    graphics.enable = true;
    nvidia = {
      open = true;
      nvidiaPersistenced = true;
      powerManagement.enable = false;
    };
    nvidia-container-toolkit.enable = true;
  };

  networking = {
    useNetworkd = true;
    useDHCP = false;
  };
  # it's a server now
  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
  };
  systemd = {
    network = {
      networks."10-ether" = ether;
      # the dock's port is usually unplugged
      wait-online.anyInterface = true;
    };
    sleep.settings.Sleep = {
      AllowSuspend = "no";
      AllowHibernation = "no";
      AllowHybridSleep = "no";
      AllowSuspendThenHibernate = "no";
    };
    # always on the charger, dell only honours the threshold in custom mode
    tmpfiles.rules = [
      "w /sys/class/power_supply/BAT0/charge_types - - - - Custom"
      "w /sys/class/power_supply/BAT0/charge_control_end_threshold - - - - 80"
    ];
  };

  # unlock from the console or `ssh oracle-unlock`
  boot.initrd = {
    # the laptop's own port, and the dock's
    availableKernelModules = [
      "e1000e"
      "r8152"
    ];
    systemd.network = {
      enable = true;
      networks."10-ether" = ether;
    };
    network = {
      enable = true;
      ssh = {
        enable = true;
        port = 2222;
        # not the real host key, the initrd sits unencrypted on the ESP
        hostKeys = [ "/etc/secrets/initrd/ssh_host_ed25519_key" ];
        authorizedKeys = config.users.users.${config.my.user.username}.openssh.authorizedKeys.keys;
        authorizedKeyFiles = [ ./work-keys ];
      };
    };
  };
}
