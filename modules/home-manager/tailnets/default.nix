{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
  cfg = config.my.home.tailnets;

  tool = pkgs.symlinkJoin {
    name = "userspace-ts";
    paths = [
      (pkgs.writeShellApplication {
        name = "userspace-ts";
        runtimeInputs = [
          pkgs.jq
          pkgs.tailscale
        ]
        ++ lib.optional (!isDarwin) pkgs.getent;
        # jq's $variables are in single quotes on purpose
        excludeShellChecks = [ "SC2016" ];
        text = builtins.readFile ./userspace-ts.sh;
      })
      (pkgs.runCommand "userspace-ts-completions" { } ''
        install -Dm644 ${./completion.zsh} $out/share/zsh/site-functions/_userspace-ts
        install -Dm644 ${./completion.bash} $out/share/bash-completion/completions/userspace-ts
        substituteInPlace $out/share/zsh/site-functions/_userspace-ts $out/share/bash-completion/completions/userspace-ts \
          --replace-fail @jq@ ${lib.getExe pkgs.jq}
      '')
      (pkgs.man-pages.fromFiles { "userspace-ts.1" = ./userspace-ts.1.md; })
    ];
    meta.mainProgram = "userspace-ts";
  };
  exe = lib.getExe tool;

  json = pkgs.writeText "userspace-ts.json" (
    builtins.toJSON {
      inherit (cfg) primary tailnets;
    }
  );
  # every tailnet but the primary gets its own userspace tailscaled
  extra = lib.filterAttrs (n: _: n != cfg.primary) cfg.tailnets;
  searchGlobs = lib.concatMap (t: map (d: "*.${d}") t.searchDomains) (lib.attrValues extra);
in
{
  options.my.home.tailnets = {
    enable = mkEnableOption "more than one tailnet at a time (userspace-ts)";
    primary = mkOption {
      type = types.str;
      description = ''
        The tailnet the system tailscale (tailscaled on linux, the app on
        macos) is logged into. The others go through userspace-ts.
      '';
    };
    tailnets = mkOption {
      default = { };
      type = types.attrsOf (
        types.submodule {
          options = {
            domains = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "Host globs that go through this tailnet when it isn't the primary.";
            };
            searchDomains = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = ''
                Domains bare names are tried under, and whose names go through
                this tailnet when it isn't the primary and the system resolver
                can't find them.
              '';
            };
            proxyPort = mkOption {
              type = types.port;
              description = "Its SOCKS5 proxy's port on localhost when it isn't the primary.";
            };
          };
        }
      );
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.tailnets ? ${cfg.primary};
        message = "my.home.tailnets.primary (${cfg.primary}) isn't one of my.home.tailnets.tailnets";
      }
      {
        assertion =
          let
            ports = lib.mapAttrsToList (_: t: t.proxyPort) cfg.tailnets;
          in
          lib.length ports == lib.length (lib.unique ports);
        message = "my.home.tailnets.tailnets share a proxyPort";
      }
    ];

    home.packages = [ tool ];
    xdg.configFile = {
      "userspace-ts/config.json".source = json;
      "userspace-ts/proxy.pac".source = pkgs.runCommand "proxy.pac" { } ''
        ${exe} --config ${json} pac > $out
      '';
    };

    # named so other blocks can be ordered around them; ssh takes the first
    # ProxyCommand it sees
    programs.ssh.settings =
      let
        proxy = "${exe} connect %h %p";
        matching = globs: {
          header = "Match host ${globs} exec \"${exe} connect --check %h\"";
          ProxyCommand = proxy;
        };
      in
      lib.mapAttrs' (
        n: t:
        lib.nameValuePair "userspace-ts-${n}" {
          header = "Host ${toString t.domains}";
          ProxyCommand = proxy;
        }
      ) (lib.filterAttrs (_: t: t.domains != [ ]) extra)
      // lib.optionalAttrs (searchGlobs != [ ]) {
        userspace-ts-search = matching (lib.concatStringsSep "," searchGlobs);
        userspace-ts-bare = matching "!*.*,*";
      };

    systemd.user.services = mkIf (!isDarwin) (
      lib.mapAttrs' (
        n: t:
        lib.nameValuePair "userspace-ts-${n}" {
          Unit = {
            Description = "userspace tailscaled for the ${n} tailnet (SOCKS5 on localhost:${toString t.proxyPort})";
            Documentation = [ "man:userspace-ts(1)" ];
          };
          Service = {
            ExecStart = "${exe} --tailnet ${n} daemon";
            Restart = "on-failure";
            RestartSec = 5;
          };
          Install.WantedBy = [ "default.target" ];
        }
      ) extra
    );

    launchd.agents = mkIf isDarwin (
      lib.mapAttrs' (
        n: _:
        lib.nameValuePair "userspace-ts-${n}" {
          enable = true;
          config = {
            ProgramArguments = [
              exe
              "--tailnet"
              n
              "daemon"
            ];
            RunAtLoad = true;
            KeepAlive = true;
            StandardOutPath = "${config.home.homeDirectory}/Library/Logs/userspace-ts-${n}.log";
            StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/userspace-ts-${n}.log";
          };
        }
      ) extra
    );
  };
}
