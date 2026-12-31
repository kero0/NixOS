{
  lib,
  config,
  osConfig ? null,
  ...
}:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.my.home.ssh;
in
{
  options.my.home.ssh.enable = mkEnableOption "Enable ssh config";
  config = mkIf cfg.enable {
    xdg.dataFile."ssh-control/.keep" = {
      enable = true;
      text = "";
    };
    programs.ssh = {
      enable = true;
      enableDefaultConfig = false;
      settings = rec {
        # servers
        "*github*" = {
          ControlPersist = "no";
          ControlMaster = "no";
        };
        agent = {
          port = 22;
          hostname = "pop-os.localdomain";
          user = "agent";
        };
        hass = {
          port = 9639;
          hostname = "hass.localdomain";
          user = "kirolsb";
        };
        backy = {
          port = 9639;
          hostname = "209.209.10.60";
          user = "kirolsb";
        };
        hass-bash = hass // {
          RemoteCommand = "bash -l";
          RequestTTY = "force";
        };
        hass-unlock = {
          port = 2222;
          hostname = "hass.localdomain";
          user = "root";
          RemoteCommand = "systemd-tty-ask-password-agent";
          RequestTTY = "force";
          ControlMaster = "no";
        };
        installer = {
          port = 9639;
          hostname = "nixos-installer.localdomain";
          user = "kirolsb";
          StrictHostKeyChecking = "no";
          UserKnownHostsFile = "/dev/null";
        };
        nasy = {
          port = 9639;
          hostname = "nasy.localdomain";
          user = "kirolsb";
        };
        nasy-bash = nasy // {
          RemoteCommand = "bash -l";
          RequestTTY = "force";
        };
        nasy-unlock = nasy // {
          RemoteCommand = "sudo zroot-unlock";
          RequestTTY = "force";
          ControlMaster = "no";
        };
        oracle = {
          port = 9639;
          hostname = "oracle.localdomain";
          user = "kirolsb";
        };
        oracle-unlock = {
          port = 2222;
          hostname = "oracle.localdomain";
          user = "root";
          RemoteCommand = "systemd-tty-ask-password-agent";
          RequestTTY = "force";
          ControlMaster = "no";
        };
        pop = {
          port = 22;
          hostname = "pop-os.localdomain";
          user = "kirolsbakheat";
        };
        tang = {
          port = 9639;
          hostname = "tang.localdomain";
          user = "kirolsb";
        };
        theater = {
          port = 9639;
          hostname = "theater.localdomain";
          user = "kirolsb";
        };
        vpny = {
          port = 9639;
          hostname = "163.192.192.83";
          user = "kirolsb";
        };
        # personal devices
        macbook = {
          port = 22;
          hostname = "mac.localdomain";
          user = "kirolsbakheat";
        };
        justice = {
          port = 9639;
          hostname = "justice.localdomain";
          user = "kirolsb";
        };
        xps = {
          port = 9639;
          hostname = "Kirols-xps9575.localdomain";
          user = "kirolsb";
        };
      };
      includes = [
        "config.d/*"
      ]
      ++ lib.optional (
        osConfig != null && osConfig.sops.secrets or { } ? ssh-config-private
      ) osConfig.sops.secrets.ssh-config-private.path
      ++ lib.optional (
        osConfig == null && config.sops.secrets or { } ? ssh-config-private
      ) config.sops.secrets.ssh-config-private.path;
    };
  };
}
