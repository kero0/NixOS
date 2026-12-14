{
  pkgs,
  lib,
  config,
  ...
}:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.my.home.gh;
in
{
  options.my.home.gh = {
    enable = mkEnableOption "Enable github cli config";
  };
  config = mkIf cfg.enable {
    programs = {
      gh = {
        enable = true;
        extensions = with pkgs; [
          github-copilot-cli
          gh-eco
          gh-poi
          gh-s
        ];
        settings = {
          aliases = { };
          editor = lib.mkIf (config.home.sessionVariables ? EDITOR) config.home.sessionVariables.EDITOR;
          git.protocol = "ssh";
          gitCredentialsHelper = {
            enable = true;
            hosts = [
              "https://github.gatech.edu"
              "https://github.com"
            ];
          };
        };
      };
      gh-dash = {
        enable = true;
        settings = { };
      };
      github-copilot-cli = {
        enable = true;
        enableMcpIntegration = true;
        mutableSettings = true;
        settings = { };
        trustedFolders = [
          "${config.home.homeDirectory}/Projects"
        ];
      };
    };
  };
}
