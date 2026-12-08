{ lib, ... }:
let
  names = [
    "calendar-display"
    "dns-pass"
    "ics-merger"
    "lldap-env"
    "mealie-env"
    "ntfy-default-pass"
    "open-webui-env"
    "pocket-id-env"
    "tinyauth-env"
    "vpn-pass"
    "warracker-env"
  ];
in
{
  sops = {
    defaultSopsFile = ./secrets.yaml;
    age = {
      keyFile = "/var/lib/sops-nix/key.txt";
      sshKeyPaths = [ ];
    };
    gnupg.sshKeyPaths = [ ];
    secrets = lib.genAttrs names (_: { });
  };
}
