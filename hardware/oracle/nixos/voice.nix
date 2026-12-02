{ lib, pkgs, ... }:
let
  net = import ../networks.nix;
  speechPort = 8014;
  speech-api = pkgs.writeShellScriptBin "speech-api" "exec ${
    pkgs.python3.withPackages (ps: [
      ps.starlette
      ps.uvicorn
      ps.wyoming
      ps.python-multipart
    ])
  }/bin/python3 -I ${../agent/speech_api.py}";
  stt = 10300;
  tts = 10200;
  wake = 10400;

  # models are downloaded already, after that they never leave the lan
  offline = {
    IPAddressAllow = [
      "localhost"
      "10.5.0.0/16"
      # mdns, so hass finds them
      "224.0.0.251"
      "ff02::fb"
    ];
    IPAddressDeny = [ "any" ];
    # the nix daemon builds outside any unit's policy, dbus can start
    # things, and the btrfs top level is every file again
    InaccessiblePaths = [
      "-/nix/var/nix/daemon-socket"
      "-/run/dbus/system_bus_socket"
      "-/run/btrfs-root"
    ];
  };
in
{
  # home assistant's voice pipeline, on the cpu so llama.cpp keeps the gpu
  services.wyoming = {
    faster-whisper.servers.assist = {
      enable = true;
      uri = "tcp://0.0.0.0:${toString stt}";
      language = "en";
      model = "distil-small.en";
      device = "cpu";
    };
    # wake word on oracle for satellites that stream audio (esphome, wyoming-satellite)
    openwakeword = {
      enable = true;
      uri = "tcp://0.0.0.0:${toString wake}";
    };
    piper.servers.assist = {
      enable = true;
      uri = "tcp://0.0.0.0:${toString tts}";
      voice = "en_US-lessac-medium";
    };
  };

  # lan only, hass finds them over zeroconf
  networking.firewall.interfaces.enp0s31f6 = {
    allowedTCPPorts = [
      stt
      tts
      wake
      speechPort
    ];
    allowedUDPPorts = [ 5353 ];
  };

  systemd.services = {
    # whisper and llama.cpp both want all 8 cores, voice should win
    wyoming-faster-whisper-assist = {
      serviceConfig = offline // {
        CPUWeight = lib.mkForce 500;
      };
      # its hf cache sat in its private /tmp, so every restart went to
      # huggingface again
      environment = {
        HF_HOME = lib.mkForce "/var/lib/wyoming/faster-whisper/hf";
        HF_HUB_OFFLINE = "1";
      };
    };
    wyoming-piper-assist.serviceConfig = offline;
    # openai-style /v1/audio on top of the same whisper and piper, for open webui
    speech-api = {
      description = "OpenAI-style speech api over wyoming";
      wantedBy = [ "multi-user.target" ];
      after = [
        "wyoming-faster-whisper-assist.service"
        "wyoming-piper-assist.service"
      ];
      environment = {
        HOST = "0.0.0.0";
        PORT = toString speechPort;
        FFMPEG = "${pkgs.ffmpeg-headless}/bin/ffmpeg";
      };
      serviceConfig = offline // {
        # phone apps can talk to it over the vpn
        IPAddressAllow = offline.IPAddressAllow ++ net.vpn;
        ExecStart = "${speech-api}/bin/speech-api";
        DynamicUser = true;
        LoadCredential = "api-key:/etc/secrets/llama-api-key";
        Restart = "on-failure";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        LockPersonality = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [ "@system-service" ];
        MemoryMax = "1G";
      };
    };
    wyoming-openwakeword.serviceConfig = offline;
  };
}
