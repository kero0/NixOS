{
  config,
  pkgs,
  lib,
  ...
}:
let
  vrcompositorLauncher = "${config.my.user.homedir}/.local/share/Steam/steamapps/common/SteamVR/bin/linux64/vrcompositor-launcher";

  rift-s-src = pkgs.fetchFromGitHub {
    owner = "lbgos";
    repo = "rift-s-linux";
    rev = "98317253eecfe12d16b04b3d41a561f2b22d1ac3";
    hash = "sha256-i0Qz80yc5DIGFgQqLNY9ckpjdMtNmXmz4z5bXqZr8HE=";
  };

  basalt-monado-rifts = pkgs.basalt-monado.overrideAttrs (old: {
    pname = "basalt-monado-rifts";
    version = "0.1-unstable-df6e970";

    src = pkgs.fetchFromGitLab {
      domain = "gitlab.freedesktop.org";
      owner = "mateosss";
      repo = "basalt";
      rev = "df6e970c8da7636eb401a09e3317fbeaaf829b9a";
      hash = "sha256-3GS9LV0p3auXc/mELpUpm8J6UbiJLbF3rvlO+GHb29M=";
      fetchSubmodules = true;
    };

    patches = (old.patches or [ ]) ++ [
      "${rift-s-src}/patches/basalt/0001-keep-imu-frequency-per-tracker.patch"
      "${rift-s-src}/patches/basalt/0002-limit-workers-with-driver-calibration.patch"
      "${rift-s-src}/patches/basalt/0003-safe-recreation-and-realtime-worker-budget.patch"
      "${rift-s-src}/patches/basalt/0004-skip-unread-execution-stats.patch"
      "${rift-s-src}/patches/basalt/0005-bound-live-camera-latency.patch"
    ];

    cmakeFlags = (lib.filter (f: !(lib.hasPrefix "-DEIGEN_ROOT" f)) (old.cmakeFlags or [ ])) ++ [
      (lib.cmakeBool "BUILD_TESTING" false)
      (lib.cmakeBool "BASALT_BUILTIN_EIGEN" true)
      (lib.cmakeBool "BASALT_BUILD_SHARED_LIBRARY_ONLY" true)
      (lib.cmakeBool "BASALT_ENABLE_ROSBAG2" false)
      (lib.cmakeBool "BASALT_BUILD_VISUALIZATION" false)
      (lib.cmakeFeature "CXX_MARCH" "x86-64")
      (lib.cmakeFeature "CMAKE_POLICY_VERSION_MINIMUM" "3.5")
    ];

    postInstall = (old.postInstall or "") + ''
      nm -D "$out/lib/libbasalt.so" | grep -Eq ' T vit_tracker_supports_safe_recreation(@|$)'
    '';
  });

  rift-s-linux = pkgs.stdenv.mkDerivation {
    pname = "rift-s-linux";
    version = "25.1.0-unstable-9831725";
    src = rift-s-src;

    strictDeps = true;

    nativeBuildInputs = with pkgs; [
      cmake
      glslang
      ninja
      pkg-config
      python3
      shaderc
      wayland-scanner
    ];

    buildInputs = with pkgs; [
      basalt-monado-rifts
      cjson
      eigen
      elfutils
      kdePackages.plasma-wayland-protocols
      libGL
      libcap
      libdrm
      libunwind
      libusb1
      libx11
      libxcb
      libxrandr
      opencv4
      pipewire
      python3
      SDL2
      systemd
      vulkan-headers
      vulkan-loader
      wayland
      wayland-protocols
      wayland-scanner
      zlib
      zstd
    ];

    postPatch = ''
      substituteInPlace src/xrt/targets/steamvr_drv/CMakeLists.txt \
        --replace-fail \
          'execute_process(COMMAND \"''${CMAKE_INSTALL_FULL_LIBEXECDIR}/rifts-session-install\")' \
          'message(STATUS \"Skipping rifts-session-install during Nix build\")'
    '';

    preConfigure = ''
      while read -r option; do
        cmakeFlagsArray+=("-D''${option}=OFF")
      done < <(sed -n 's/.*(\(XRT_BUILD_DRIVER_[A-Z0-9_]*\) .*/\1/p' CMakeLists.txt)
      cmakeFlagsArray+=(
        "-DXRT_BUILD_DRIVER_RIFT_S=ON"
        "-DXRT_BUILD_DRIVER_SIMULATED=ON"
      )
    '';

    cmakeFlags = [
      (lib.cmakeBool "BUILD_TESTING" false)
      (lib.cmakeBool "XRT_BUILD_SAMPLES" false)
      (lib.cmakeBool "XRT_FEATURE_STEAMVR_PLUGIN" true)
      (lib.cmakeBool "XRT_FEATURE_SLAM" true)
      (lib.cmakeBool "XRT_HAVE_SYSTEM_CJSON" true)
      (lib.cmakeBool "XRT_HAVE_GST" false)
      (lib.cmakeBool "XRT_HAVE_BLUETOOTH" false)
      (lib.cmakeBool "XRT_HAVE_DBUS" false)
      (lib.cmakeBool "XRT_HAVE_HIDAPI" false)
      (lib.cmakeBool "XRT_HAVE_JPEG" false)
      (lib.cmakeBool "XRT_HAVE_LIBBSD" false)
      (lib.cmakeBool "XRT_HAVE_LIBUVC" false)
      (lib.cmakeBool "XRT_HAVE_OPENVR" false)
      (lib.cmakeBool "XRT_MODULE_MERCURY_HANDTRACKING" false)
      (lib.cmakeBool "RIFTS_DESKTOP_OVERLAY" true)
    ];

    postInstall = ''
      test -x "$out/bin/rifts-desktop"
      install -Dm644 "$src/packaging/aur/rift-s-linux-git/70-monado-rifts.rules" \
        "$out/lib/udev/rules.d/70-monado-rifts.rules"
    '';
  };
in
{
  programs.git = {
    enable = true;
    lfs.enable = true;
  };

  services.wivrn = {
    enable = true;
    openFirewall = true;
    highPriority = true;
    autoStart = false;
  };

  services.udev.packages = [ rift-s-linux ];
  hardware.graphics.extraPackages = [ rift-s-linux ];

  systemd = {
    packages = [ rift-s-linux ];
    user.services = {
      rifts-steamvr-registration.wantedBy = [ "default.target" ];
      monado = {
        overrideStrategy = "asDropin";
        serviceConfig.ExecStart = [
          ""
          "${config.security.wrapperDir}/monado-service"
        ];
      };
    };
    services.steamvr-cap-sys-nice = {
      description = "Grant CAP_SYS_NICE to SteamVR vrcompositor-launcher for async reprojection";
      wantedBy = [ "multi-user.target" ];
      unitConfig.ConditionPathExists = vrcompositorLauncher;
      serviceConfig.Type = "oneshot";
      script = ''
        bin=${lib.escapeShellArg vrcompositorLauncher}
        if [ -f "$bin" ] && [ ! -L "$bin" ]; then
          if ! ${pkgs.libcap}/bin/getcap "$bin" | grep -q 'cap_sys_nice=ep'; then
            ${pkgs.libcap}/bin/setcap cap_sys_nice+ep "$bin"
          fi
        fi
      '';
    };

    paths.steamvr-cap-sys-nice = {
      description = "Re-apply CAP_SYS_NICE when SteamVR updates vrcompositor-launcher";
      wantedBy = [ "multi-user.target" ];
      pathConfig.PathChanged = vrcompositorLauncher;
    };
  };

  security.wrappers.monado-service = {
    setuid = false;
    owner = "root";
    group = "root";
    capabilities = "cap_sys_nice+eip";
    source = lib.getExe' rift-s-linux "monado-service";
  };

  environment = {
    systemPackages = [
      basalt-monado-rifts
      rift-s-linux
    ]
    ++ (with pkgs; [
      monado-vulkan-layers
      opencomposite
      wayvr
      xrizer
    ]);
    sessionVariables.VIT_SYSTEM_LIBRARY_PATH = "${basalt-monado-rifts}/lib/libbasalt.so";
  };
}
