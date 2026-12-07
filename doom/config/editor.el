;;; editor.el -*- lexical-binding: t; -*-
;;
;; Generic editing configuration: snippets and workspaces.

;; Nested snippets
(after! yasnippet
  (setopt yas-triggers-in-field t))
(map! :after yasnippet
      "C-s" #'yas-next-field)

;; Control which workspace new frames are initialized with when opened with
;; emacsclient. The default +workspaces-associate-frame-fn creates a new
;; workspace every time; with nil it opens in some existing workspace.
(setq persp-emacsclient-init-frame-behaviour-override nil)

;; --- outline-indent ---------------------------------------------------------
;; Indentation-based folding for python and yaml.

(use-package! outline-indent
  :commands outline-indent-minor-mode
  :custom
  (outline-indent-ellipsis " ▼")
  :config
  ;; Fold management
  (define-key outline-indent-minor-mode-map (kbd "C-c o o") 'outline-indent-open-fold)
  (define-key outline-indent-minor-mode-map (kbd "C-c o c") 'outline-indent-close-fold)
  (define-key outline-indent-minor-mode-map (kbd "C-c o m") 'outline-indent-close-folds)
  (define-key outline-indent-minor-mode-map (kbd "C-c o r") 'outline-indent-open-folds)
  (define-key outline-indent-minor-mode-map (kbd "C-c o O") 'outline-indent-open-fold-rec)
  (define-key outline-indent-minor-mode-map (kbd "C-c o TAB") 'outline-indent-toggle-fold)
  (define-key outline-indent-minor-mode-map (kbd "C-c o t") 'outline-indent-toggle-level-at-point)

  ;; Selection
  (define-key outline-indent-minor-mode-map (kbd "C-c o v") 'outline-indent-select)

  ;; Navigation at same indentation level
  (define-key outline-indent-minor-mode-map (kbd "C-c o n") 'outline-indent-forward-same-level)
  (define-key outline-indent-minor-mode-map (kbd "C-c o p") 'outline-indent-backward-same-level)

  ;; Shift left or right
  (define-key outline-indent-minor-mode-map (kbd "C-c o <right>") 'outline-indent-shift-right)
  (define-key outline-indent-minor-mode-map (kbd "C-c o <left>") 'outline-indent-shift-left)

  ;; Insert heading
  (define-key outline-indent-minor-mode-map (kbd "C-c o i") 'outline-indent-insert-heading))

(map! :map outline-minor-mode-map
      :mnv "g h" 'outline-up-heading)

(add-hook 'outline-indent-minor-mode-hook
          (lambda ()
            (outline-indent-close-level 3)))
;; Python
(add-hook 'python-mode-hook #'outline-indent-minor-mode)
(add-hook 'python-ts-mode-hook #'outline-indent-minor-mode)
;; YAML
(add-hook 'yaml-mode-hook #'outline-indent-minor-mode)
(add-hook 'yaml-ts-mode-hook #'outline-indent-minor-mode)

(with-eval-after-load "evil"
  (defun my-evil-define-key-outline-indent-minor-mode ()
    ;; Open and close folds
    (evil-define-key 'normal 'local (kbd "zo") #'outline-indent-open-fold)
    (evil-define-key 'normal 'local (kbd "zc") #'outline-indent-close-fold)

    ;; M-h / M-l shift indented blocks left/right
    (evil-define-key 'normal 'local (kbd "M-h") #'outline-indent-shift-left)
    (evil-define-key 'normal 'local (kbd "M-l") #'outline-indent-shift-right)

    ;; M-k / M-j move indented blocks up/down
    (evil-define-key 'normal 'local (kbd "M-k") #'outline-indent-move-subtree-up)
    (evil-define-key 'normal 'local (kbd "M-j") #'outline-indent-move-subtree-down)

    (unless (derived-mode-p 'prog-mode)
      ;; In prog-mode, [[, ]], gj, and gk provide navigation to the previous
      ;; and next function, so there is no need to override them.
      (evil-define-key 'normal 'local (kbd "]]") #'outline-indent-forward-same-level)
      (evil-define-key 'normal 'local (kbd "[[") #'outline-indent-backward-same-level)
      (evil-define-key 'normal 'local (kbd "gj") #'outline-indent-forward-same-level)
      (evil-define-key 'normal 'local (kbd "gk") #'outline-indent-backward-same-level))

    (evil-define-key 'normal 'local (kbd "gV") #'outline-indent-select)

    ;; C-<return> inserts a line at the current indentation depth before the next heading
    (evil-define-key '(normal insert) 'local (kbd "C-<return>")
      (defun my-evil-outline-indent-insert-heading ()
        (interactive)
        (outline-indent-insert-heading)
        (evil-insert-state))))

  (add-hook 'outline-indent-minor-mode-hook
            #'my-evil-define-key-outline-indent-minor-mode))

;; --- separedit --------------------------------------------------------------
;; Edit a region (e.g. a comment, string, or YAML value) in its own buffer.

(use-package! separedit
  :commands (separedit separedit-dwim)
  :init
  (map! :map prog-mode-map        "C-c '" #'separedit
        :map text-mode-map        "C-c '" #'separedit
        :map minibuffer-local-map "C-c '" #'separedit
        :map help-mode-map        "C-c '" #'separedit)
  :config
  (setq separedit-default-mode 'markdown-mode
        separedit-remove-trailing-spaces-in-comment t
        separedit-continue-fill-column t
        separedit-write-file-when-execute-save nil)

  (defun mbv/yaml-separedit-current-key ()
    "Return YAML key on current line. Error if line has no key."
    (save-excursion
      (beginning-of-line)
      (if (looking-at yaml-hash-key-re)
          (match-string-no-properties 1)
        (user-error "Point not on YAML key line"))))

  (defun mbv/yaml-separedit-tree-value-line-p ()
    "Return non-nil when current YAML key contains nested map or sequence."
    (save-excursion
      (beginning-of-line)
      (or (looking-at-p yaml-nested-sequence-re)
          (and (looking-at-p yaml-nested-map-re)
               (not (looking-at-p yaml-block-literal-re))))))

  (defun mbv/yaml-separedit-first-child-beg ()
    "Return first child line of current YAML mapping entry."
    (save-excursion
      (let ((base-indent (progn (beginning-of-line) (current-indentation))))
        (forward-line 1)
        (while (and (not (eobp))
                    (looking-at-p yaml-blank-line-re))
          (forward-line 1))
        (when (or (eobp) (<= (current-indentation) base-indent))
          (user-error "Current key has no nested value"))
        (line-beginning-position))))

  (defun mbv/yaml-separedit-subtree-end-pos ()
    "Return end position of current YAML entry or subtree."
    (save-excursion
      (let ((base-indent (progn (beginning-of-line) (current-indentation))))
        (forward-line 1)
        (while (and (not (eobp))
                    (or (looking-at-p yaml-blank-line-re)
                        (> (current-indentation) base-indent)))
          (forward-line 1))
        (if (bobp)
            (point)
          (forward-line -1)
          (end-of-line)
          (point)))))

  (defun mbv/yaml-separedit-common-indent (beg end)
    "Return minimum indentation in YAML region between BEG and END."
    (save-excursion
      (goto-char beg)
      (let (indent)
        (while (<= (point) end)
          (unless (looking-at-p yaml-blank-line-re)
            (setq indent (if indent
                             (min indent (current-indentation))
                           (current-indentation))))
          (forward-line 1))
        (or indent 0))))

  (defun mbv/yaml-separedit-key-dwim ()
    "Edit current YAML key with `separedit'.

Tree values open only child lines, deindented to column zero.
Scalar and block-scalar values include current key line in edit buffer."
    (interactive)
    (unless (derived-mode-p 'yaml-mode)
      (user-error "Not in yaml-mode"))
    (save-excursion
      (beginning-of-line)
      (let* ((tree-p (mbv/yaml-separedit-tree-value-line-p))
             (beg (if tree-p
                      (mbv/yaml-separedit-first-child-beg)
                    (line-beginning-position)))
             (end (mbv/yaml-separedit-subtree-end-pos))
             (indent (mbv/yaml-separedit-common-indent beg end)))
        (separedit-dwim
         (list :beginning beg
               :end end
               :lang-mode 'yaml-mode
               :indent-line1 t
               :indent-length indent
               :regexps (list :straight t))))))

  (map! :map yaml-mode-map
        :localleader
        :desc "Edit YAML key value" "'" #'mbv/yaml-separedit-key-dwim))

