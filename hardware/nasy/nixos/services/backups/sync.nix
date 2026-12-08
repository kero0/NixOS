{
  config,
  lib,
  pkgs,
  ...
}:
let
  key = "/var/lib/syncoid/id_ed25519";
in
{
  system.activationScripts.syncoid-key = {
    deps = [ "users" ];
    text = ''
      if [ ! -s ${key} ]; then
        install -d -m 0700 -o ${config.users.users.syncoid.name} -g ${config.users.groups.syncoid.name} ${dirOf key}
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -C "syncoid@nasy" -f ${key}
        chown ${config.users.users.syncoid.name}:${config.users.groups.syncoid.name} ${key} ${key}.pub
        echo "syncoid: made ${key}; put ${key}.pub in hardware/nasy/syncoid.pub (backy authorizes it)"
      fi
    '';
  };
  services.syncoid = {
    enable = true;
    commonArgs = [
      "--no-sync-snap"
      "--recursive"
      "--use-hold"
      "--sshport=9639"
      "--delete-target-snapshots"
    ];
    sshKey = key;
    interval = "*-*-* 3:15:00";
    commands =
      let
        inherit (lib) mkMerge;
        inherit (builtins) map attrNames;
        inherit (config.networking) hostName;
      in
      mkMerge (
        map (name: {
          ${name} = {
            source = name;
            target = "root@209.209.10.60:storage/backups/${
              lib.replaceStrings [ "/" ] [ "__" ] "${hostName}//${name}"
            }";
            sendOptions = "w";
          };
        }) (attrNames config.services.sanoid.datasets)
      );
  };
}
