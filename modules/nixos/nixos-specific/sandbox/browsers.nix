{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.my.sandbox.browsers;
  name = entry: "${entry.browser}-${entry.sandbox}";
  names = map name cfg;
  package =
    browser:
    let
      program = lib.attrByPath [
        "home-manager"
        "users"
        config.my.user.username
        "programs"
        browser
      ] { } config;
    in
    if (program.enable or false) && (program.finalPackage or null) != null then
      program.finalPackage
    else
      pkgs.${browser};
in
{
  options.my.sandbox.browsers = mkOption {
    default = [ ];
    description = "Browser launchers for sandboxes made with sandbox create. See sandbox(1).";
    type = types.listOf (
      types.submodule {
        options = {
          sandbox = mkOption {
            type = types.strMatching "[A-Za-z0-9][A-Za-z0-9_-]*";
            description = "The existing sandbox to run the browser in.";
          };
          browser = mkOption {
            type = types.enum [
              "chromium"
              "vivaldi"
            ];
            description = "The browser to wrap.";
          };
        };
      }
    );
  };

  config = {
    assertions = [
      {
        assertion = builtins.length names == builtins.length (lib.unique names);
        message = "my.sandbox.browsers: duplicate browser and sandbox pairs";
      }
    ];
    my.wrappers = builtins.listToAttrs (
      map (entry: {
        name = name entry;
        value = {
          package = package entry.browser;
          inherit (entry) sandbox;
          desktop = true;
        };
      }) cfg
    );
  };
}
