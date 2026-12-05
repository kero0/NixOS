{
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
      nix-conf = {
        mode = "0440";
        group = if pkgs.stdenv.hostPlatform.isDarwin then "admin" else "wheel";
      };
      ssh-config-private.owner = myuser;
    };
  };
}
