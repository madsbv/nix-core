;;; emacs.el -*- lexical-binding: t; -*-
;;
;; Generic Emacs internals: GC tuning, server, and modifier rebindings.

(setopt gcmh-idle-delay 'auto
        gcmh-low-cons-threshold (* 1024 1024)           ;; Default value 800000
        gcmh-high-cons-threshold (* 256 1024 1024)      ;; Default value 33554432
        ;; Equals the value of /proc/sys/fs/pipe-max-size; docs say not to exceed this.
        read-process-output-max (* 1024 1024))

;; From https://www.reddit.com/r/emacs/comments/14c4l8j/way_to_make_emacs_feel_smoother/
;; Optimum chunk size is a little over the typical number of buffer characters
;; that fit in a window (~100 chars/line, ~300 lines, factor 2).
(setopt jit-lock-stealth-time 1.25
        jit-lock-chunk-size (* 100 300 2))

;; Leaves can set `mine-disable-server' in init-extra.el to skip the server
;; (e.g. WSL2, where emacsclient does not cooperate with Windows).
(unless (bound-and-true-p mine-disable-server)
  (server-start))

(map! "s-%" #'query-replace
      "C-s-%" #'query-replace-regexp)

;; --- Zellij/Alacritty launcher ----------------------------------------------

(defun mbv/open-here-in-zellij ()
  "Open the current file's directory (or `default-directory') in Zellij.
If a Zellij session is running, add it as a new tab there (asking which one when
several are running). Otherwise start a new Alacritty window running Zellij."
  (interactive)
  (let* ((dir (expand-file-name
               (if buffer-file-name
                   (file-name-directory buffer-file-name)
                 default-directory)))
         (sessions (with-temp-buffer
                     (when (zerop (call-process "zellij" nil t nil
                                                "list-sessions" "--no-formatting" "--short"))
                       (split-string (buffer-string) "\n" t)))))
    (if sessions
        (let* ((session (if (cdr sessions)
                            (completing-read "Zellij session: " sessions nil t)
                          (car sessions)))
               ;; `zellij action' targets the session named in ZELLIJ_SESSION_NAME.
               (process-environment
                (cons (format "ZELLIJ_SESSION_NAME=%s" session) process-environment)))
          (call-process "zellij" nil nil nil "action" "new-tab" "--cwd" dir))
      (start-process "alacritty" nil "alacritty"
                     "--working-directory" dir "-e" "zellij"))))

(map! :leader
      :n "o C-t" #'mbv/open-here-in-zellij)
