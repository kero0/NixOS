{
  config,
  ...
}:
let
  username = config.my.user.username;
  dropboxDir = "/home/${username}/Games/Dropbox";
in
{
  systemd.tmpfiles.rules = [
    "d /home/${username}/Games 0755 ${username} users -"
    "d ${dropboxDir} 0755 ${username} users -"
  ];

  services = {
    samba = {
      enable = true;
      openFirewall = true;
      settings = {
        global = {
          workgroup = "WORKGROUP";
          "server string" = config.networking.hostName;
          "netbios name" = config.networking.hostName;
          security = "user";
          "map to guest" = "never";
          "hosts allow" = "192.168. 10. 172.16. 127. ::1";
          "hosts deny" = "0.0.0.0/0";
          "min protocol" = "SMB2";
          "vfs objects" = "fruit streams_xattr";
          "fruit:metadata" = "stream";
          "fruit:posix_rename" = "yes";
          "fruit:veto_appledouble" = "yes";
          "fruit:delete_empty_adfiles" = "yes";
          "ea support" = "yes";
        };
        GameDropbox = {
          path = dropboxDir;
          comment = "Drop Windows PC game folders here to auto-add to Steam";
          browseable = "yes";
          "read only" = "no";
          writeable = "yes";
          "guest ok" = "no";
          "valid users" = username;
          "force user" = username;
          "force group" = "users";
          "create mask" = "0644";
          "directory mask" = "0755";
        };
      };
    };

    samba-wsdd = {
      enable = true;
      openFirewall = true;
    };

    avahi = {
      enable = true;
      nssmdns4 = true;
      settings.publish = {
        disable-publishing = false;
        disable-user-service-publishing = false;
        publish-addresses = true;
        publish-workstation = true;
      };
      extraServiceFiles.smb = ''
        <?xml version="1.0" standalone='no'?><!--*-nxml-*-->
        <!DOCTYPE service-group SYSTEM "avahi-service.dtd">
        <service-group>
          <name replace-wildcards="yes">%h</name>
          <service>
            <type>_smb._tcp</type>
            <port>445</port>
          </service>
        </service-group>
      '';
    };
  };
}
