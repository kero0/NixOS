{
  config,
  lib,
  pkgs,
  ...
}:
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

  my.vpn.enable = true;

  systemd.services = {
    oracle-remote-chat.serviceConfig.InaccessiblePaths = [
      "-/run/nscd"
      "-/run/systemd/resolve/io.systemd.Resolve"
      "-/run/systemd/resolve/io.systemd.Resolve.Monitor"
    ];
    oracle-job-github-fix.serviceConfig.SystemCallFilter = lib.mkAfter [ "@chown" ];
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
      package = pkgs.llama-cpp.override {
        cudaSupport = true;
      };
    };

    chat = {
      enable = true;
      homeserver = "https://matrix.whvdjsi.duckdns.org";
      homeserverAddress = "10.5.10.147";
      allowedUsers = [ "@kirols:whvdjsi.duckdns.org" ];
      reflectModel = "qwen3.5-4b";
    };

    remoteChat = {
      enable = true;
      package = pkgs.github-copilot-cli;
      homeserver = "https://matrix.whvdjsi.duckdns.org";
      allowedUsers = [ "@kirols:whvdjsi.duckdns.org" ];
      vpnNamespace = "copilot";
    };
  };
}
