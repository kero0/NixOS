{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.my.sandbox.fileManagers;
in
{
  options.my.sandbox.fileManagers = mkOption {
    default = [ ];
    description = "File manager launchers (Thunar with archive extraction) for sandboxes made with sandbox create. See sandbox(1).";
    type = types.listOf (types.strMatching "[A-Za-z0-9][A-Za-z0-9_-]*");
  };

  config = {
    assertions = [
      {
        assertion = builtins.length cfg == builtins.length (lib.unique cfg);
        message = "my.sandbox.fileManagers: duplicate sandbox names";
      }
    ];
    my.wrappers = builtins.listToAttrs (
      map (sandbox: {
        name = "files-${sandbox}";
        value = {
          package = config.my.sandbox.fileManagerPackage;
          inherit sandbox;
          desktop = true;
        };
      }) cfg
    );
  };
}
