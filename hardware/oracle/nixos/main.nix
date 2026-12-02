{ config, pkgs, ... }:
{
  security = {
    sudo.wheelNeedsPassword = false;
    protectKernelImage = true;
  };
  # nothing here needs any of these; reinstalls kexec from the usb installer
  boot.kernel.sysctl = {
    "kernel.kptr_restrict" = 2;
    "kernel.dmesg_restrict" = 1;
    "kernel.unprivileged_bpf_disabled" = 1;
    "net.core.bpf_jit_harden" = 2;
    "kernel.yama.ptrace_scope" = 1;
    "kernel.kexec_load_disabled" = 1;
    "kernel.sysrq" = 0;
    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.all.send_redirects" = 0;
  };
  services = {
    journald.settings.Journal.SystemMaxUse = "500M";
    smartd.enable = true;
    fwupd.enable = true;
    btrfs.autoScrub = {
      enable = true;
      interval = "monthly";
      fileSystems = [ "/" ];
    };
  };
  documentation = {
    enable = false;
    doc.enable = false;
    info.enable = false;
    man.enable = false;
    nixos.enable = false;
  };

  # work machines too (github.com/kirolsbakheat.keys)
  users.users.${config.my.user.username} = {
    openssh.authorizedKeys.keyFiles = [ ./work-keys ];
    extraGroups = [ "llama" ];
  };

  virtualisation.podman = {
    enable = true;
    autoPrune.enable = true;
  };

  environment.systemPackages = with pkgs; [
    git
    nvtopPackages.nvidia
    pciutils
    python3Packages.huggingface-hub
  ];
}
