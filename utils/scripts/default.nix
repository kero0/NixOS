{ pkgs, self }:
let
  scripts =
    with pkgs;
    [
      {
        name = "mk-tang-sd";
        runtimeInputs = [
          coreutils
          zstd
        ];
        inheritPath = false;
        runtimeEnv = {
          image =
            let
              inherit (self.images.tang) name outPath;
            in
            "${outPath}/sd-image/${name}";
        };
      }
    ]
    ++ (
      map (
        name:
        let
          hostCfg = self.nixosConfigurations.${name}.config;
          initrdSsh = hostCfg.boot.initrd.network.ssh;
          deployCfg = hostCfg.my.deploy;
          defaultTarget =
            if initrdSsh.enable then
              "-p ${toString initrdSsh.port} root@${name}.localdomain"
            else
              "${lib.concatStringsSep " " deployCfg.sshOpts} ${deployCfg.sshUser}@${deployCfg.hostname} sudo zroot-unlock";
        in
        {
          name = "unlock-${name}";
          runtimeInputs = [
            sops
            openssh
          ];
          runtimeEnv.secret = ../../secrets/${name}.yaml;
          text = ''
            set -euo pipefail
            target=("$@")
            [ ''${#target[@]} -gt 0 ] || target=(${defaultTarget})
            decrypt=(sops decrypt --extract '["unlock-key"]' "$secret")
            if [ -n "''${SOPS_AGE_KEY_FILE:-}" ]; then
              key=$("''${decrypt[@]}")
            elif [ -r "$HOME/.config/sops/age/keys.txt" ]; then
              key=$(SOPS_AGE_KEY_FILE=$HOME/.config/sops/age/keys.txt "''${decrypt[@]}")
            else
              key=$(sudo env SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt "$(command -v sops)" "''${decrypt[@]:1}")
            fi
            printf '%s\n' "$key" | ssh -T -o RemoteCommand=none -o RequestTTY=no "''${target[@]}"
          '';
        }
      )
      <| filter (name: pathExists ../../secrets/${name}.yaml)
      <| attrNames self.images
    )
    ++ (
      map (name: {
        name = "deploy-${name}";
        runtimeInputs = [
          openssh
          nixos-rebuild-ng
        ];
        text =
          let
            deployCfg = self.nixosConfigurations.${name}.config.my.deploy;
            target = "${deployCfg.sshUser}@${deployCfg.hostname}";
          in
          ''
            export NIX_SSHOPTS="${lib.concatStringsSep " " deployCfg.sshOpts}''${NIX_SSHOPTS:+ $NIX_SSHOPTS}"
            exec nixos-rebuild --flake ${self}#${name} --target-host ${target} ${lib.optionalString deployCfg.remoteBuild "--build-host ${target}"} --sudo ${lib.optionalString deployCfg.interactiveSudo "--ask-elevate-password"} switch "$@"
          '';
      })
      <| attrNames self.images
    );
  inherit (builtins)
    filter
    map
    pathExists
    readFile
    ;
  inherit (pkgs) lib writeShellApplication;
  inherit (lib) attrNames;
  fold = pkgs.lib.foldr pkgs.lib.recursiveUpdate { };
in
fold (
  map (app: {
    ${app.name} = writeShellApplication ({ text = app.text or readFile ./${app.name}; } // app);
  }) scripts
)
