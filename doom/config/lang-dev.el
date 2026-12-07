;;; lang-dev.el -*- lexical-binding: t; -*-
;;
;; Generic development language configuration: rust, lua, python, yaml, csv.

;; rust
(after! rustic-mode (set-formatter! 'rustfmt '("rustfmt" "--quiet" "--edition" "2024" "--emit" "stdout") :modes '(rustic-mode)))
(add-to-list 'auto-mode-alist '("\\.rs\\'" . rustic-mode))
(setopt lsp-rust-analyzer-cargo-watch-command "clippy"
        lsp-rust-features ["all"]
        lsp-rust-all-features t
        lsp-rust-full-docs t
        lsp-rust-analyzer-display-lifetime-elision-hints-enable "skip_trivial"
        lsp-rust-analyzer-display-chaining-hints t
        lsp-rust-analyzer-display-lifetime-elision-hints-use-parameter-names nil
        lsp-rust-analyzer-display-closure-return-type-hints t
        lsp-rust-analyzer-display-parameter-hints nil
        lsp-rust-analyzer-display-reborrow-hints "never")
(appendq! +word-wrap-visual-modes '(rustic-mode))

;; lua — language server location is provided by the nix environment
(setopt lsp-clients-lua-language-server-install-dir (concat (getenv "LUA_LANGUAGE_SERVER_INSTALL_DIR") "/share/lua-language-server")
        lsp-clients-lua-language-server-main-location (concat lsp-clients-lua-language-server-install-dir "/main.lua")
        lsp-clients-lua-language-server-bin (concat lsp-clients-lua-language-server-install-dir "/bin/lua-language-server"))
(setopt lsp-clients-lua-language-server-args `("-E" ,(concat "--logpath=" (temporary-file-directory))))

;; python
(setq lsp-pyright-langserver-command "basedpyright-langserver --stdio")
(after! python
  (set-formatter! 'ruff :modes '(python-mode python-ts-mode)))

;; yaml
(add-to-list 'auto-mode-alist '("\\.ya?ml\\'" . yaml-mode))

;; csv-mode
(add-hook! csv-mode :append '(csv-align-mode csv-header-line))

;; yaml — wider lines for kubernetes/helm manifests; helm-ls for chart templates
(setopt lsp-yaml-print-width 120
        lsp-kubernetes-helm-yaml-ls-print-width 120)
(after! lsp-mode
  (require 'lsp-kubernetes-helm)
  (add-to-list 'lsp-language-id-configuration '("/templates/.*\\.ya?ml\\'" . "helm-ls"))
  (add-to-list 'lsp-language-id-configuration '("Chart\\.yaml\\'" . "helm-ls"))
  (add-to-list 'lsp-language-id-configuration '("values\\.yaml\\'" . "helm-ls")))

;; gitlab-ci — gitlab-ci-ls from features/dev/gitlab.nix
(after! lsp-mode
  (add-to-list 'lsp-language-id-configuration '("\\.gitlab-ci\\.yml$" . "gitlabci"))
  (add-to-list 'lsp-language-id-configuration '("/templates/.*\\.yml$" . "gitlabci"))

  (lsp-register-custom-settings
   '(("gitlabci.cache" "/tmp.gitlab-ci-ls.cache")
     ("gitlabci.log_path" "/tmp/gitlab-ci-ls.log")))

  (lsp-register-client
   (make-lsp-client :new-connection (lsp-stdio-connection '("gitlab-ci-ls"))
                    :activation-fn (lsp-activate-on "gitlabci")
                    :server-id 'gitlabci
                    :priority 10
                    :initialization-options (lambda () (gethash "gitlabci" (lsp-configuration-section "gitlabci"))))))

;; markdown — Quarto documents
(add-to-list 'auto-mode-alist '("\\.qmd\\'" . markdown-mode))

;; golang — templ/go templates
(use-package! go-template-mode
  :mode "\\.tpl\\'")

;; kcl — kcl-mode from madsbv/emacs-kcl-mode; grammar is built in features/editors/emacs.nix
(use-package! kcl-mode
  :mode "\\.k\\'"
  :config
  (setq kcl-format-on-save t)

  ;; Evil localleader keybindings (SPC m)
  (map! :localleader
        :map kcl-mode-map
        ;; Run / Eval
        :desc "Run buffer"       "r" #'kcl-run-buffer
        :desc "Eval buffer"      "e" #'kcl-eval-buffer
        :desc "Freeze snapshot"  "s" #'kcl-eval-freeze
        :desc "Diff snapshot"    "d" #'kcl-eval-diff
        ;; Tooling
        :desc "Format buffer"    "f" #'kcl-format-buffer
        :desc "Lint buffer"      "l" #'kcl-lint-buffer
        :desc "Test project"     "t" #'kcl-test
        :desc "Vet data file"    "v" #'kcl-vet
        ;; Project
        :desc "Go to imports"    "i" #'kcl-goto-imports
        ;; Docs
        :desc "Doc at point"     "h" #'kcl-open-doc-at-point
        ;; Menu
        :desc "Command menu"     "m" #'kcl-transient))

;; Tree-sitter mode (Emacs 29+, Doom with +tree-sitter)
(use-package! kcl-ts-mode
  :when (modulep! :tools tree-sitter)
  :mode "\\.k\\'"
  :config
  (map! :localleader
        :map kcl-ts-mode-map
        :desc "Run buffer"       "r" #'kcl-run-buffer
        :desc "Eval buffer"      "e" #'kcl-eval-buffer
        :desc "Freeze snapshot"  "s" #'kcl-eval-freeze
        :desc "Diff snapshot"    "d" #'kcl-eval-diff
        :desc "Format buffer"    "f" #'kcl-format-buffer
        :desc "Lint buffer"      "l" #'kcl-lint-buffer
        :desc "Test project"     "t" #'kcl-test
        :desc "Vet data file"    "v" #'kcl-vet
        :desc "Go to imports"    "i" #'kcl-goto-imports
        :desc "Doc at point"     "h" #'kcl-open-doc-at-point
        :desc "Command menu"     "m" #'kcl-transient))

;; LSP integration (lsp-mode; kcl-language-server comes from features/dev/kcl.nix)
(use-package! kcl-lsp
  :after lsp-mode)

(add-hook! (kcl-mode kcl-ts-mode) #'lsp!)
