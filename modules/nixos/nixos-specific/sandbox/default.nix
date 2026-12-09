{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.sandbox;

  settings = pkgs.writeText "sandbox-settings.json" (
    builtins.toJSON {
      vpnRun = lib.getExe' config.my.vpn.package "vpn-run";
      steamRun = lib.getExe pkgs.steam-run;
      xwaylandSatellite = lib.getExe pkgs.xwayland-satellite;
      freshProc = true;
    }
  );

  mkSandbox =
    settingsFile:
    pkgs.writers.writePython3Bin "sandbox" { flakeIgnore = [ "E501" ]; } (
      builtins.replaceStrings
        [ "@settings@" "@bwrap@" "@cat@" ]
        [
          "${settingsFile}"
          (lib.getExe pkgs.bubblewrap)
          "${pkgs.coreutils}/bin/cat"
        ]
        (builtins.readFile ./sandbox.py)
    );
  sandbox = pkgs.symlinkJoin {
    name = "sandbox";
    paths = [
      (mkSandbox settings)
      (pkgs.man-pages.fromFiles { "sandbox.1" = ./sandbox.1.md; })
    ];
    passthru.withConfig = mkSandbox;
    meta.mainProgram = "sandbox";
  };
in
{
  options.my.sandbox.enable = lib.mkEnableOption ''
    sandbox, for programs that only see their own home (things like itch.io
    games). Sandboxes are made with sandbox create, see sandbox(1)
  '';

  config = lib.mkIf cfg.enable {
    environment = {
      systemPackages = [ sandbox ];
      localBinInPath = true;
    };
  };
}
