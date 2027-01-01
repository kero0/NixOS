{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkDefault mkIf;
  cfg = config.my.audioRelay;

  sonobusSetupXml = pkgs.writeText "sonobus-audio-relay.sonobus" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <PROPERTIES>
      <VALUE name="filterStateXML">
        <SonoBusAoO>
          <PARAM id="defPeerLevel" value="1.0"/>
          <PARAM id="defnetauto" value="2.0"/>
          <PARAM id="defnetbuf" value="0.001"/>
          <PARAM id="defsendqual" value="4.0"/>
          <PARAM id="dry" value="0.0"/>
          <PARAM id="dynamicresampling" value="0.0"/>
          <PARAM id="ingain" value="1.0"/>
          <PARAM id="mastinmute" value="0.0"/>
          <PARAM id="mastrecvmute" value="1.0"/>
          <PARAM id="mastsendmute" value="0.0"/>
          <PARAM id="reconnectlast" value="0.0"/>
          <PARAM id="sendchannels" value="1.0"/>
          <PARAM id="wet" value="1.0"/>
          <ExtraState UseUdpPort="${toString cfg.udpPortRange.from}" reconnServLoss="1"/>
          <InputChannelGroups numChanGroups="1">
            <ChannelGroup gain="1.0" chanstart="0" numchan="2" muted="0" span1="-1.0" span2="1.0"
                          monreverbsend="0.0" inreverbsend="0.0" monitorlev="0.0" mondeststart="0"
                          mondestchans="2" pandeststart="0" pandestchans="2" sendmainmix="1"
                          invertpolarity="0" name="">
              <StereoPanners>
                <Panner pan="0.0"/>
                <Panner pan="0.0"/>
              </StereoPanners>
              <LimiterState enabled="1" threshold="-1.0" ratio="4.0" attack="0.01" release="100.0"
                            makeupgain="0.0" automakeup="1"/>
            </ChannelGroup>
          </InputChannelGroups>
        </SonoBusAoO>
      </VALUE>
      <VALUE name="audioSetup">
        <DEVICESETUP deviceType="JACK" audioOutputDeviceName="JACK" audioInputDeviceName="JACK"
                     audioDeviceRate="48000" audioDeviceBufferSize="256"
                     audioDeviceInChans="11" audioDeviceOutChans="11"/>
      </VALUE>
      <VALUE name="shouldOverrideSampleRate" val="1"/>
      <VALUE name="shouldCheckForNewVersion" val="0"/>
      <VALUE name="allowBluetoothInput" val="0"/>
    </PROPERTIES>
  '';

  audioRelayRunner = pkgs.writeShellApplication {
    name = "audio-relay-sonobus";
    runtimeInputs = [
      pkgs.gawk
      pkgs.gnugrep
      pkgs.pipewire
      pkgs.sonobus
    ];
    text = ''
      args=(
        --headless
        "--group=${cfg.group}"
        "--username=${cfg.username}"
        "--connectionserver=${cfg.connectionServer}"
        "--load-setup=${sonobusSetupXml}"
      )

      ${lib.optionalString (cfg.passwordFile != null) ''
        if [[ -r ${lib.escapeShellArg (toString cfg.passwordFile)} ]]; then
          group_pw="$(<${lib.escapeShellArg (toString cfg.passwordFile)})"
          args+=("--group-password=$group_pw")
        fi
      ''}

      export PIPEWIRE_PROPS=${lib.escapeShellArg ''{ target.object = "${cfg.sinkName}" }''}

      sonobus "''${args[@]}" &
      sonobus_pid=$!

      cleanup() {
        kill "$sonobus_pid" 2>/dev/null || true
      }
      trap cleanup TERM INT

      sink_fl=${lib.escapeShellArg "${cfg.sinkName}:monitor_FL"}
      sink_fr=${lib.escapeShellArg "${cfg.sinkName}:monitor_FR"}

      # Keep the virtual sink linked and any auto-linked mic disconnected (SonoBus re-opens ALSA after --load-setup).
      while kill -0 "$sonobus_pid" 2>/dev/null; do
        if pw-link -i 2>/dev/null | grep -qx 'alsa_capture.sonobus:input_FL' \
          && pw-link -i 2>/dev/null | grep -qx 'alsa_capture.sonobus:input_FR'; then
          if pw-link -o 2>/dev/null | grep -qxF "$sink_fl"; then
            pw-link "$sink_fl" 'alsa_capture.sonobus:input_FL' 2>/dev/null || true
            pw-link "$sink_fr" 'alsa_capture.sonobus:input_FR' 2>/dev/null || true
          fi
          links="$(pw-link -l -I 2>/dev/null || true)"
          while read -r link_id; do
            [[ -n "$link_id" ]] && pw-link -d "$link_id" 2>/dev/null || true
          done < <(
            printf '%s\n' "$links" | awk -v fl="$sink_fl" -v fr="$sink_fr" '
              /^[[:space:]]*[0-9]+[[:space:]]+alsa_capture\.sonobus:input_F[LR]$/ { in_sono = 1; next }
              /^[[:space:]]*[0-9]+[[:space:]]+[^|]/ { in_sono = 0; next }
              in_sono && /\|<-/ {
                src = $0
                sub(/.*\|<-[[:space:]]*[0-9]+[[:space:]]+/, "", src)
                if (src != fl && src != fr) print $1
              }
            '
          )
        fi
        sleep 2
      done

      wait "$sonobus_pid"
    '';
  };

  audioRelayToggle = pkgs.writeShellApplication {
    name = "audio-relay-toggle";
    runtimeInputs = [
      pkgs.gawk
      pkgs.gnugrep
      pkgs.libnotify
      pkgs.pulseaudio
      pkgs.systemd
    ];
    text = ''
      sink=${lib.escapeShellArg cfg.sinkName}
      sink_desc=${lib.escapeShellArg cfg.sinkDescription}
      state_file="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/audio-relay-prev-sink"

      move_all_inputs() {
        local target="$1"
        while read -r input_id; do
          [[ -n "$input_id" ]] && pactl move-sink-input "$input_id" "$target" 2>/dev/null || true
        done < <(pactl list short sink-inputs 2>/dev/null | awk '{print $1}')
      }

      current_sink="$(pactl get-default-sink 2>/dev/null || true)"
      is_active=false
      if systemctl --user is-active --quiet audio-relay.service; then
        is_active=true
      fi

      if [[ "$is_active" == true && "$current_sink" == "$sink" ]]; then
        target=""
        if [[ -r "$state_file" ]]; then
          saved="$(<"$state_file")"
          if [[ -n "$saved" && "$saved" != "$sink" ]] \
            && pactl list short sinks 2>/dev/null | awk '{print $2}' | grep -qxF "$saved"; then
            target="$saved"
          fi
        fi
        if [[ -z "$target" ]]; then
          target="$(pactl list short sinks 2>/dev/null | awk -v s="$sink" '$2 != s {print $2; exit}')"
        fi
        if [[ -n "$target" ]]; then
          pactl set-default-sink "$target" || true
          move_all_inputs "$target"
        fi
        systemctl --user stop audio-relay.service || true
        notify-send -u low -t 2500 "Audio Relay: Off" "Output restored''${target:+ to $target}" || true
      else
        if [[ -n "$current_sink" && "$current_sink" != "$sink" ]]; then
          printf '%s\n' "$current_sink" > "$state_file"
        fi
        systemctl --user start audio-relay.service || true
        if pactl list short sinks 2>/dev/null | awk '{print $2}' | grep -qxF "$sink"; then
          pactl set-default-sink "$sink" || true
          move_all_inputs "$sink"
          notify-send -u low -t 2500 "Audio Relay: On" "Output set to $sink_desc" || true
        else
          notify-send -u normal -t 3500 "Audio Relay: On" "Sink '$sink' not found (restart pipewire)" || true
        fi
      fi
    '';
  };
in
{
  config = mkIf cfg.enable {
    security.rtkit.enable = mkDefault true;

    services.pipewire = {
      enable = mkDefault true;
      alsa.enable = mkDefault true;
      alsa.support32Bit = mkDefault true;
      pulse.enable = mkDefault true;

      extraConfig.pipewire."53-audio-relay"."context.objects" = [
        {
          factory = "adapter";
          args = {
            "factory.name" = "support.null-audio-sink";
            "node.name" = cfg.sinkName;
            "node.description" = cfg.sinkDescription;
            "media.class" = "Audio/Sink";
            "object.linger" = true;
            "audio.position" = [
              "FL"
              "FR"
            ];
            "monitor.channel-volumes" = true;
            "monitor.passthrough" = true;
          };
        }
      ];
    };

    networking.firewall.allowedUDPPortRanges = [
      {
        inherit (cfg.udpPortRange) from to;
      }
    ];

    environment.systemPackages = [
      pkgs.sonobus
      audioRelayRunner
      audioRelayToggle
    ];

    systemd.user.services.audio-relay = {
      description = "SonoBus audio relay";
      wantedBy = lib.optional cfg.autoStart "graphical-session.target";
      after = [
        "pipewire.service"
        "wireplumber.service"
        "network-online.target"
      ];
      requires = [ "pipewire.service" ];
      serviceConfig = {
        ExecStart = "${audioRelayRunner}/bin/audio-relay-sonobus";
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    programs.kdeconnect.enable = mkIf cfg.mediaControls.enable true;

    systemd.user.services.kdeconnect =
      mkIf (cfg.mediaControls.enable && !config.services.desktopManager.plasma6.enable)
        {
          description = "KDE Connect daemon (MPRIS media control from iPhone)";
          wantedBy = [ "graphical-session.target" ];
          after = [ "graphical-session.target" ];
          serviceConfig = {
            ExecStart = "${pkgs.kdePackages.kdeconnect-kde}/bin/kdeconnectd";
            Restart = "on-failure";
            RestartSec = 5;
          };
        };
  };
}
