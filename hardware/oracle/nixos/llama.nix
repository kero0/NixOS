{
  lib,
  pkgs,
  ...
}:
let
  net = import ../networks.nix;
  port = 8012;
  dir = "/var/lib/llama/models";

  # measured with llama-bench (4096 prompt): all experts on the cpu and big
  # batches beat keeping some experts on the gpu. pp 451 -> 1165 t/s, tg 26.
  # n-cpu-moe 26 with ub 512 was 496 / 28, ub 2048 doesn't fit next to experts
  gemmaPlacement = {
    n-cpu-moe = 30;
    batch-size = 2048;
    ubatch-size = 2048;
  };

  # 6 GB of VRAM and 64 GB of RAM: MoE models with the experts in RAM, or
  # small enough for the GPU. Section names are what requests ask for
  models = {
    gemma-4-26b = {
      repo = "unsloth/gemma-4-26B-A4B-it-GGUF";
      file = "gemma-4-26B-A4B-it-UD-Q4_K_XL.gguf";
      mmproj = "mmproj-F16.gguf";
      server = gemmaPlacement // {
        ctx-size = 65536;
      };
    };
    "nemotron-3.5-lightning" = {
      repo = "ggml-org/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-GGUF";
      file = "NVIDIA-Nemotron-3.5-Lightning-30B-A3B-Q4_0.gguf";
      # hybrid, few attention layers, so 4 layers of experts still fit next to
      # big batches: pp 356 -> 1086 t/s, tg 32 -> 33.5 (52 layers)
      server = {
        ctx-size = 65536;
        n-cpu-moe = 48;
        batch-size = 2048;
        ubatch-size = 2048;
      };
    };
    "nemotron-3.5-bolt" = {
      repo = "unsloth/NVIDIA-Nemotron-3.5-Bolt-E4B-GGUF";
      file = "NVIDIA-Nemotron-3.5-Bolt-E4B-UD-Q4_K_XL.gguf";
      mmproj = "mmproj-Q8_0.gguf";
      server.ctx-size = 65536;
    };
    # gemma without thinking for home assistant, ha can't turn it off per request.
    # bolt is faster (0.5s) but a quarter of its tool calls come back as raw text
    assist = {
      repo = "unsloth/gemma-4-26B-A4B-it-GGUF";
      file = "gemma-4-26B-A4B-it-UD-Q4_K_XL.gguf";
      server = gemmaPlacement // {
        ctx-size = 32768;
        # not reasoning = off, with that tool calls sometimes come back as raw text
        chat-template-kwargs = builtins.toJSON { enable_thinking = false; };
      };
    };
  };

  # nixpkgs is behind, same pin as the desktop
  llama-cpp =
    (pkgs.llama-cpp.override {
      cudaSupport = true;
    }).overrideAttrs
      (old: {
        version = "1.0.0";
        src = old.src.override {
          tag = "v1.0.0";
          hash = "sha256-aYziwYzK9Zj7sopAEsrANhMGs4BO0F2g0cDCGmYLxDA=";
        };
        npmDepsHash = "sha256-0OJIueUN5oD/V2NtVcXTiRW59u2tJIG3OxW8aJ8JDBY=";
        disabledTests = (old.disabledTests or [ ]) ++ [
          "test-kv-cache-scales"
          "test-conversion-fp8"
        ];
      });

  # rag for open webui, on the cpu in their own server so they never push the
  # chat model out of vram
  auxPort = 8013;
  auxModels = {
    embed = {
      repo = "ggml-org/embeddinggemma-300M-GGUF";
      file = "embeddinggemma-300M-Q8_0.gguf";
      server = {
        embeddings = true;
        ctx-size = 2048;
        batch-size = 2048;
        ubatch-size = 2048;
      };
    };
    rerank = {
      repo = "gpustack/bge-reranker-v2-m3-GGUF";
      file = "bge-reranker-v2-m3-Q8_0.gguf";
      server = {
        reranking = true;
        ctx-size = 4096;
        batch-size = 4096;
        ubatch-size = 4096;
      };
    };
  };
  auxPresets = pkgs.writeText "llama-aux-presets.ini" (
    lib.generators.toINI { } (
      {
        "*" = {
          n-gpu-layers = 0;
          threads = 4;
        };
      }
      // lib.mapAttrs (_: m: { model = "${dir}/${m.repo}/${m.file}"; } // m.server) auxModels
    )
  );
  allModels = models // auxModels;

  presets = pkgs.writeText "llama-presets.ini" (
    lib.generators.toINI { } (
      {
        "*" = {
          jinja = true;
          flash-attn = "on";
          cache-type-k = "q8_0";
          cache-type-v = "q8_0";
          # the experts are memory bound: 4, 5, 6 and 8 threads all gave
          # 1180 / 25.5 t/s on gemma, so leave two cores for whisper and the
          # agent while a model's busy
          threads = 6;
        };
      }
      // lib.mapAttrs (
        _: m:
        {
          model = "${dir}/${m.repo}/${m.file}";
        }
        // lib.optionalAttrs (m ? mmproj) {
          mmproj = "${dir}/${m.repo}/${m.mmproj}";
          no-mmproj-offload = true;
        }
        // m.server
      ) models
    )
  );
  private = [
    "10.0.0.0/8"
    "172.16.0.0/12"
    "192.168.0.0/16"
    "169.254.0.0/16"
    "100.64.0.0/10"
    "fc00::/7"
    "fe80::/10"
    "0.0.0.0/8"
    "224.0.0.0/4"
    "255.255.255.255/32"
  ];

  sandbox = {
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    NoNewPrivileges = true;
    CapabilityBoundingSet = "";
    RestrictAddressFamilies = [
      "AF_INET"
      "AF_INET6"
      "AF_UNIX"
      "AF_NETLINK"
    ];
    RestrictNamespaces = true;
    RestrictRealtime = true;
    RestrictSUIDSGID = true;
    LockPersonality = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectKernelLogs = true;
    ProtectControlGroups = true;
    ProtectClock = true;
    ProtectHostname = true;
    ProtectProc = "invisible";
    SystemCallArchitectures = "native";
    SystemCallFilter = [
      "@system-service"
      "~@privileged"
    ];
    ReadWritePaths = [ "/var/lib/llama" ];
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
  # only build the A3000's kernels
  nixpkgs.config.cudaCapabilities = [ "8.6" ];
  nix.settings = {
    substituters = [ "https://cache.nixos-cuda.org" ];
    trusted-public-keys = [ "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=" ];
  };

  users = {
    users.llama = {
      isSystemUser = true;
      group = "llama";
      home = "/var/lib/llama";
    };
    groups.llama = { };
  };
  environment.systemPackages = [ llama-cpp ];
  # for oracle-doctor
  environment.etc."oracle/models".text = lib.concatStringsSep "\n" (
    lib.unique (
      lib.concatLists (
        lib.mapAttrsToList (
          _: m: [ "${dir}/${m.repo}/${m.file}" ] ++ lib.optional (m ? mmproj) "${dir}/${m.repo}/${m.mmproj}"
        ) allModels
      )
    )
  );
  # wired nic and tailscale, IPAddressAllow keeps it to trusted peers on top
  networking.firewall.interfaces = {
    enp0s31f6.allowedTCPPorts = [
      port
      auxPort
    ];
    tailscale0.allowedTCPPorts = [
      port
      auxPort
    ];
  };

  systemd = {
    tmpfiles.rules = [
      "d /var/lib/llama 0755 llama llama -"
      "d ${dir} 2775 llama llama -"
    ];

    # router mode, loads the requested model on demand, one at a time
    services = {
      llama-server = {
        description = "llama.cpp server";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        serviceConfig = {
          ExecStart = lib.escapeShellArgs [
            "${llama-cpp}/bin/llama-server"
            "--host"
            "::"
            "--port"
            (toString port)
            "--api-key-file"
            "%d/api-key"
            "--models-preset"
            "${presets}"
            "--models-max"
            "1"
            "--sleep-idle-seconds"
            "900"
          ];
          LoadCredential = "api-key:/etc/secrets/llama-api-key";
          User = "llama";
          Group = "llama";
          Restart = "on-failure";
          # the gpu nodes and nothing else from /dev
          DevicePolicy = "closed";
          DeviceAllow = [
            "/dev/nvidiactl rw"
            "/dev/nvidia0 rw"
            "/dev/nvidia-uvm rw"
            "/dev/nvidia-uvm-tools rw"
            "/dev/nvidia-modeset rw"
          ];
        }
        // sandbox
        // {
          # lan only, like tang
          IPAddressDeny = "any";
          IPAddressAllow = [
            "localhost"
          ]
          ++ net.trusted
          ++ [
            "fe80::/10"
          ];
        };
      };

      # only fetches what's missing. not a oneshot, those hold up boot until done
      llama-aux = {
        description = "llama.cpp embeddings and reranking (cpu)";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        # no gpu at all, not even a cuda context
        environment.CUDA_VISIBLE_DEVICES = "";
        serviceConfig = {
          ExecStart = lib.escapeShellArgs [
            "${llama-cpp}/bin/llama-server"
            "--host"
            "::"
            "--port"
            (toString auxPort)
            "--api-key-file"
            "%d/api-key"
            "--models-preset"
            "${auxPresets}"
            "--models-max"
            "2"
            "--sleep-idle-seconds"
            "1800"
          ];
          LoadCredential = "api-key:/etc/secrets/llama-api-key";
          User = "llama";
          Group = "llama";
          Restart = "on-failure";
          DevicePolicy = "closed";
          PrivateDevices = true;
          CPUWeight = 50;
        }
        // sandbox
        // {
          IPAddressDeny = "any";
          IPAddressAllow = [
            "localhost"
          ]
          ++ net.trusted;
        };
      };

      llama-models-download = {
        description = "Download the llama models";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        restartIfChanged = false;
        # in the models subvolume, so not in the snapshots either
        environment.HF_HOME = "/var/lib/llama/models/.hf";
        script = lib.concatLines (
          lib.mapAttrsToList (
            _: m:
            "${pkgs.python3Packages.huggingface-hub}/bin/hf download ${m.repo} ${
              lib.escapeShellArgs ([ m.file ] ++ lib.optional (m ? mmproj) m.mmproj)
            } --local-dir ${dir}/${m.repo}"
          ) allModels
        );
        serviceConfig = sandbox // {
          # only huggingface, never the lan (and no ipv6, the lan's is global)
          IPAddressDeny = private;
          RestrictAddressFamilies = [
            "AF_INET"
            "AF_UNIX"
            "AF_NETLINK"
          ];
          Type = "exec";
          User = "llama";
          Group = "llama";
          UMask = "0002";
          Restart = "on-failure";
          RestartSec = "5min";
        };
      };
    };
  };
}
