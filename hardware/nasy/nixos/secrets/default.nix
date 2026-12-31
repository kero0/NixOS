{ lib, ... }:
let
  names = [
    "bambuddy-env"
    "calendar-display"
    "dns-pass"
    "ics-merger"
    "kavita-oidc-client-id"
    "kavita-oidc-client-secret"
    "lldap-env"
    "mealie-env"
    "ntfy-default-pass"
    "open-webui-env"
    "pocket-id-env"
    "storyteller-oidc-client-id"
    "storyteller-oidc-client-secret"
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
