;;; sops.el -*- lexical-binding: t; -*-
;;
;; Transparent editing of SOPS-encrypted files (*.enc.yaml, *.sops.*): decrypt
;; on read, encrypt on write. Uses the same `file-name-handler-alist' pattern as
;; `epa-file' (GPG) and `jka-compr' (gzip). Requires `sops' on PATH.
;;
;; The age recipient comes from, in order: `mbv/sops-age-public-key' (literal
;; string), `mbv/sops-age-public-key-file', or sops' own .sops.yaml discovery.
;; Auto-save and backups are disabled for matched files so plaintext cannot
;; leak into #file# or ~ copies.

(defvar mbv/sops-age-public-key nil
  "age public key string (e.g. \"age1...\") for SOPS encryption.
When non-nil, passed as --age recipient to `sops --encrypt'.
Can be overridden per-directory via .dir-locals.el.")

(defvar mbv/sops-age-public-key-file "~/.config/sops/age/public-key.txt"
  "Path to a file containing an age public key for SOPS encryption.
Used when `mbv/sops-age-public-key' is nil.
Can be overridden per-directory via .dir-locals.el.")

;; Strings and nil are safe as dir-local values.
(put 'mbv/sops-age-public-key      'safe-local-variable #'string-or-null-p)
(put 'mbv/sops-age-public-key-file 'safe-local-variable #'string-or-null-p)

(defvar mbv/sops-file-regexp "\\(\\.sops\\|\\(\\.enc\\|\\.sops\\)\\.[a-zA-Z0-9]+\\)\\'"
  "Regexp matching filenames to handle with SOPS decrypt/encrypt.
Matches: *.sops  *.enc.<ext>  *.sops.<ext>")

(defvar mbv/sops-program "sops"
  "Path to the sops binary.")

;; --- Internal helpers ---

(defun mbv/sops--run-real-handler (operation args)
  "Call OPERATION with ARGS bypassing the SOPS handler (prevents re-entrancy)."
  (let ((inhibit-file-name-handlers
         (cons #'mbv/sops-handler
               (and (eq inhibit-file-name-operation operation)
                    inhibit-file-name-handlers)))
        (inhibit-file-name-operation operation))
    (apply operation args)))

(defun mbv/sops--age-recipient ()
  "Return the age public key to use for encryption, or nil.
Checks `mbv/sops-age-public-key', then `mbv/sops-age-public-key-file'.
Returns nil when neither is set, letting sops fall back to .sops.yaml."
  (cond
   ((and (boundp 'mbv/sops-age-public-key)
         (stringp mbv/sops-age-public-key)
         (not (string-empty-p mbv/sops-age-public-key)))
    mbv/sops-age-public-key)
   ((and (boundp 'mbv/sops-age-public-key-file)
         (stringp mbv/sops-age-public-key-file)
         (file-readable-p mbv/sops-age-public-key-file))
    (string-trim (with-temp-buffer
                   (insert-file-contents mbv/sops-age-public-key-file)
                   (buffer-string))))
   (t nil)))

;; --- Decrypt on read ---

(defun mbv/sops-insert-file-contents (file &optional visit beg end replace)
  "Decrypt FILE with sops and insert the plaintext into the current buffer."
  (barf-if-buffer-read-only)
  (setq file (expand-file-name file))
  (let* (;; file-local-copy handles remote (TRAMP) paths; for local files it
         ;; returns nil and we use the file directly.
         (local-copy (condition-case nil
                         (mbv/sops--run-real-handler #'file-local-copy (list file))
                       (error nil)))
         (local-file (or local-copy file))
         (out-buf    (generate-new-buffer " *mbv/sops-decrypt*"))
         (err-file   (make-temp-file "mbv-sops-err"))
         exit-code plaintext)
    (when visit (setq buffer-file-name file))
    (unwind-protect
        (progn
          (setq exit-code
                (call-process mbv/sops-program nil
                              (list out-buf err-file)
                              nil
                              "--decrypt" local-file))
          (if (zerop exit-code)
              (progn
                (setq plaintext (with-current-buffer out-buf (buffer-string)))
                (let ((inhibit-read-only t))
                  (if replace
                      (progn (delete-region (point-min) (point-max))
                             (insert plaintext))
                    (save-excursion (insert plaintext))))
                (when visit (set-visited-file-modtime)))
            ;; "sops metadata not found" means no sops envelope yet (new or empty
            ;; file): report file-missing so find-file opens an empty buffer.
            ;; Other failures surface as file-error.
            (let ((err-msg (with-temp-buffer
                             (insert-file-contents-literally err-file)
                             (string-trim (buffer-string)))))
              (signal (if (or (not (file-exists-p local-file))
                              (string-match-p "sops metadata not found" err-msg))
                          'file-missing
                        'file-error)
                      (list "Opening input file" err-msg file)))))
      (kill-buffer out-buf)
      (when (file-exists-p err-file) (delete-file err-file))
      (when (and local-copy (file-exists-p local-copy)) (delete-file local-copy)))
    ;; insert-file-contents contract: (filename characters-inserted)
    (list file (length (or plaintext "")))))

;; --- Encrypt on write ---

(defun mbv/sops-write-region (start end file &optional append visit lockname mustbenew)
  "Encrypt buffer region START..END and write ciphertext to FILE via sops."
  (when append
    (error "mbv/sops: append to encrypted files is not supported"))
  (setq file (expand-file-name file))
  ;; Keep the original extension on temp files so sops can infer the format.
  (let* ((ext       (concat "." (file-name-extension file)))
         (temp-plain (make-temp-file "mbv-sops-plain" nil ext))
         (temp-enc   (make-temp-file "mbv-sops-enc"   nil ext))
         (err-file   (make-temp-file "mbv-sops-err"))
         (recipient  (mbv/sops--age-recipient))
         exit-code)
    (unwind-protect
        (progn
          ;; 1. Write plaintext to a temp file.
          (mbv/sops--run-real-handler #'write-region
                                      (list start end temp-plain nil 'quiet))
          ;; 2. Encrypt.
          (setq exit-code
                (apply #'call-process
                       mbv/sops-program nil
                       (list nil err-file)
                       nil
                       `(,@(when recipient (list "--age" recipient))
                         "--encrypt" "--output" ,temp-enc ,temp-plain)))
          (unless (zerop exit-code)
            (signal 'file-error
                    (list "SOPS encryption failed"
                          (with-temp-buffer
                            (insert-file-contents-literally err-file)
                            (string-trim (buffer-string)))
                          file)))
          ;; 3. Move the ciphertext to the destination.
          (mbv/sops--run-real-handler #'rename-file (list temp-enc file t))
          (setq temp-enc nil))           ; owned by destination now
      (when (file-exists-p temp-plain) (delete-file temp-plain))
      (when (and temp-enc (file-exists-p temp-enc)) (delete-file temp-enc))
      (when (file-exists-p err-file) (delete-file err-file)))
    ;; Mirror write-region visit semantics.
    (cond ((eq visit t)
           (setq buffer-file-name file)
           (set-visited-file-modtime))
          ((stringp visit)
           (setq buffer-file-name visit)
           (set-visited-file-modtime)))
    (when (or (eq visit t) (eq visit nil) (stringp visit))
      (message "Wrote %s" file))))

;; --- Dispatch ---

(put 'insert-file-contents 'mbv/sops #'mbv/sops-insert-file-contents)
(put 'write-region         'mbv/sops #'mbv/sops-write-region)

(defun mbv/sops-handler (operation &rest args)
  "File name handler dispatching SOPS decrypt/encrypt for OPERATION with ARGS."
  (save-match-data
    (let ((op (get operation 'mbv/sops)))
      (if op
          (apply op args)
        (mbv/sops--run-real-handler operation args)))))

;; --- Registration ---

;; `safe-magic t' keeps the handler from firing for remote (TRAMP) paths.
(put 'mbv/sops-handler 'safe-magic t)
;; Only these two operations are intercepted; the rest fall through.
(put 'mbv/sops-handler 'operations '(insert-file-contents write-region))

(push (cons mbv/sops-file-regexp #'mbv/sops-handler) file-name-handler-alist)

;; --- No plaintext leaking via auto-save or backup ---

(defun mbv/sops--disable-auto-save-and-backup ()
  "Disable auto-save and backups for the current SOPS-encrypted buffer."
  (when (and buffer-file-name
             (string-match-p mbv/sops-file-regexp buffer-file-name))
    (auto-save-mode -1)
    (setq-local make-backup-files nil)))

(add-hook 'find-file-hook #'mbv/sops--disable-auto-save-and-backup)
