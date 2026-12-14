{
  config,
  lib,
  ...
}:
let
  inherit (lib)
    mkDefault
    mkEnableOption
    mkIf
    mkOption
    types
    ;
  cfg = config.my.home.desktop;
in
{
  options.my.home.desktop = {
    enable = mkEnableOption "Common desktop/workstation home-manager preset";
    gui.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable Linux Wayland/Hyprland GUI stack when desktop preset is active";
    };
  };

  config = mkIf cfg.enable {
    my.home = mkDefault {
      agent = {
        enable = true;
        host = "pop-os";
        hostUser = "kirolsbakheat";
      };
      atuin.enable = true;
      bat.enable = true;
      bitwarden.enable = true;
      bottom.enable = true;
      browser.enable = true;
      curl.enable = true;
      editors.enable = true;
      gh.enable = true;
      git = {
        enable = true;
        userName = "kero0";
      };
      gpg.enable = true;
      media.enable = true;
      nix-index.enable = true;
      pass.enable = true;
      school.enable = true;
      ssh.enable = true;
      tealdeer.enable = true;
      theme.enable = true;
      zellij.enable = true;
      zoxide.enable = true;

      email = {
        enable = true;
        davmail.enable = true;
        mainAddress = "kbakheat@gmail.com";
      };
      shell = {
        alias.enable = true;
        bash.enable = true;
        kitty.enable = true;
        readline.enable = true;
        starship.enable = true;
        tools.enable = true;
        zsh.enable = true;
      };
    };
  };
}
