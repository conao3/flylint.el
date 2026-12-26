;;; flylint.el --- Check buffers with external linters  -*- lexical-binding: t; -*-

;; Copyright (C) 2019  Naoya Yamashita <conao3@gmail.com>

;; Author: Naoya Yamashita <conao3@gmail.com>
;; Maintainer: Naoya Yamashita <conao3@gmail.com>
;; Keywords: lisp lint
;; Version: 0.0.1
;; URL: https://github.com/conao3/flylint.el
;; Package-Requires: ((emacs "24.4"))

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the Affero GNU General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;; This program is distributed in the hope that it will be useful, but
;; WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
;; See the Affero GNU General Public License for more details.

;; You should have received a copy of the Affero GNU General Public
;; License along with this program.
;; If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Register a command and its output parser with `flylint-register-checker',
;; then enable `flylint-mode' in a buffer with a matching major mode.
;; Run `flylint-check-buffer' to check immediately.


;;; Code:

(require 'cl-lib)

(defgroup flylint nil
  "Check buffers with external linters."
  :group 'tools)

(defcustom flylint-delay 0.4
  "Seconds to wait after a buffer change before checking it."
  :type 'number)

(defface flylint-error
  '((t :underline (:style wave :color "red3")))
  "Face for error diagnostics.")

(defface flylint-warning
  '((t :underline (:style wave :color "dark orange")))
  "Face for warning diagnostics.")

(defface flylint-info
  '((t :underline (:style wave :color "royal blue")))
  "Face for informational diagnostics.")

(cl-defstruct (flylint-error
               (:constructor flylint-error-new
                             (line column level message &key checker)))
  "A diagnostic at one-based character coordinates."
  line column level message checker)

(defvar flylint--checkers nil
  "Registered checkers, with newer registrations first.")

(defvar flylint-mode)
(defvar-local flylint--timer nil)
(defvar-local flylint--process nil)
(defvar-local flylint--overlays nil)
(defvar-local flylint--generation nil
  "Unique token invalidated by cleanup, even during a parser callback.")

(defun flylint-register-checker (name command parser modes &optional exit-statuses)
  "Register or replace the checker NAME.
COMMAND is a list containing an executable and its arguments.  Its standard
input receives the entire buffer as UTF-8 without saving the buffer.
PARSER receives the combined standard output and error as a string and
returns diagnostics created with `flylint-error-new'.  Use one-based line
and character column numbers, or nil for the start of the line.
MODES lists the supported major modes, including their derived modes.
EXIT-STATUSES lists the usable exit codes and defaults to (0 1).
The most recent matching registration with an available command takes priority."
  (setq flylint--checkers
        (cons (list name command parser modes (or exit-statuses '(0 1)))
              (assq-delete-all name flylint--checkers))))

(defun flylint--checker ()
  "Return the best available checker for the current buffer."
  (cl-find-if
   (lambda (checker)
     (and (apply #'derived-mode-p (nth 3 checker))
          (executable-find (car (nth 1 checker)))))
   flylint--checkers))

(defun flylint--clear-overlays ()
  "Delete all Flylint overlays in the current buffer."
  (mapc #'delete-overlay flylint--overlays)
  (setq flylint--overlays nil))

(defun flylint--release (output input-file)
  "Remove temporary OUTPUT and INPUT-FILE for a completed check."
  (when (buffer-live-p output)
    (kill-buffer output))
  (when input-file
    (delete-file input-file)))

(defun flylint--cancel ()
  "Cancel the current buffer's pending check and discard its output."
  (when flylint--timer
    (cancel-timer flylint--timer)
    (setq flylint--timer nil))
  (when flylint--process
    (let ((process flylint--process))
      (setq flylint--process nil)
      (set-process-sentinel process #'ignore)
      (unwind-protect
          (delete-process process)
        (flylint--release (process-buffer process)
                          (process-get process 'flylint-input-file))))))

(defun flylint--shutdown ()
  "Cancel running Flylint checks before Emacs exits."
  (dolist (buffer (buffer-list))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (when flylint--process
          (flylint--cancel))))))

(defun flylint--cleanup ()
  "Clear diagnostics and stop the current check."
  (setq flylint--generation (list nil))
  (flylint--cancel)
  (flylint--clear-overlays))

(defun flylint--add-overlay (diagnostic)
  "Place an overlay for DIAGNOSTIC in the current buffer."
  (let ((line (flylint-error-line diagnostic))
        (column (or (flylint-error-column diagnostic) 1))
        (face (cdr (assq (flylint-error-level diagnostic)
                        '((error . flylint-error)
                          (warning . flylint-warning)
                          (info . flylint-info))))))
    (when (and (integerp line) (> line 0)
               (integerp column) (> column 0) face)
      (save-excursion
        (goto-char (point-min))
        (when (and (zerop (forward-line (1- line))) (bolp))
          (let* ((end-of-line (line-end-position))
                 (start (min end-of-line (+ (point) (1- column))))
                 (end (progn
                        (goto-char start)
                        (skip-syntax-forward "w_" end-of-line)
                        (max (point) (min end-of-line (1+ start)))))
                 (overlay (make-overlay start end)))
            (overlay-put overlay 'face face)
            (overlay-put overlay 'help-echo (flylint-error-message diagnostic))
            (when (= start end)
              (overlay-put overlay 'before-string
                           (propertize " " 'face face)))
            (push overlay flylint--overlays)))))))

(defun flylint--report-failure (name event output)
  "Report checker NAME's failure EVENT with the first line of OUTPUT."
  (let ((status (replace-regexp-in-string "\n" "" event)))
    (if (string-match "[^\r\n]+" output)
        (message "Flylint %s: %s: %s" name status
                 (truncate-string-to-width (match-string 0 output) 200))
      (message "Flylint %s: %s" name status))))

(defun flylint--publish (process output event)
  "Parse diagnostics from PROCESS in OUTPUT or report failure EVENT."
  (let ((generation flylint--generation)
        (tick (process-get process 'flylint-tick))
        (name (process-get process 'flylint-checker)))
    (when (and flylint-mode (= tick (buffer-chars-modified-tick)))
      (condition-case err
          (let ((text (with-current-buffer output (buffer-string))))
            (if (and (eq (process-status process) 'exit)
                     (memq (process-exit-status process)
                           (process-get process 'flylint-exit-statuses)))
                (let ((diagnostics
                       (save-excursion
                         (save-restriction
                           (funcall (process-get process 'flylint-parser) text)))))
                  (when (and flylint-mode
                             (= tick (buffer-chars-modified-tick))
                             (eq generation flylint--generation))
                    (unless (cl-list-length diagnostics)
                      (error "Parser returned a circular diagnostics list"))
                    (save-restriction
                      (widen)
                      (dolist (diagnostic diagnostics)
                        ;; A matching type tag alone does not guarantee
                        ;; that the slots through MESSAGE are present.
                        (when (and (flylint-error-p diagnostic)
                                   (>= (length diagnostic) 5))
                          (flylint--add-overlay diagnostic))))))
              (flylint--report-failure name event text)))
        (error
         (when (eq generation flylint--generation)
           (flylint--clear-overlays)
           (message "Flylint %s: %s" name (error-message-string err))))))))

(defun flylint--finish (process event)
  "Publish diagnostics from PROCESS after its terminal EVENT."
  (when (memq (process-status process) '(exit signal failed))
    (let ((source (process-get process 'flylint-source))
          (output (process-buffer process))
          (input-file (process-get process 'flylint-input-file)))
      (unwind-protect
          (when (buffer-live-p source)
            (with-current-buffer source
              (when (eq process flylint--process)
                (setq flylint--process nil)
                (flylint--publish process output event))))
        (flylint--release output input-file)))))

(defun flylint--start (checker)
  "Run CHECKER against a snapshot of the current buffer."
  (cl-destructuring-bind (name command parser _modes exit-statuses) checker
    (let ((source (current-buffer))
          (tick (buffer-chars-modified-tick))
          (output (generate-new-buffer " *flylint output*"))
          (shell (executable-find "sh"))
          (coding-system-for-read 'utf-8-unix)
          (coding-system-for-write 'utf-8-unix)
          (process-connection-type nil)
          input-file process)
      (condition-case err
          (save-restriction
            (widen)
            (when shell
              (setq input-file (make-temp-file "flylint-"))
              (let (write-region-annotate-functions buffer-file-format)
                (write-region (point-min) (point-max) input-file nil 'quiet))
              (setq command (append (list shell "-c" "exec \"$@\" < \"$0\"" input-file
                                          (executable-find (car command)))
                                    (cdr command))))
            (let ((inhibit-quit t))
              (setq process (apply #'start-process "flylint" output command))
              (setq flylint--process process)
              (set-process-query-on-exit-flag process nil)
              (process-put process 'flylint-source source)
              (process-put process 'flylint-tick tick)
              (process-put process 'flylint-checker name)
              (process-put process 'flylint-parser parser)
              (process-put process 'flylint-exit-statuses exit-statuses)
              (process-put process 'flylint-input-file input-file)
              (set-process-sentinel process #'flylint--finish)
              (add-hook 'kill-emacs-hook #'flylint--shutdown))
            (unless input-file
              (process-send-region process (point-min) (point-max))
              (when (process-live-p process)
                (process-send-eof process))))
        (quit
         (if process
             (when (eq process flylint--process)
               (flylint--cancel))
           (flylint--release output input-file))
         (signal (car err) (cdr err)))
        (error
         (cond
          ((not process)
           (flylint--release output input-file)
           (message "Flylint %s: %s" name (error-message-string err)))
          ((and (eq process flylint--process) (process-live-p process))
           (flylint--cancel)
           (message "Flylint %s: %s" name (error-message-string err)))))))))

(defun flylint-check-buffer ()
  "Check the current buffer immediately when Flylint mode is enabled."
  (interactive)
  (when flylint-mode
    (flylint--cleanup)
    (let ((checker (flylint--checker)))
      (when checker
        (flylint--start checker)))))

(defun flylint--navigate (count)
  "Move COUNT diagnostic locations, wrapping within the accessible buffer."
  (unless (zerop count)
    (let* ((here (point))
           (starts
            (sort
             (delete-dups
              (cl-loop for overlay in flylint--overlays
                       for start = (overlay-start overlay)
                       when (and start (<= (point-min) start (point-max)))
                       collect start))
             #'<)))
      (unless starts
        (user-error "No Flylint diagnostics in the accessible buffer"))
      (let* ((index (cl-count-if
                     (if (> count 0)
                         (lambda (start) (<= start here))
                       (lambda (start) (< start here)))
                     starts))
             (offset (if (> count 0) (1- count) count))
             (target (nth (mod (+ index offset) (length starts)) starts))
             (messages
              (cl-loop for overlay in flylint--overlays
                       for text = (overlay-get overlay 'help-echo)
                       when (and (equal (overlay-start overlay) target) text)
                       collect (format "%s" text))))
        (goto-char target)
        (message "%s" (if messages
                          (mapconcat #'identity (nreverse messages) "; ")
                        "Flylint diagnostic"))))))

;;;###autoload
(defun flylint-next-error (&optional count)
  "Move to the next Flylint diagnostic and show its message.
Move forward COUNT distinct locations, defaulting to one.
A negative COUNT moves backward.  Wrap within the accessible buffer."
  (interactive "p")
  (flylint--navigate (or count 1)))

;;;###autoload
(defun flylint-previous-error (&optional count)
  "Move to the previous Flylint diagnostic and show its message.
Move backward COUNT distinct locations, defaulting to one.
A negative COUNT moves forward.  Wrap within the accessible buffer."
  (interactive "p")
  (flylint--navigate (- (or count 1))))

(defun flylint--check-buffer (buffer)
  "Start the deferred check in BUFFER."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq flylint--timer nil)
      (flylint-check-buffer))))

(defun flylint--schedule (&rest change)
  "Discard diagnostics after CHANGE and schedule a check."
  (ignore change)
  (flylint--cleanup)
  (setq flylint--timer
        (run-at-time flylint-delay nil #'flylint--check-buffer (current-buffer))))

;;;###autoload
(define-minor-mode flylint-mode
  "Check the current buffer and highlight diagnostics as you edit."
  :lighter " Flylint"
  (if flylint-mode
      (progn
        (add-hook 'after-change-functions #'flylint--schedule nil t)
        (add-hook 'change-major-mode-hook #'flylint--cleanup nil t)
        (add-hook 'kill-buffer-hook #'flylint--cleanup nil t)
        (flylint--schedule))
    (remove-hook 'after-change-functions #'flylint--schedule t)
    (remove-hook 'change-major-mode-hook #'flylint--cleanup t)
    (remove-hook 'kill-buffer-hook #'flylint--cleanup t)
    (flylint--cleanup)))

(provide 'flylint)

;; Local Variables:
;; indent-tabs-mode: nil
;; End:

;;; flylint.el ends here
