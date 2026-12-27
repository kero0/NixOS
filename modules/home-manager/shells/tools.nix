{
  pkgs,
  lib,
  config,
  ...
}:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.my.home.shell.tools;
  isLinuxDesktop = pkgs.stdenv.hostPlatform.isLinux && config.my.home.desktop.enable;
in
{
  options.my.home.shell.tools.enable = mkEnableOption "Basic shell tools";
  config = mkIf cfg.enable {
    services = {
      lorri = {
        enable = isLinuxDesktop;
        enableNotifications = true;
      };
    };
    programs = {
      command-not-found.enable = false;
      eza.enable = true;
      feh.enable = isLinuxDesktop;
      jq.enable = true;
      man.enable = true;
      zathura.enable = isLinuxDesktop;

      direnv = {
        enable = true;
        nix-direnv.enable = true;
        config = {
          global = {
            load_dotenv = true;
            strict_env = true;
          };
        };
      };

      fd = {
        enable = true;
        hidden = true;
        extraOptions = [ "--absolute-path" ];
        ignores = [
          ".git/"
          "*.bak"
        ];
      };

      fzf = {
        enable = true;
        enableFishIntegration = true;
        enableZshIntegration = true;
        historyWidget.command = "";
      };

      ripgrep = {
        enable = true;
        arguments = [
          "--smart-case"
          "--hidden"
          "--glob=!.git/*"
        ];
      };
    };
  };
}
