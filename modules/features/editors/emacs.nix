_: {
  flake.modules.homeManager.emacs =
    {
      pkgs,
      lib,
      ...
    }:
    let
      # The old config built emacs with `withSQLite3`, `withWebP`,
      # `withTreeSitter` and `withNativeCompilation` all enabled. Those are now
      # nixpkgs defaults, so only `withImageMagick` (still default-off) needs an
      # explicit override to preserve the old behaviour.
      emacsBase = pkgs.emacs.override { withImageMagick = true; };

      # On Darwin, apply the homebrew-emacs-plus patches the old config used:
      # `round-undecorated-frame` and `system-appearance` (OS light/dark mode).
      # `fix-window-role` (yabai window management) is dropped: it was merged
      # upstream and Emacs 31's src/nsterm.m already returns
      # NSAccessibilityWindowRole, so the patch now fails as "reversed (or
      # previously applied)". Linux needs no patches.
      emacsPkg =
        if pkgs.stdenv.hostPlatform.isDarwin then
          emacsBase.overrideAttrs (old: {
            # Patches are pinned to a homebrew-emacs-plus commit (b7f4710,
            # which includes the round-undecorated-frame geometry fix) so
            # upstream master edits cannot silently invalidate the fetchpatch
            # hashes. fetchpatch hashes normalized patch output, not raw bytes,
            # and can still shift across nixpkgs revisions. The emacs-31 patch
            # variants are the ones that apply to Emacs 31; the emacs-30 ones
            # fail with rejected hunks.
            patches = (old.patches or [ ]) ++ [
              (pkgs.fetchpatch {
                url = "https://raw.githubusercontent.com/d12frosted/homebrew-emacs-plus/b7f47101868eeda09ec75251eabb0cce7446abb2/patches/emacs-31/round-undecorated-frame.patch";
                sha256 = "KCMEvJzN1OkwFYoMLpZghvdeoO1Ckcxk3Mo19YAf850=";
              })
              (pkgs.fetchpatch {
                url = "https://raw.githubusercontent.com/d12frosted/homebrew-emacs-plus/b7f47101868eeda09ec75251eabb0cce7446abb2/patches/emacs-31/system-appearance.patch";
                sha256 = "4+2U+4+2tpuaThNJfZOjy1JPnneGcsoge9r+WpgNDko=";
              })
            ];
          })
        else
          emacsBase;

      # Emacs wrapped with the nix-managed packages the Doom config depends on
      # (mu4e/vterm/pdf-tools/treesit grammars). Doom's straight prefers
      # built-in packages where requested (e.g. `(package! pdf-tools :built-in
      # 'prefer)`), mirroring the old `programs.emacs.extraPackages` wiring.
      # The KCL grammar (same pin as kcl-lang/emacs-kcl-mode's flake) is built
      # here because nixpkgs does not ship it; kcl-ts-mode loads it from treesit.
      kclGrammar = pkgs.tree-sitter.buildGrammar {
        language = "kcl";
        version = "unstable-2026-05-22";
        src = pkgs.fetchFromGitHub {
          owner = "kcl-lang";
          repo = "tree-sitter-kcl";
          rev = "b0b2eb38009e04035a6e266c7e11e541f3caab7c";
          hash = "sha256-Aeu1j77GdsNpo9PU+FcqN3ttT0eLaDKY4n8buftMiDc=";
        };
      };
      emacs = emacsPkg.pkgs.withPackages (epkgs: [
        epkgs.mu4e
        epkgs.vterm
        epkgs.multi-vterm
        epkgs.pdf-tools
        (epkgs.treesit-grammars.with-grammars (
          grammars:
          # nixpkgs' `tree-sitter-kcl` is KittyCAD's CAD DSL grammar (v0.0.2), not
          # kcl-lang's, so it is excluded: Kusion uses kcl-lang KCL, and two `kcl`
          # .so files would collide in one treesit path. To use KittyCAD's grammar
          # instead of or beside this one, build it with `language = "kittycad-kcl"`
          # and rename its parser symbol in `postPatch`
          # (`sed -i 's/tree_sitter_kcl/tree_sitter_kittycad_kcl/g' src/parser.c`),
          # then add it to the list here and point the mode at that language.
          builtins.attrValues (removeAttrs grammars [ "tree-sitter-kcl" ]) ++ [ kclGrammar ]
        ))
      ]);
    in
    {
      # NOTE: runs as a systemd user unit. On WSL it does not inherit DISPLAY from
      # zsh (see features/wsl.nix), so the daemon may be unable to open GUI frames.
      services.emacs = {
        enable = true;
        package = emacs;
      };

      # The wrapped emacs goes on PATH so the Doom framework (which launches
      # `emacs`) picks it up, plus the binaries the Doom modules expect.
      home.packages = [
        emacs
        pkgs.gnumake # :term vterm module build
        pkgs.clang-tools # clang-format (java/web formatting)
        pkgs.libxml2.bin # xmllint (:lang data)
        pkgs.html-tidy # tidy (:lang web)
        pkgs.python3Packages.grip # grip (:lang markdown +grip)
        pkgs.python3Packages.cython # cython (:lang python +cython)
        pkgs.sops # config/sops.el transparent *.enc.yaml editing
        pkgs.jost # workspace tab bar font (config/ui.el)
        (pkgs.aspellWithDicts (
          dicts: with dicts; [
            en
            da
          ]
        )) # (:checkers spell +aspell) — same dict set as features/documents.nix
        pkgs.symbola # Emacs fallback font
      ]
      ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
        pkgs.xclip # org-download-clipboard
        pkgs.maim # org-download screenshots
      ];
    };
}
