{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkIf;
  cfg = config.my.audioRelay;

  audioRelayRunner = pkgs.writeShellApplication {
    name = "audio-relay-sonobus";
    text = ''
      sonobus_bin="/Applications/SonoBus.app/Contents/MacOS/SonoBus"
      if [[ ! -x "$sonobus_bin" ]]; then
        echo "SonoBus.app not found at $sonobus_bin." >&2
        exit 1
      fi

      args=(
        "--group=${cfg.group}"
        "--username=${cfg.username}"
        "--connectionserver=${cfg.connectionServer}"
      )

      ${lib.optionalString (cfg.passwordFile != null) ''
        if [[ -r ${lib.escapeShellArg (toString cfg.passwordFile)} ]]; then
          group_pw="$(<${lib.escapeShellArg (toString cfg.passwordFile)})"
          args+=("--group-password=$group_pw")
        fi
      ''}

      exec "$sonobus_bin" "''${args[@]}" "$@"
    '';
  };
in
{
  config = mkIf cfg.enable {
    homebrew.casks = [
      "sonobus"
      "blackhole-2ch"
    ];

    environment.systemPackages = [
      audioRelayRunner
    ];
  };
}
