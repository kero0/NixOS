{ lib, ... }:
let
  directory = "/storage/Shares/Syncthing";
in
{
  services.syncthing.settings.gui.insecureSkipHostcheck = true;
  services.syncthing.settings.folders = {
    Org.path = lib.mkForce "${directory}/Org";
    Documents.path = lib.mkForce "${directory}/Documents";
  };
}
