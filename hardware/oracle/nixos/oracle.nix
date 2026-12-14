{ config, pkgs, ... }:
let
  net = import ../networks.nix;
in
{
  # only build the A3000's kernels
  nixpkgs.config.cudaCapabilities = [ "8.6" ];
  nix.settings = {
    substituters = [ "https://cache.nixos-cuda.org" ];
    trusted-public-keys = [ "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=" ];
  };

  services.oracle = {
    enable = true;
    user = config.my.user.username;
    interface = "enp0s31f6";
    remoteInterfaces = [ "tailscale0" ];
    address = "10.5.10.150";
    hostNames = [ "oracle.localdomain" ];
    inherit (net) lan;
    vpn = net.vpn ++ builtins.attrValues net.tailnet;

    ntfy = {
      url = "https://ntfy.whvdjsi.duckdns.org";
      address = "10.5.10.147";
    };
    approvalUrl = "https://oracle.whvdjsi.duckdns.org";
    calendarUrl = "https://ics-merger.whvdjsi.duckdns.org/api/calendars/merged.json";
    mealieUrl = "https://mealie.whvdjsi.duckdns.org";
    weather = {
      latitude = "42.33";
      longitude = "-83.05";
    };

    mail = {
      enable = true;
      accounts = import ../mail-accounts.nix;
    };
    github = {
      enable = true;
      # where oracle's own skills go, as prs
      skillsRepo = "kero0/skills";
    };
    voice.enable = true;
    memory.ask = false;

    llama = {
      model = "qwen3.6-35b";
      parallel = 2;
      package =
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
    };

    chat = {
      enable = true;
      homeserver = "https://matrix.whvdjsi.duckdns.org";
      homeserverAddress = "10.5.10.147";
      allowedUsers = [ "@kirols:whvdjsi.duckdns.org" ];
      reflectModel = "qwen3.5-4b";
    };
  };
}
