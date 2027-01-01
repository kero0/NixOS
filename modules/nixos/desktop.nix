{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkDefault mkEnableOption mkIf;
  cfg = config.my.desktop;
in
{
  options.my.desktop.enable = mkEnableOption "Common desktop/workstation preset";

  config = mkIf cfg.enable {
    my = mkDefault {
      audioRelay.enable = true;
      fonts.enable = true;
      services.ssh.enable = true;
      user.enable = true;
    };
  };
}
