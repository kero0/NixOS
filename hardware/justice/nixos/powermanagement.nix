{ lib, ... }:
{
  boot.kernelParams = [ "mem_sleep_default=s2idle" ];

  services = {
    throttled.enable = false;
    # thermald refuses to run when thinkpad_acpi dytc_lapmode is present.
    thermald.enable = false;

    tlp.settings = lib.mkForce {
      START_CHARGE_THRESH_BAT0 = 40;
      TLP_PROFILE_AC = "BAL";
      TLP_PROFILE_BAT = "BAL";

      CPU_SCALING_GOVERNOR_ON_AC = "powersave";
      CPU_ENERGY_PERF_POLICY_ON_AC = "performance";
      CPU_MAX_PERF_ON_AC = 100;
      CPU_BOOST_ON_AC = 1;
      PLATFORM_PROFILE_ON_AC = "performance";

      CPU_SCALING_GOVERNOR_ON_BAT = "powersave";
      CPU_ENERGY_PERF_POLICY_ON_BAT = "balance_performance";
      CPU_MAX_PERF_ON_BAT = 85;
      CPU_BOOST_ON_BAT = 1;
      PLATFORM_PROFILE_ON_BAT = "balanced";

      CPU_SCALING_GOVERNOR_ON_SAV = "powersave";
      CPU_ENERGY_PERF_POLICY_ON_SAV = "power";
      CPU_MIN_PERF_ON_SAV = 0;
      CPU_MAX_PERF_ON_SAV = 40;
      CPU_BOOST_ON_SAV = 0;
      PLATFORM_PROFILE_ON_SAV = "low-power";
    };

    upower = {
      enable = true;
      criticalPowerAction = "Hibernate";
    };
  };
}
