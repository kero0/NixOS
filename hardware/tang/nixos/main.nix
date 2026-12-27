{
  config,
  lib,
  ...
}:
{
  system.switch.inhibitors.systemd = config.systemd.package.version;
  security = {
    sudo.wheelNeedsPassword = false;
    audit.enable = lib.mkForce false;
    auditd.enable = lib.mkForce false;
  };

  boot.loader.generic-extlinux-compatible.configurationLimit = 3;
  services.journald.settings.Journal.SystemMaxUse = "50M";
  networking.wireless.enable = true;

  programs = {
    zsh.enable = lib.mkForce false;
    nano.enable = false;
    command-not-found.enable = false;
  };
  environment.defaultPackages = lib.mkForce [ ];

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };

  # Preserve space by sacrificing documentation and history
  documentation = {
    enable = false;
    doc.enable = false;
    info.enable = false;
    man.enable = false;
    nixos.enable = false;
  };
}
