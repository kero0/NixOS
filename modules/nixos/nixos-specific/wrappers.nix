{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.my.wrappers;

  notOverlaid = [
    "bash"
    "bashInteractive"
    "bubblewrap"
    "cacert"
    "coreutils"
    "curl"
    "findutils"
    "gawk"
    "getent"
    "git"
    "gnugrep"
    "gnumake"
    "gnused"
    "gnutar"
    "gzip"
    "iproute2"
    "iptables"
    "jq"
    "nftables"
    "nix"
    "openconnect"
    "openssh"
    "passt"
    "perl"
    "python3"
    "stdenv"
    "steam-run"
    "sudo"
    "systemd"
    "tailscale"
    "util-linux"
    "wget"
    "wireguard-tools"
    "xwayland-satellite"
    "xz"
  ];

  launcher =
    name: w:
    let
      inside =
        if w.vpn != null then
          ''
            namespace=/run/netns/vpn-${w.vpn}
            here=$(${pkgs.coreutils}/bin/stat -L -c %i /proc/self/ns/net) || here=
            there=$(${pkgs.coreutils}/bin/stat -L -c %i "$namespace" 2>/dev/null) || there=
            if [ -n "$here" ] && [ "$here" = "$there" ]; then
              exec "$program" ${lib.escapeShellArgs w.args} "$@"
            fi
            exec /run/current-system/sw/bin/vpn-run ${lib.escapeShellArg w.vpn} "$program" ${lib.escapeShellArgs w.args} "$@"
          ''
        else
          ''
            if [ -e /run/sandbox/${lib.escapeShellArg w.sandbox} ]; then
              exec "$program" ${lib.escapeShellArgs w.args} "$@"
            fi
            exec /run/current-system/sw/bin/sandbox run ${lib.escapeShellArg w.sandbox} --exec "$program" ${lib.escapeShellArgs w.args} "$@"
          '';
    in
    pkgs.writeShellScript "${name}-launcher" ''
      program=$1
      shift
      ${inside}
    '';

  label = w: if w.vpn != null then w.vpn else w.sandbox;

  wrap =
    name: w: package:
    let
      programs = lib.getBin package;
      mainProgram = package.meta.mainProgram or (lib.getName package);
      wrapped = pkgs.runCommand "${name}-wrapped" { } ''
        shopt -s nullglob
        programs=(${programs}/bin/*)
        if [ ''${#programs[@]} -eq 0 ]; then
          echo "my.wrappers.${name}: nothing to wrap, ${programs} has no bin/" >&2
          exit 1
        fi
        mkdir -p $out/bin
        rewrite=()
        for program in "''${programs[@]}"; do
          base=$(basename "$program")
          ${
            if w.overlay then
              "target=$base"
            else
              ''
                if [ "$base" = ${lib.escapeShellArg mainProgram} ]; then target=${name}; else target=${name}-$base; fi
              ''
          }
          printf '#!%s\nexec %s %s "$@"\n' ${pkgs.runtimeShell} ${launcher name w} "$program" > $out/bin/$target
          chmod +x $out/bin/$target
          rewrite+=(-e "s|${programs}/bin/$base\b|$out/bin/$target|g" -e "s|${package}/bin/$base\b|$out/bin/$target|g")
          rewrite+=(-e "s|$(readlink -f "$program")\b|$out/bin/$target|g" -e "s|^\(Exec[A-Za-z]*\)=\([^ ]*/\)\?$base\([[:space:]]\|$\)|\1=$out/bin/$target\3|" -e "s|^TryExec=.*||")
        done
        copy() {
          local dir=$1
          [ -d "$dir" ] || return 0
          find -L "$dir" -type f | while read -r file; do
            local relative=''${file#${package}/}
            mkdir -p "$out/$(dirname "$relative")"
            sed "''${rewrite[@]}" -e "s|^DBusActivatable=true|DBusActivatable=false|" "$file" > "$out/$relative"
          done
        }
        ${lib.optionalString (w.overlay || w.desktop) ''
          copy ${package}/share/applications
          ${lib.optionalString (!w.overlay) ''
            for entry in $out/share/applications/*.desktop; do
              sed -i "s|^Name=\(.*\)|Name=\1 (${label w})|" "$entry"
              mv "$entry" "$out/share/applications/${name}-$(basename "$entry")"
            done
          ''}
        ''}
        copy ${package}/share/dbus-1
        copy ${package}/share/systemd
        copy ${package}/lib/systemd
        copy ${package}/etc/xdg/autostart
        for other in ${package}/share/* ${package}/etc/* ${package}/etc/xdg/* ${package}/lib/*; do
          relative=''${other#${package}/}
          case $relative in share/applications | share/dbus-1 | share/systemd | lib/systemd | etc/xdg | etc/xdg/autostart) continue ;; esac
          [ -e "$out/$relative" ] || { mkdir -p "$out/$(dirname "$relative")"; ln -s "$other" "$out/$relative"; }
        done
        for other in ${package}/*; do
          case $(basename "$other") in bin | share | etc | lib) continue ;; esac
          ln -s "$other" $out/
        done
      '';
      outputs = lib.remove "out" (lib.remove "bin" (package.outputs or [ "out" ]));
    in
    wrapped
    // (package.passthru or { })
    // lib.optionalAttrs (package ? version) { inherit (package) version; }
    // lib.optionalAttrs (package ? pname) { inherit (package) pname; }
    // lib.genAttrs outputs (output: package.${output})
    // {
      bin = wrapped;
      out = wrapped;
      unpinned = package;
      override = arguments: wrap name w (package.override arguments);
      overrideAttrs = change: wrap name w (package.overrideAttrs change);
      meta = (package.meta or { }) // {
        outputsToInstall = [ "out" ];
        mainProgram = if w.overlay then mainProgram else name;
      };
    }
    // lib.optionalAttrs (package ? unwrapped) { inherit (package) unwrapped; };

  overlaid = lib.filterAttrs (name: w: w.overlay && !lib.elem name notOverlaid) cfg;
  installed = lib.filterAttrs (_: w: !w.overlay) cfg;
in
{
  options.my.wrappers = mkOption {
    default = { };
    description = ''
      Programs pinned to a vpn namespace (vpn-run) or a sandbox. They refuse to
      start when that namespace or sandbox doesn't exist.
    '';
    type = types.attrsOf (
      types.submodule (
        { name, ... }:
        {
          options = {
            package = mkOption {
              type = types.nullOr types.package;
              default = null;
              description = "What to wrap. With overlay it's pkgs.${name} itself.";
            };
            vpn = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "The vpn namespace to run it in.";
            };
            sandbox = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "The sandbox to run it in.";
            };
            args = mkOption {
              type = types.listOf types.str;
              default = [ ];
              example = [
                "-P"
                "school"
                "--new-instance"
              ];
              description = "Arguments before the caller's.";
            };
            overlay = mkOption {
              type = types.bool;
              default = false;
              description = ''
                Replace pkgs.${name} with the wrapped one, so every module that
                uses it gets it. Otherwise it's installed as ${name}.
              '';
            };
            desktop = mkOption {
              type = types.bool;
              default = false;
              description = "Desktop entries for ${name}, from the package's own (always with overlay).";
            };
          };
        }
      )
    );
  };

  config = lib.mkIf (cfg != { }) {
    assertions = lib.concatLists (
      lib.mapAttrsToList (name: w: [
        {
          assertion = (w.vpn == null) != (w.sandbox == null);
          message = "my.wrappers.${name}: set exactly one of vpn and sandbox";
        }
        {
          assertion = w.overlay -> w.package == null;
          message = "my.wrappers.${name}: with overlay it wraps pkgs.${name}; leave package unset";
        }
        {
          assertion = !w.overlay -> w.package != null;
          message = "my.wrappers.${name}: needs a package";
        }
        {
          assertion = w.overlay -> !lib.elem name notOverlaid;
          message = "my.wrappers.${name}: builds or vpn-netns and sandbox use ${name}, it can't be overlaid";
        }
        {
          assertion = w.vpn != null -> config.my.vpn.enable;
          message = "my.wrappers.${name}: needs my.vpn.enable";
        }
        {
          assertion = w.sandbox != null -> config.my.sandbox.enable;
          message = "my.wrappers.${name}: needs my.sandbox.enable";
        }
      ]) cfg
    );

    nixpkgs.overlays = lib.optional (overlaid != { }) (
      _: prev: lib.mapAttrs (name: w: wrap name w prev.${name}) overlaid
    );

    environment.systemPackages = lib.mapAttrsToList (name: w: wrap name w w.package) installed;
  };
}
