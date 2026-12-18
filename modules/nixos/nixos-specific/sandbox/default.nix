{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.sandbox;

  archiveBins = with pkgs; [
    unzip
    unrar
    p7zip
    gnutar
    gzip
    bzip2
    xz
    zstd
  ];

  wine = pkgs.wineWow64Packages.stagingFull;

  sandboxWine = pkgs.writeShellScriptBin "sandbox-wine" ''
    set -eu
    target=$1
    shift
    dir=$(dirname -- "$target")
    [ -d "$dir" ] && cd -- "$dir"
    case "$target" in
      *.msi | *.MSI) exec ${wine}/bin/wine msiexec /i "$target" "$@" ;;
      *) exec ${wine}/bin/wine "$target" "$@" ;;
    esac
  '';

  sandboxFileRoller =
    pkgs.runCommand "sandbox-file-roller"
      {
        nativeBuildInputs = [
          pkgs.desktop-file-utils
          pkgs.makeWrapper
        ];
        meta.mainProgram = "file-roller";
      }
      ''
        mkdir -p $out/bin $out/share/applications
        makeWrapper ${pkgs.file-roller}/bin/file-roller $out/bin/file-roller \
          --prefix PATH : ${lib.makeBinPath archiveBins}
        sed -e "s|^Exec=file-roller|Exec=$out/bin/file-roller|" \
            -e "s|^DBusActivatable=true|DBusActivatable=false|" \
            -e "/^TryExec=/d" \
            ${pkgs.file-roller}/share/applications/org.gnome.FileRoller.desktop \
            > $out/share/applications/org.gnome.FileRoller.desktop
        update-desktop-database $out/share/applications
        ln -s ${pkgs.file-roller}/share/icons $out/share/icons
      '';

  sandboxExtract = pkgs.writeShellScriptBin "sandbox-extract" ''
    set -eu
    for target in "$@"; do
      dir=$(dirname -- "$target")
      ${sandboxFileRoller}/bin/file-roller --extract-to="$dir" --extract-here --force "$target"
    done
  '';

  sandboxExec = pkgs.writeShellScriptBin "sandbox-exec" ''
    set -eu
    target=$1
    shift
    dir=$(dirname -- "$target")
    [ -d "$dir" ] && cd -- "$dir"
    if [ -x "$target" ]; then
      exec "$target" "$@"
    else
      exec sh "$target" "$@"
    fi
  '';

  thunarWithPlugins = pkgs.thunar.override {
    thunarPlugins = [ pkgs.thunar-archive-plugin ];
  };

  sandboxFileManager =
    pkgs.runCommand "sandbox-thunar"
      {
        nativeBuildInputs = [ pkgs.makeWrapper ];
        meta.mainProgram = "thunar";
      }
      ''
        mkdir -p $out/bin $out/share/applications
        makeWrapper ${thunarWithPlugins}/bin/thunar $out/bin/thunar \
          --prefix PATH : ${lib.makeBinPath ([ sandboxFileRoller ] ++ archiveBins)} \
          --prefix XDG_DATA_DIRS : ${
            lib.makeSearchPath "share" [
              sandboxFileRoller
              pkgs.shared-mime-info
              pkgs.adwaita-icon-theme
              pkgs.hicolor-icon-theme
            ]
          }
        cp ${thunarWithPlugins}/share/applications/thunar.desktop $out/share/applications/
        ln -s ${thunarWithPlugins}/share/icons $out/share/icons
      '';

  sandboxXdg =
    pkgs.runCommand "sandbox-xdg"
      {
        nativeBuildInputs = [ pkgs.desktop-file-utils ];
      }
      ''
        mkdir -p $out/share/applications $out/etc/xdg

        install_desktop() {
          local src=$1 bin=$2 name=$3
          sed -e "s|^Exec=\([^ ]*/\)\?[^ ]*|Exec=$bin|" \
              -e "s|^DBusActivatable=true|DBusActivatable=false|" \
              -e "/^TryExec=/d" \
              "$src" > "$out/share/applications/$name"
        }

        install_desktop ${sandboxFileManager}/share/applications/thunar.desktop ${sandboxFileManager}/bin/thunar thunar.desktop
        install_desktop ${sandboxFileRoller}/share/applications/org.gnome.FileRoller.desktop ${sandboxFileRoller}/bin/file-roller org.gnome.FileRoller.desktop
        install_desktop ${pkgs.mpv}/share/applications/mpv.desktop ${pkgs.mpv}/bin/mpv mpv.desktop
        install_desktop ${pkgs.feh}/share/applications/feh.desktop ${pkgs.feh}/bin/feh feh.desktop
        install_desktop ${pkgs.zathura}/share/applications/org.pwmt.zathura-pdf-mupdf.desktop ${pkgs.zathura}/bin/zathura org.pwmt.zathura.desktop
        install_desktop ${pkgs.mousepad}/share/applications/org.xfce.mousepad.desktop ${pkgs.mousepad}/bin/mousepad org.xfce.mousepad.desktop

        cat > $out/share/applications/wine.desktop <<EOF
        [Desktop Entry]
        Type=Application
        Name=Wine Windows Program Loader
        Exec=${sandboxWine}/bin/sandbox-wine %f
        MimeType=application/x-ms-dos-executable;application/x-dosexec;application/vnd.microsoft.portable-executable;application/x-msdownload;application/x-msi;
        NoDisplay=true
        EOF

        archive_mimes=$(sed -n 's/^MimeType=//p' "$out/share/applications/org.gnome.FileRoller.desktop")
        cat > $out/share/applications/sandbox-extract.desktop <<EOF
        [Desktop Entry]
        Type=Application
        Name=Extract Archive Here
        Exec=${sandboxExtract}/bin/sandbox-extract %F
        MimeType=$archive_mimes
        NoDisplay=true
        EOF

        {
          echo "[Default Applications]"
          echo "inode/directory=thunar.desktop"
          echo "inode/mount-point=thunar.desktop"
          for desktop in wine.desktop sandbox-extract.desktop mpv.desktop feh.desktop org.pwmt.zathura.desktop org.xfce.mousepad.desktop; do
            mimes=$(sed -n 's/^MimeType=//p' "$out/share/applications/$desktop" | tr ';' '\n')
            for mime in $mimes; do
              [ -n "$mime" ] && echo "$mime=$desktop"
            done
          done
        } > $out/etc/xdg/mimeapps.list

        mkdir -p $out/etc/xdg/Thunar
        cat > $out/etc/xdg/Thunar/uca.xml <<EOF
        <?xml version="1.0" encoding="UTF-8"?>
        <actions>
          <action>
            <icon>utilities-terminal</icon>
            <name>Execute Script</name>
            <unique-id>sandbox-execute-script</unique-id>
            <command>${sandboxExec}/bin/sandbox-exec %f</command>
            <description>Run this script or executable inside the sandbox</description>
            <patterns>*</patterns>
            <text-files/>
            <other-files/>
          </action>
          <action>
            <icon>utilities-terminal</icon>
            <name>Open Terminal Here</name>
            <unique-id>sandbox-open-terminal</unique-id>
            <command>${pkgs.kitty}/bin/kitty --directory %f</command>
            <description>Open a terminal in this folder inside the sandbox</description>
            <patterns>*</patterns>
            <directories/>
          </action>
        </actions>
        EOF

        mkdir -p $out/etc/xdg/xdg-desktop-portal $out/share/dbus-1/services $out/share/xdg-desktop-portal/portals
        cat > $out/etc/xdg/xdg-desktop-portal/portals.conf <<EOF
        [preferred]
        default=gtk
        EOF
        for service in \
          ${pkgs.xdg-desktop-portal}/share/dbus-1/services/org.freedesktop.portal.Desktop.service \
          ${pkgs.xdg-desktop-portal-gtk}/share/dbus-1/services/org.freedesktop.impl.portal.desktop.gtk.service; do
          sed '/^SystemdService=/d' "$service" > "$out/share/dbus-1/services/$(basename "$service")"
        done
        ln -s ${pkgs.xdg-desktop-portal-gtk}/share/xdg-desktop-portal/portals/gtk.portal \
          $out/share/xdg-desktop-portal/portals/gtk.portal

        update-desktop-database $out/share/applications
      '';

  sandboxPackageEnvs = lib.mapAttrs (
    name: packages:
    pkgs.buildEnv {
      name = "sandbox-packages-${name}";
      paths = packages;
    }
  ) cfg.packages;

  settings = pkgs.writeText "sandbox-settings.json" (
    builtins.toJSON {
      vpnRun = lib.getExe' config.my.vpn.package "vpn-run";
      steamRun = lib.getExe pkgs.steam-run;
      xwaylandSatellite = lib.getExe pkgs.xwayland-satellite;
      dbusRunSession = lib.getExe' pkgs.dbus "dbus-run-session";
      nix = lib.getExe config.nix.package;
      freshProc = true;
      gpuLibraryPath = lib.makeLibraryPath [ pkgs.libGL ];
      packages = lib.mapAttrs (_: toString) sandboxPackageEnvs;
      xdgConfigDirs = "${sandboxXdg}/etc/xdg";
      xdgDataDirs = lib.concatStringsSep ":" (
        [
          "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}"
          "${pkgs.gtk3}/share/gsettings-schemas/${pkgs.gtk3.name}"
        ]
        ++ map (p: "${p}/share") [
          sandboxXdg
          pkgs.shared-mime-info
          pkgs.adwaita-icon-theme
          pkgs.hicolor-icon-theme
        ]
      );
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
  options.my.sandbox = {
    enable = lib.mkEnableOption ''
      sandbox, for programs that only see their own home (things like itch.io
      games). Sandboxes are made with sandbox create, see sandbox(1)
    '';
    packages = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.package);
      default = { };
      description = "Extra Nix packages exposed on PATH and XDG_DATA_DIRS inside each named sandbox.";
    };
    fileManagerPackage = lib.mkOption {
      type = lib.types.package;
      default = sandboxFileManager;
      internal = true;
      description = "Wrapped Thunar package shared by sandbox XDG defaults and my.sandbox.fileManagers.";
    };
  };

  config = lib.mkIf cfg.enable {
    programs.nix-ld.libraries = [ pkgs.libGL ];
    environment = {
      systemPackages = [
        sandbox
        wine
        pkgs.winetricks
      ];
      localBinInPath = true;
    };
  };
}
