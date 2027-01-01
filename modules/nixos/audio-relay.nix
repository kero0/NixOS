{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkEnableOption mkOption types;
in
{
  options.my.audioRelay = {
    enable = mkEnableOption "SonoBus audio relay to iPhone/Bluetooth speakers and KDE Connect media controls";

    autoStart = mkOption {
      type = types.bool;
      default = false;
      description = "Whether to start the SonoBus audio relay automatically on login instead of toggling it on demand.";
    };

    group = mkOption {
      type = types.str;
      default = "kero0-speakers";
      description = "SonoBus group name shared by all desktops/laptops and the iPhone.";
    };

    username = mkOption {
      type = types.str;
      default = config.networking.hostName;
      defaultText = lib.literalExpression "config.networking.hostName";
      description = "Display name for this host in the SonoBus group.";
    };

    passwordFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "Optional path to a file containing the SonoBus group password.";
    };

    connectionServer = mkOption {
      type = types.str;
      default = "aoo.sonobus.net:10998";
      description = "SonoBus connection server address and port.";
    };

    sinkName = mkOption {
      type = types.str;
      default = "iphone-bt-relay";
      description = "PipeWire virtual sink node name on Linux.";
    };

    sinkDescription = mkOption {
      type = types.str;
      default = "iPhone Bluetooth Speakers";
      description = "Human-readable PipeWire output device name shown in audio menus.";
    };

    udpPortRange = {
      from = mkOption {
        type = types.port;
        default = 10990;
        description = "Start of UDP port range opened for SonoBus P2P audio.";
      };
      to = mkOption {
        type = types.port;
        default = 11000;
        description = "End of UDP port range opened for SonoBus P2P audio.";
      };
    };

    mediaControls.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable KDE Connect on Linux for receiving play/pause/next/previous from the iPhone via MPRIS.";
    };
  };
}
