;;; flylint-tests.el --- Flylint regression tests  -*- lexical-binding: t; -*-

;; Copyright (C) 2019  Naoya Yamashita

;; Author: Naoya Yamashita <conao3@gmail.com>
;; Maintainer: Naoya Yamashita <conao3@gmail.com>
;; URL: https://github.com/conao3/flylint.el

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the Affero GNU General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;; This program is distributed in the hope that it will be useful, but
;; WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the Affero
;; GNU General Public License for more details.

;; You should have received a copy of the Affero GNU General Public
;; License along with this program.  If not, see
;; <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Exercise Flylint against real subprocesses.

;;; Code:

(require 'ert)
(require 'flylint)

(defmacro flylint-tests--with-checker (command parser &rest body)
  "Register COMMAND and PARSER for text buffers while executing BODY."
  (declare (indent 2) (debug t))
  `(let ((flylint--checkers nil)
         (flylint-delay 60))
     (flylint-register-checker 'test ,command ,parser '(text-mode))
     ,@body))

(defun flylint-tests--wait (predicate)
  "Wait at most five seconds for PREDICATE and assert success."
  (let ((deadline (+ (float-time) 5)))
    (while (and (not (funcall predicate)) (< (float-time) deadline))
      (accept-process-output nil 0.02))
    (should (funcall predicate))))

(defun flylint-tests--parse (output)
  "Return a diagnostic when OUTPUT contains the demo issue."
  (when (string-match-p "日本語 WARN" output)
    (list (flylint-error-new 2 5 'warning "Remove WARN"))))

(ert-deftest flylint-tests-check-unsaved-narrowed-unicode ()
  (flylint-tests--with-checker '("cat") #'flylint-tests--parse
    (with-temp-buffer
      (text-mode)
      (insert "heading\n日本語 WARN\nfooter")
      (narrow-to-region 1 8)
      (flylint-mode 1)
      (flylint-check-buffer)
      (let ((output (process-buffer flylint--process)))
        (flylint-tests--wait (lambda () (null flylint--process)))
        (should-not (buffer-live-p output)))
      (should (= (point-max) 8))
      (should-not buffer-file-name)
      (let ((overlay (car flylint--overlays)))
        (should (equal (overlay-get overlay 'help-echo) "Remove WARN"))
        (save-restriction
          (widen)
          (should (equal (buffer-substring (overlay-start overlay)
                                          (overlay-end overlay))
                         "WARN"))))
      (flylint-mode -1)
      (should-not flylint--overlays)
      (should-not (overlays-in 1 (buffer-size))))))

(ert-deftest flylint-tests-edit-replaces-in-flight-check ()
  (let ((calls nil))
    (flylint-tests--with-checker '("cat")
        (lambda (output)
          (push output calls)
          (flylint-tests--parse output))
      (with-temp-buffer
        (text-mode)
        (flylint-mode 1)
        (insert "heading\n日本語 WARN")
        (flylint-check-buffer)
        (let* ((old flylint--process)
               (output (process-buffer old))
               (flylint-delay 0.01))
          (erase-buffer)
          (insert "fixed")
          (should-not (process-live-p old))
          (should-not (buffer-live-p output))
          (flylint-tests--wait (lambda () (equal calls '("fixed"))))
          (should-not flylint--timer)
          (should-not flylint--process)
          (should-not flylint--overlays))))))

(ert-deftest flylint-tests-disable-removes-all-owned-resources ()
  (flylint-tests--with-checker '("cat") #'flylint-tests--parse
    (with-temp-buffer
      (text-mode)
      (insert "heading\n日本語 WARN")
      (dotimes (_ 3)
        (flylint-mode 1)
        (flylint-check-buffer)
        (flylint-tests--wait (lambda () flylint--overlays))
        (let ((overlay (car flylint--overlays)))
          (flylint-mode -1)
          (should-not (overlay-buffer overlay)))
        (flylint-mode 1)
        (let ((timer flylint--timer))
          (flylint-mode -1)
          (should-not (memq timer timer-list)))
        (flylint-mode 1)
        (flylint-check-buffer)
        (let* ((process flylint--process)
               (output (process-buffer process))
               (input-file (process-get process 'flylint-input-file)))
          (should (file-exists-p input-file))
          (flylint-mode -1)
          (should-not (process-live-p process))
          (should-not (buffer-live-p output))
          (should-not (file-exists-p input-file)))
        (should-not flylint--timer)
        (should-not flylint--process)
        (should-not flylint--overlays)
        (should-not (memq #'flylint--schedule after-change-functions))))))

(ert-deftest flylint-tests-buffers-survive-reload-independently ()
  (flylint-tests--with-checker '("cat") #'flylint-tests--parse
    (let ((other (generate-new-buffer " *flylint test*")))
      (unwind-protect
          (with-temp-buffer
            (text-mode)
            (insert "heading\n日本語 WARN")
            (flylint-mode 1)
            (flylint-check-buffer)
            (with-current-buffer other
              (text-mode)
              (insert "heading\n日本語 WARN")
              (flylint-mode 1)
              (flylint-check-buffer))
            (let* ((process flylint--process)
                   (output (process-buffer process))
                   (load-file (locate-library "flylint")))
              (load load-file nil t)
              (fundamental-mode)
              (should-not (process-live-p process))
              (should-not (buffer-live-p output))
              (should-not flylint-mode))
            (with-current-buffer other
              (flylint-tests--wait (lambda () flylint--overlays))
              (flylint-check-buffer)
              (let* ((process flylint--process)
                     (output (process-buffer process)))
                (kill-buffer other)
                (should-not (process-live-p process))
                (should-not (buffer-live-p output)))))
        (when (buffer-live-p other)
          (kill-buffer other))))))

(ert-deftest flylint-tests-empty-buffer-and-invalid-location ()
  (flylint-tests--with-checker '("cat")
      (lambda (output)
        (should (equal output ""))
        (list (flylint-error-new 1 nil 'info "Empty input")
              (flylint-error-new 2 1 'warning "Missing line")
              (flylint-error-new 1 0 'warning "Invalid column")))
    (with-temp-buffer
      (text-mode)
      (flylint-mode 1)
      (flylint-check-buffer)
      (flylint-tests--wait (lambda () (null flylint--process)))
      (should (= (length flylint--overlays) 1))
      (let ((overlay (car flylint--overlays)))
        (should (= (overlay-start overlay) 1))
        (should (overlay-get overlay 'before-string))))))

(ert-deftest flylint-tests-ignore-line-after-unterminated-input ()
  (flylint-tests--with-checker '("cat")
      (lambda (_output)
        (list (flylint-error-new 2 1 'warning "Missing line")))
    (with-temp-buffer
      (text-mode)
      (insert "no trailing newline")
      (flylint-mode 1)
      (flylint-check-buffer)
      (flylint-tests--wait (lambda () (null flylint--process)))
      (should-not flylint--overlays))))

(ert-deftest flylint-tests-checker-selection-and-stderr ()
  (flylint-tests--with-checker '("cat") #'flylint-tests--parse
    (flylint-register-checker
     'test '("sh" "-c" "printf '日本語 WARN' >&2; exit 1")
     #'flylint-tests--parse '(text-mode))
    (flylint-register-checker 'missing '("flylint-missing-executable")
                              #'ignore '(text-mode))
    (flylint-register-checker 'wrong-mode '("cat") #'ignore '(emacs-lisp-mode))
    (with-temp-buffer
      (text-mode)
      (insert "heading\n日本語 WARN")
      (flylint-mode 1)
      (flylint-check-buffer)
      (flylint-tests--wait (lambda () (null flylint--process)))
      (should (= (length flylint--overlays) 1))
      (should (equal (overlay-get (car flylint--overlays) 'help-echo)
                     "Remove WARN"))
      (should (= (cl-count 'test flylint--checkers :key #'car) 1)))))

(ert-deftest flylint-tests-large-check-returns-before-checker-reads ()
  (let* ((gate-dir (make-temp-file "flylint-gate-" t))
         (gate (expand-file-name "start; reading" gate-dir))
         (command (list "sh" "-c"
                        "for i in 1 2 3 4 5 6 7 8 9 10; do
                           if test -f \"$1\"; then exec wc -c; fi
                           sleep 0.25
                         done
                         exit 2"
                        "flylint-fixture" gate))
         (size (* 1024 1024))
         bytes-read)
    (unwind-protect
        (flylint-tests--with-checker command
            (lambda (output)
              (setq bytes-read (string-to-number output))
              nil)
          (with-temp-buffer
            (text-mode)
            (insert (make-string size ?a))
            (flylint-mode 1)
            (flylint-check-buffer)
            (should (process-live-p flylint--process))
            (let ((input-file (process-get flylint--process 'flylint-input-file)))
              (should (file-exists-p input-file))
              (should (= (logand (file-modes input-file) #o777) #o600))
              (write-region "" nil gate nil 'quiet)
              (flylint-tests--wait (lambda () (null flylint--process)))
              (should (equal bytes-read size))
              (should-not (file-exists-p input-file)))))
      (delete-directory gate-dir t))))

(ert-deftest flylint-tests-reports-checker-failure-with-stderr ()
  (flylint-tests--with-checker
      '("sh" "-c" "printf 'missing sample configuration\\n' >&2; exit 2")
      (lambda (_output) (ert-fail "Unexpected parser invocation"))
    (with-temp-buffer
      (text-mode)
      (flylint-mode 1)
      (flylint-check-buffer)
      (flylint-tests--wait (lambda () (null flylint--process)))
      (should-not flylint--overlays)
      (with-current-buffer "*Messages*"
        (goto-char (point-max))
        (should (re-search-backward
                 "Flylint test: .*2: missing sample configuration" nil t))))))

(ert-deftest flylint-tests-cleans-input-on-emacs-exit ()
  (let* ((temp-dir (file-name-as-directory (make-temp-file "flylint-exit-" t)))
         (emacs (expand-file-name invocation-name invocation-directory))
         (form
          `(let ((temporary-file-directory ,temp-dir))
             (with-current-buffer (get-buffer-create "*Flylint exit test*")
               (text-mode)
               (insert "unsaved text")
               (flylint-register-checker 'slow '("sh" "-c" "exec sleep 5")
                                         #'ignore '(text-mode))
               (flylint-mode 1)
               (flylint-check-buffer)
               (unless (file-exists-p (process-get flylint--process 'flylint-input-file))
                 (kill-emacs 2))
               (kill-emacs 0)))))
    (unwind-protect
        (progn
          (should (equal 0 (call-process emacs nil nil nil
                                        "-Q" "--batch" "-l" (locate-library "flylint")
                                        "--eval" (prin1-to-string form))))
          (should-not (directory-files temp-dir nil "^flylint-")))
      (delete-directory temp-dir t))))

;; Local Variables:
;; indent-tabs-mode: nil
;; End:

;;; flylint-tests.el ends here
