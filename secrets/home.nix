{
  config,
  lib,
  pkgs,
  osConfig ? null,
  ...
}:
{
  home.packages = [
    pkgs.sops
  ];
  sops = lib.mkIf (osConfig == null) {
    defaultSopsFile = ./secrets.yaml;
    age = {
      keyFile = "${config.xdg.configHome}/sops/age/keys.txt";
      sshKeyPaths = [ ];
    };
    secrets.ssh-config-private = { };
  };
}
