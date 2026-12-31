{
  pkgs,
  lib,
  config,
  ...
}:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.my.home.noctalia;
in
{
  options.my.home.noctalia.enable = mkEnableOption "Enable Noctalia desktop shell";

  config = mkIf cfg.enable {
    home.packages = with pkgs; [
      jq
      util-linux
    ];

    programs.noctalia = {
      enable = true;
      systemd.enable = true;
      checkConfig = true;
    };
  };
}
