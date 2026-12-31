{
  nixpkgs,
  self,
  mmodules,
}:
nixpkgs.lib.attrsets.concatMapAttrs (host: config: {
  ${host} =
    (self.images.x86_64-linux-iso.extendModules {
      modules = [
        "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
        {
          boot = {
            kernelPackages = nixpkgs.lib.mkForce config.config.boot.kernelPackages;
            plymouth.enable = nixpkgs.lib.mkForce false;
            kernelParams = [
              "nomodeset"
              "loglevel=7"
            ];
          };
          services.displayManager.gdm.enable =
            nixpkgs.lib.mkForce <| config.config.my.desktop.enable or false;
          isoImage = {
            storeContents = [
              config.config.system.build.toplevel
            ];
            makeEfiBootable = true;
            makeUsbBootable = true;
            squashfsCompression = null;
            compressImage = false;
          };
        }
      ];
    }).config.system.build.isoImage;
}) self.nixosConfigurations

// {
  x86_64-linux-iso =
    let
      myuser = "kirolsb";
      system = "x86_64-linux";
      hostname = "nixos-installer";
    in
    nixpkgs.lib.nixosSystem {
      modules = mmodules {
        inherit hostname myuser system;
        age = false;
      };
    };
  tang =
    (self.nixosConfigurations.tang.extendModules {
      modules = [
        "${nixpkgs}/nixos/modules/installer/sd-card/sd-image-aarch64.nix"
        { boot.supportedFilesystems.zfs = nixpkgs.lib.mkForce false; }
      ];
    }).config.system.build.sdImage;
}
