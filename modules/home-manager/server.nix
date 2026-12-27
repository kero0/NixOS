{
  config,
  lib,
  osConfig ? null,
  ...
}:
let
  inherit (lib)
    mkDefault
    mkEnableOption
    mkForce
    mkIf
    mkMerge
    mkOption
    types
    ;
  cfg = config.my.home.server;
in
{
  options.my.home.server = {
    enable = mkEnableOption "Common server/headless home-manager preset";
    minimal = mkOption {
      type = types.bool;
      default = osConfig != null && (osConfig.my.server.minimal or false);
      description = "Use a low-overhead server setup";
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      my.home = mkDefault {
        bat.enable = true;
        bottom.enable = true;
        curl.enable = true;
        email.mainAddress = "kbakheat@gmail.com";
        git = {
          enable = true;
          userName = "kero0";
        };

        shell = {
          alias.enable = true;
          bash.enable = true;
          readline.enable = true;
        };
      };
    }
    (mkIf (!cfg.minimal) {
      my.home = mkDefault {
        atuin.enable = true;
        zoxide.enable = true;

        shell = {
          starship.enable = true;
          zsh.enable = true;
        };
      };
    })
    (mkIf cfg.minimal {
      catppuccin.enable = mkForce false;
      my.home.shell.bash.blesh.enable = mkDefault false;
    })
  ]);
}
