{
  pkgs,
  lib,
  config,
  osConfig,
  ...
}:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.my.home.shell.zsh;
in
{
  options.my.home.shell.zsh.enable = mkEnableOption "zsh module";
  config = mkIf cfg.enable {
    programs.zsh = {
      enable = true;
      autosuggestion.enable = true;
      enableCompletion = true;
      syntaxHighlighting = {
        enable = true;
        highlighters = [
          "main" # the base highlighter, and the only one active by default.
          "brackets" # matches brackets and parenthesis.
          # "pattern" # matches user-defined patterns.
          # "regexp" # matches user-defined regular expressions.
          "cursor" # matches the cursor position.
          "root" # highlights the whole command line if the current user is root.
          # "line" # applied to the whole command line.
        ];
      };
      historySubstringSearch.enable = true;

      autocd = true;
      dotDir = "${config.xdg.configHome}/zsh";

      history = {
        expireDuplicatesFirst = true;
        ignorePatterns = [
          "*--login*"
        ]
        # command history for urls is not useful
        ++ lib.optional config.programs.gallery-dl.enable "gallery-dl*"
        ++ lib.optional config.programs.yt-dlp.enable "yt-dlp*";
        ignoreSpace = true;
        ignoreAllDups = true;

        path = "${config.xdg.dataHome}/zsh/history";
        share = true;

        save = 1 * 1000 * 1000;
        size = config.programs.zsh.history.save;
      };

      initContent =
        let
          interactive_init =
            with pkgs;
            builtins.concatStringsSep "\n" [
              # use any-nix-shell to get nix-shell in zsh
              "source <(${any-nix-shell}/bin/any-nix-shell zsh --info-right)"

              # disable bell
              "unsetopt BEEP"

              # case insensitive completion
              "zstyle ':completion:*' matcher-list 'm:{a-z}={A-Za-z}'"

              # pass unmatched globs to executables
              "setopt +o nomatch"

              # vim mode
              "source ${zsh-vi-mode}/share/zsh-vi-mode/zsh-vi-mode.plugin.zsh"
              ''
                autoload edit-command-line; zle -N edit-command-line
                bindkey -M vicmd '^e' edit-command-line
                function zvm_after_init() {
                  bindkey -M viins '^e' end-of-line
                }
              ''

              # change what counts as part of a word
              ''
                WORDCHARS=''${WORDCHARS/\/}
                WORDCHARS=''${WORDCHARS/\#}
                WORDCHARS=''${WORDCHARS/\$}
              ''

              # Add kerybinding for atuin
              (lib.strings.optionalString config.programs.atuin.enable "bindkey '^r' atuin-search")

              # emacs eat
              ''[ -n "$EAT_SHELL_INTEGRATION_DIR" ] && source "$EAT_SHELL_INTEGRATION_DIR/zsh"''
            ];
        in
        ''
          ${
            # home manager path
            (lib.strings.optionalString (osConfig == null) ''
              if [ -r  /etc/zshrc ]; then
                  . /etc/zshrc
              fi
            '')
          }
          if [[ $options[interactive] = on ]]; then
             ${interactive_init}
          fi
        '';
    };
  };
}
