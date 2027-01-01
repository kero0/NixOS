{
  config,
  lib,
  pkgs,
  myuser,
  ...
}:
{
  environment.systemPackages = [
    pkgs.sops
  ];
  sops = {
    defaultSopsFile = ./secrets.yaml;
    age = {
      keyFile = "/var/lib/sops-nix/key.txt";
      sshKeyPaths = [ ];
    };
    gnupg.sshKeyPaths = [ ];
    secrets = {
      audio-relay-password = {
        sopsFile = ./audio-relay.yaml;
        owner = myuser;
      };
      nix-conf = {
        mode = "0440";
        group = if pkgs.stdenv.hostPlatform.isDarwin then "admin" else "wheel";
      };
      ssh-config-private.owner = myuser;
    };
  };
  my.audioRelay.passwordFile = lib.mkDefault config.sops.secrets.audio-relay-password.path;
}
