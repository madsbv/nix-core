;;; ui.el -*- lexical-binding: t; -*-
;;
;; Generic UI configuration (shared across every machine).

;; Fleet color scheme (molokai) is the default in core's color-scheme module.
(setopt doom-molokai-brighter-comments t
        doom-molokai-brighter-modeline t
        doom-theme 'doom-molokai)

;; enable word-wrap (almost) everywhere
(+global-word-wrap-mode +1)

(setq display-line-numbers-type 'visual)

(setopt uniquify-buffer-name-style 'post-forward-angle-brackets)
;; doom's `persp-mode' activation disables uniquify, which it says breaks it.
;; Re-apply our value after persp's hook so the override sticks.
(add-hook! 'doom-init-ui-hook
  :append
  (lambda ()
    (require 'uniquify)
    (setq uniquify-buffer-name-style 'post-forward-angle-brackets)))

(menu-bar-mode -1)

(setopt diff-hl-update-async nil)

;; --- Workspace tab bar ------------------------------------------------------
;; Shows workspaces permanently in the tab bar instead of popping them up.

(custom-set-faces!
  '(+workspace-tab-face-base :inherit default :family "Jost" :height 113)
  '(+workspace-tab-face :inherit (lazy-highlight +workspace-tab-face-base))
  '(+workspace-tab-selected-face :inherit (highlight +workspace-tab-face-base)))

(after! persp-mode
  (defun workspaces-formatted ()
    (let* ((names (or (+workspace-list-names) nil))
           (current-name (+workspace-current-name))
           (str (mapconcat
                 #'identity
                 (cl-loop for name in names
                          for i to (length names)
                          collect
                          (concat
                           (propertize (format " %d" (1+ i)) 'face
                                       `(:inherit ,(if (equal current-name name)
                                                       '+workspace-tab-selected-face
                                                     '+workspace-tab-face)
                                         :weight bold))
                           (propertize (format " %s " name) 'face
                                       (if (equal current-name name)
                                           '+workspace-tab-selected-face
                                         '+workspace-tab-face))))
                 " ")))
      ;; replacement for the removed `+doom-dashboard--center'
      (concat (make-string (max 0 (/ (- (frame-width) (length str)) 2)) ?\s)
              str)))

  (defun hy/invisible-current-workspace ()
    "The tab bar doesn't update when only faces change (i.e. the
current workspace), so we invisibly print the current workspace
name as well to trigger updates."
    (propertize (safe-persp-name (get-current-persp)) 'invisible t))

  (customize-set-variable 'tab-bar-format '(workspaces-formatted tab-bar-format-align-right hy/invisible-current-workspace))

  ;; Don't announce workspace switches/renames/deletes; the tab bar shows them.
  (advice-add #'+workspace/display :override #'ignore)
  (advice-add #'+workspace-message :override #'ignore))

;; Needs to run after startup, or it breaks the frame size.
(run-at-time nil nil (cmd! (tab-bar-mode +1)))
