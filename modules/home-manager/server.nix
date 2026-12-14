{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkDefault mkEnableOption mkIf;
  cfg = config.my.home.server;
in
{
  options.my.home.server.enable = mkEnableOption "Common server/headless home-manager preset";

  config = mkIf cfg.enable {
    my.home = mkDefault {
      atuin.enable = true;
      bat.enable = true;
      bottom.enable = true;
      curl.enable = true;
      email.mainAddress = "kbakheat@gmail.com";
      git = {
        enable = true;
        userName = "kero0";
      };
      zoxide.enable = true;

      shell = {
        alias.enable = true;
        bash.enable = true;
        readline.enable = true;
        starship.enable = true;
        zsh.enable = true;
      };
    };
  };
}
