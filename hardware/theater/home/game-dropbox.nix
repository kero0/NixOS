{
  pkgs,
  config,
  osConfig,
  ...
}:
let
  syncScript = pkgs.writers.writePython3Bin "steam-dropbox-sync" { flakeIgnore = [ "E501" ]; } (
    builtins.readFile ./steam-dropbox-sync.py
  );
  dropboxDir = "${config.home.homeDirectory}/Games/Dropbox";
in
{
  home.packages = [ syncScript ];

  systemd.user = {
    services.steam-dropbox-sync = {
      Unit = {
        Description = "Sync games from ~/Games/Dropbox into Steam";
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${syncScript}/bin/steam-dropbox-sync --dropbox ${dropboxDir}";
        Environment = [
          "PATH=${
            pkgs.lib.makeBinPath [
              pkgs.procps
              pkgs.systemd
              pkgs.libnotify
              osConfig.programs.steam.package
            ]
          }"
        ];
      };
    };

    paths.steam-dropbox-sync = {
      Unit = {
        Description = "Watch ~/Games/Dropbox for newly copied games";
      };
      Path = {
        PathChanged = dropboxDir;
        MakeDirectory = true;
      };
      Install = {
        WantedBy = [ "default.target" ];
      };
    };

    timers.steam-dropbox-sync = {
      Unit = {
        Description = "Retry deferred Steam Game Dropbox syncs";
      };
      Timer = {
        OnBootSec = "1m";
        OnUnitActiveSec = "2m";
        Unit = "steam-dropbox-sync.service";
      };
      Install = {
        WantedBy = [ "timers.target" ];
      };
    };
  };
}
