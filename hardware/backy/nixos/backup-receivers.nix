{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) filterAttrs mapAttrs' nameValuePair;
  inherit (builtins) attrNames map;
  hosts = filterAttrs (
    name: host: name != "backy" && host.config.my.zfsBackup.enable
  ) inputs.self.nixosConfigurations;
  user = name: "${name}-backup";
  dataset = name: "storage/backups/${name}";
  templateName = host: template: "${host}--${template}";
  retention =
    settings:
    lib.filterAttrs (
      name: value:
      builtins.elem name [
        "frequently"
        "hourly"
        "daily"
        "weekly"
        "monthly"
        "yearly"
      ]
      && value != null
    ) settings;
  receiverServices = map (name: "${user name}-dataset.service") (attrNames hosts);
  sanoidPermissions =
    action: name:
    lib.escapeShellArgs [
      "-+/run/booted-system/sw/bin/zfs"
      action
      "sanoid"
      "snapshot,mount,destroy"
      (dataset name)
    ];
in
{
  users.users = mapAttrs' (
    name: host:
    nameValuePair (user name) {
      isSystemUser = true;
      group = user name;
      shell = pkgs.bash;
      openssh.authorizedKeys.keys = [ host.config.my.zfsBackup.publicKey ];
    }
  ) hosts;
  users.groups = mapAttrs' (name: _: nameValuePair (user name) { }) hosts;
  services.openssh.settings.AllowUsers = map user <| attrNames hosts;
  systemd.services =
    mapAttrs' (
      name: _:
      nameValuePair "${user name}-dataset" {
        description = "Prepare the ${name} backup receiver";
        wantedBy = [ "multi-user.target" ];
        after = [ "zfs.target" ];
        path = [ config.boot.zfs.package ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          zfs list ${dataset name} >/dev/null 2>&1 ||
            zfs create -o canmount=off -o mountpoint=none ${dataset name}
          zfs allow -u ${user name} create,receive,mount,hold,release,userprop ${dataset name}
        '';
      }
    ) hosts
    // {
      sanoid = {
        requires = receiverServices;
        after = receiverServices;
        serviceConfig = {
          # Replicated datasets may not exist until the first successful send.
          ExecStartPre = lib.mkForce (map (sanoidPermissions "allow") (attrNames hosts));
          ExecStopPost = lib.mkForce (map (sanoidPermissions "unallow") (attrNames hosts));
        };
      };
    };
  services.sanoid = {
    enable = true;
    templates =
      lib.foldl' lib.recursiveUpdate { }
      <| lib.mapAttrsToList (
        name: host:
        mapAttrs' (
          template: settings: nameValuePair (templateName name template) (retention settings)
        ) host.config.services.sanoid.templates
      ) hosts;
    datasets =
      lib.foldl' lib.recursiveUpdate { }
      <| lib.mapAttrsToList (
        name: host:
        mapAttrs' (
          source: replication:
          let
            settings = host.config.services.sanoid.datasets.${source};
          in
          nameValuePair "${dataset name}/${replication.destination}" (
            retention settings
            // {
              useTemplate =
                map (templateName name)
                <| lib.optional (host.config.services.sanoid.templates ? default) "default" ++ settings.useTemplate;
              inherit (replication) recursive;
              inherit (settings) processChildrenOnly;
              autosnap = false;
              autoprune = true;
            }
          )
        ) host.config.my.zfsBackup.datasets
      ) hosts;
  };
}
