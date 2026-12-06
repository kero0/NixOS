{
  pkgs,
  lib,
  config,
  inputs,
  ...
}:
let
  inherit (lib) mkDefault mkEnableOption mkIf;
  cfg = config.my.home.school;
in
{
  options.my.home.school = {
    enable = mkEnableOption "Enable school specific config options";
  };
  config = mkIf cfg.enable {
    my.home = {
      gh.enable = mkDefault true;
      git.enable = mkDefault true;
      python.enable = mkDefault true;
    };
    programs.pandoc.enable = true;
    home.packages =
      let
        jdf = pkgs.stdenvNoCC.mkDerivation {
          name = "jdf";
          src = inputs.jdf;
          nativeBuildInputs = [
            (pkgs.writeShellScript "force-tex-output.sh" ''
              out="''${tex-}"
            '')
          ];
          outputs = [ "tex" ];
          dontConfigure = true;

          installPhase = ''
            path="$tex/tex/generic/jdf"
            mkdir -p "$path"
            cp $src/jdf.cls "$path"/jdf.cls
          '';
        };
      in
      [
        (pkgs.texliveMedium.withPackages (
          ps: with ps; [
            biblatex
            dvipng
            dvisvgm
            latexmk
            # xelatex

            amsmath
            babel
            booktabs
            capt-of
            caption
            changepage
            cm-super
            csquotes
            enumitem
            environ
            etoolbox
            eulervm
            everypage
            float
            fontspec
            footmisc
            footnotebackref
            fvextra
            geometry
            hyperref
            jdf
            koma-script
            ly1
            mathpazo
            mdframed
            microtype
            needspace
            nowidow
            pdfcol
            pdflscape
            pdfpages
            siunitx
            soul
            sourcecodepro
            standalone
            subfiles
            tcolorbox
            titlesec
            type1cm
            ulem
            upquote
            wrapfig
            xcolor
            xetex
            zref
          ]
        ))
      ];
  };
}
