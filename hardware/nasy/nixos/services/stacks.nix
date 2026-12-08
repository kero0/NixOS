{
  config,
  lib,
  pkgs,
  configdir,
  sharesdir,
  mainaddr,
  genericServiceUser,
  ...
}:
let
  src = "${sharesdir}/Stacks/stacks/Nasy/";
  dest = "/etc/containers/systemd/stacks";
  env = {
    CONFIGDIR = lib.removeSuffix "/" configdir;
    SHARESDIR = lib.removeSuffix "/" sharesdir;
    MAINADDR = mainaddr;
    PUID = toString genericServiceUser.uid;
    PGID = toString genericServiceUser.gid;
    TZ = config.time.timeZone;
  };
  envFile = pkgs.writeText "podlet-link.env" (
    lib.concatStrings (lib.mapAttrsToList (k: v: "${k}=${v}\n") env)
  );
  podlet-link =
    pkgs.writers.writePython3Bin "podlet-link"
      {
        libraries = [ pkgs.python3Packages.pyyaml ];
        flakeIgnore = [ "E501" ];
      }
      (
        builtins.replaceStrings
          [ "@src@" "@dest@" "@env@" "@systemctl@" "@podlet@" "@yq@" ]
          [
            src
            dest
            "${envFile}"
            "${pkgs.systemd}/bin/systemctl"
            "${pkgs.podlet}/bin/podlet"
            "${pkgs.yq-go}/bin/yq"
          ]
          (builtins.readFile ./podlet-link.py)
      );
in
{
  systemd.tmpfiles.rules = [ "d ${dest} 0755 root root -" ];
  environment.systemPackages = [
    pkgs.podlet
    podlet-link
  ];

  systemd.services.podlet-link = {
    description = "Convert compose stacks to quadlets and start them";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    unitConfig.RequiresMountsFor = src;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${podlet-link}/bin/podlet-link --no-block";
    };
  };
}
