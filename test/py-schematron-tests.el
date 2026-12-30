;;; py-schematron-tests.el --- Tests of py-schematron.el  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later
;; Copyright (C) 2026 Nicolas Vaughan <nicolasvaughan@proton.me>
;; This file is part of py-schematron.el.  See the LICENSE file for details.

;;; Commentary:

;; Run from the repository's top folder:
;;
;;   PYSCH_PYTHON=~/.venvs/schematron/bin/python JING=jing \
;;     FLYCHECK_DIR=~/.emacs.d/straight/build/flycheck PYSCH_TRANG=trang \
;;     emacs --batch -Q -L . -l test/py-schematron-tests.el \
;;     -f ert-run-tests-batch-and-exit
;;
;; The first group of tests reads the programs' output and needs nothing
;; else.  The second runs the real py-schematron.py (and jing, when JING
;; is set) through Flymake, on documents written to a temporary folder;
;; those tests are skipped unless PYSCH_PYTHON names a Python with
;; saxonche and lxml.  The package's py-schematron.py is copied there
;; too, so its download cache stays out of the repository.  The
;; Flycheck tests need FLYCHECK_DIR (a folder with flycheck.el), and the
;; nxml ones PYSCH_TRANG (trang's command line).

;;; Code:

(require 'jka-compr)   ; (its temporary-file template is set on loading: not inside a test)

(defconst pysch-test--word-pattern "(\\p{L}|\\p{N}|\\p{P}|\\p{S})+"
  "TEI's pattern for teidata.word, as trang writes it.")


(require 'ert)
(require 'cl-lib)
(require 'lisp-mnt)
(require 'nxml-mode)
(require 'rng-valid)
(require 'rng-nxml)
(eval-and-compile
  (add-to-list 'load-path
               (expand-file-name ".." (file-name-directory
                                       (or load-file-name byte-compile-current-file)))))
(require 'py-schematron)

(defconst pysch-test--repo
  (expand-file-name ".." (file-name-directory (or load-file-name buffer-file-name)))
  "The repository's top folder, with py-schematron.el and py-schematron.py.")


;;;; Reading the output

(ert-deftest pysch-severity ()
  (should (eq (py-schematron--severity "") :error))
  (should (eq (py-schematron--severity nil) :error))
  (should (eq (py-schematron--severity " Warning ") :warning))
  (should (eq (py-schematron--severity "info") :note))
  (should (eq (py-schematron--severity "fatal") :error)))

(ert-deftest pysch-json-items ()
  (let* ((json (json-parse-string
                "{\"version\":\"1.15\",\"source\":{\"path\":\"/s.rng\",\"type\":\"rng\"},
                  \"documents\":[{\"file\":\"d.xml\",
                   \"violations\":[{\"pattern\":\"p1\",\"role\":\"\",\"message\":\"M …\",\"text\":\"M x\",\"line\":4},
                                   {\"pattern\":\"\",\"role\":\"warning\",\"message\":\"W\",\"text\":\"\",\"line\":null}],
                   \"xpath_errors\":[{\"message\":\"\",\"context\":\"tei:p\",\"error\":\"XPTY0004\",\"nodes\":3}]}]}"
                :null-object nil :false-object nil))
         (items (py-schematron--json-items json)))
    (should (= (length items) 3))
    (should (equal (plist-get (nth 0 items) :message) "M x"))
    (should (equal (plist-get (nth 0 items) :code) "p1"))
    (should (= (plist-get (nth 0 items) :line) 4))
    (should (equal (plist-get (nth 1 items) :message) "W"))
    (should (eq (plist-get (nth 1 items) :type) :warning))
    (should (null (plist-get (nth 1 items) :code)))
    (should (null (plist-get (nth 1 items) :line)))
    (should (string-match-p "1 rule(s) failed.*(no message) \\[tei:p\\]: XPTY0004 (3 nodes)"
                            (replace-regexp-in-string "\n" " " (plist-get (nth 2 items) :message))))))

(ert-deftest pysch-malformed ()
  (let ((items (py-schematron--malformed-items
                "Opening and ending tag mismatch: notde line 3 and p, line 4, column 5" 4)))
    (should (equal (mapcar (lambda (i) (plist-get i :line)) items) '(4 3)))
    (should (string-match-p "<notde> opened here is never closed: the next end tag is </p> (line 4)"
                            (plist-get (nth 1 items) :message))))
  (should (= 1 (length (py-schematron--malformed-items "Premature end of data" 9)))))

(ert-deftest pysch-jing-items ()
  (let* ((out "/tmp/a/d.xml:5:12: error: element \"bogus\" not allowed here\n/tmp/a/other.xml:1:1: error: x\n/tmp/a/d.xml:7:3: fatal: The element type \"p\" must be terminated\n")
         (all (py-schematron--jing-items out "/tmp/a/d.xml"))
         (some (py-schematron--jing-items out "/tmp/a/d.xml" t)))
    (should (equal (mapcar (lambda (i) (plist-get i :line)) all) '(5 7)))
    (should (= (plist-get (car all) :col) 11))
    (should (equal (plist-get (car all) :origin) "RelaxNG"))
    (should (= (length some) 1))))

(ert-deftest pysch-jing-result ()
  "A broken schema is one error on line 1; a plain failure, a warning."
  (let* ((doc "/tmp/a/d.xml")
         (broken (py-schematron--jing-result
                  1 "/tmp/a/s.rng:8607:29: error: duplicate attribute \"type\"\n/tmp/a/s.rng:9:1: error: y\n" doc))
         (invalid (py-schematron--jing-result 1 "/tmp/a/d.xml:5:12: error: element \"bogus\" not allowed here\n" doc))
         (failed (py-schematron--jing-result 1 "fatal: /tmp/a/s.rng (No such file or directory)\n" doc))
         (crashed (py-schematron--jing-result 2 "" doc)))
    (should (= (length broken) 1))
    (should (null (plist-get (car broken) :line)))
    (should (eq (plist-get (car broken) :type) :error))
    (should (equal (plist-get (car broken) :message)
                   "The RelaxNG schema has errors, so jing could not check the document: s.rng:8607: duplicate attribute \"type\" (and 1 more)"))
    (should (equal (mapcar (lambda (i) (plist-get i :line)) invalid) '(5)))
    (should (string-match-p "jing failed: fatal: .*No such file" (plist-get (car failed) :message)))
    (should (eq (plist-get (car failed) :type) :warning))
    (should (string-match-p "exit code 2, with no message" (plist-get (car crashed) :message)))
    (should-not (py-schematron--jing-result 0 "" doc))))

(ert-deftest pysch-underline ()
  ;; jing's column just after the start tag: from its "<" to the column
  (should (equal (py-schematron--underline "<p>c<bogus/></p>" 12) '(4 . 12)))
  ;; no column: the content, without indentation and trailing spaces
  (should (equal (py-schematron--underline "   <p>a</p>  ") '(3 . 11)))
  (should (equal (py-schematron--underline "") '(0 . 0)))
  ;; a column with no "<" before it
  (should (equal (py-schematron--underline "abc def" 2) '(2 . 7))))

(ert-deftest pysch-regions ()
  "Each problem is marked on its line, in any order, and a line that
is missing, 0 or past the end goes to the first or the last line."
  (with-temp-buffer
    (insert "<a>\n  <b/>\n\n<c x='1'/>")
    (let* ((items (list (list :line 4 :col 9) (list :line 2) (list :line nil)
                        (list :line 0) (list :line 99) (list :line 3)))
           (table (py-schematron--line-bounds items)))
      ;; una sola tabla para todos, en el orden en que llegan
      (should (equal (mapcar (lambda (it) (py-schematron--region it table)) items)
                     '((13 . 22) (7 . 11) (1 . 4) (1 . 4) (13 . 23) (12 . 13)))))))

(ert-deftest pysch-explain-failure ()
  (should (string-match-p "does not have the 'saxonche' library"
                          (py-schematron--explain-failure
                           "ModuleNotFoundError: No module named 'saxonche'" "py")))
  (should (equal (py-schematron--explain-failure
                  "[xml-model] esquema detectado: s.rng\nERROR: no se encuentra s.rng\n" "py")
                 "ERROR: no se encuentra s.rng"))
  (should (equal (py-schematron--explain-failure "" "py")
                 "py-schematron.py failed without a message.")))


(ert-deftest pysch-script-lookup ()
  "The script is found next to this file, through a Straight-style link,
and in the folder above (the layout before 0.3.0)."
  ;; (Straight links the file only on systems with symbolic links)
  (skip-unless (not (eq system-type 'windows-nt)))
  (let* ((root (make-temp-file "pysch-lookup-" t))
         (clone (expand-file-name "repos/pkg/" root))
         (build (expand-file-name "build/pkg/" root))
         (old (expand-file-name "old/" root)))
    (unwind-protect
        (progn
          (make-directory clone t)
          (make-directory build t)
          (make-directory (expand-file-name "emacs" old) t)
          (with-temp-file (expand-file-name "py-schematron.py" clone))
          (with-temp-file (expand-file-name "py-schematron.el" clone))
          (make-symbolic-link (expand-file-name "py-schematron.el" clone)
                              (expand-file-name "py-schematron.el" build))
          (with-temp-file (expand-file-name "py-schematron.py" old))
          (with-temp-file (expand-file-name "emacs/py-schematron.el" old))
          (let ((py-schematron-script nil))
            ;; package-vc, a clone: next to the file
            (let ((py-schematron--directory clone))
              (should (equal (py-schematron--script)
                             (expand-file-name "py-schematron.py" clone))))
            ;; Straight: the build folder, where the .el is a link
            (let ((py-schematron--directory build))
              (should (equal (file-truename (py-schematron--script))
                             (file-truename (expand-file-name "py-schematron.py" clone)))))
            ;; the old layout: the folder above
            (let ((py-schematron--directory (expand-file-name "emacs/" old)))
              (should (equal (py-schematron--script)
                             (expand-file-name "py-schematron.py" old))))
            ;; the setting wins
            (let ((py-schematron-script "~/x.py"))
              (should (equal (py-schematron--script) (expand-file-name "~/x.py"))))))
      (delete-directory root t))))

;;;; With the real programs

(defvar pysch-test--dir nil "Temporary folder of the running test.")

(defconst pysch-test--pi
  "<?xml-model href=\"schema.rng\" type=\"application/xml\" schematypens=\"http://relaxng.org/ns/structure/1.0\"?>")

(defun pysch-test--rng (max)
  "A RelaxNG schema allowing at most MAX p, with a Schematron rule."
  (format "<grammar xmlns=\"http://relaxng.org/ns/structure/1.0\"
         xmlns:sch=\"http://purl.oclc.org/dsdl/schematron\"
         ns=\"http://www.tei-c.org/ns/1.0\">
  <sch:ns prefix=\"tei\" uri=\"http://www.tei-c.org/ns/1.0\"/>
  <start>
    <element name=\"TEI\">
      <sch:pattern id=\"max-p\">
        <sch:rule context=\"tei:TEI\">
          <sch:assert test=\"count(tei:p) le %d\">A <sch:name/> may contain at most %d p, found <sch:value-of select=\"count(tei:p)\"/></sch:assert>
        </sch:rule>
      </sch:pattern>
      <oneOrMore><element name=\"p\">
        <optional><attribute name=\"ed\"><list><oneOrMore><data type=\"token\" datatypeLibrary=\"http://www.w3.org/2001/XMLSchema-datatypes\"><param name=\"pattern\">(\\p{L}|\\p{N}|\\p{P}|\\p{S})+</param></data></oneOrMore></list></attribute></optional>
        <zeroOrMore><choice><text/><element name=\"note\"><text/></element></choice></zeroOrMore></element></oneOrMore>
    </element>
  </start>
</grammar>
" max max))

(defun pysch-test--write (name text)
  "Write TEXT to NAME in the test folder; return its full name."
  (let ((f (expand-file-name name pysch-test--dir)))
    (with-temp-file f (insert text))
    f))

(defun pysch-test--delete-directory (dir)
  "Delete DIR and what is in it.
Windows refuses to delete a folder that a process that just ended, or
a file just closed, still holds for a moment: there, try again for a
few seconds, and in the end leave the folder in the temporary one."
  (let ((tries (if (eq system-type 'windows-nt) 40 1)))
    (while (and (> tries 0) (file-exists-p dir))
      (condition-case err
          (delete-directory dir t)
        (file-error
         (setq tries (1- tries))
         (if (> tries 0)
             (accept-process-output nil 0.1)
           (unless (eq system-type 'windows-nt)
             (signal (car err) (cdr err)))))))))

(defmacro pysch-test--with-env (&rest body)
  "Run BODY with a fresh test folder, the script copied into it."
  (declare (indent 0))
  `(let ((python (getenv "PYSCH_PYTHON")))
     (unless (and python (file-executable-p (expand-file-name python)))
       (ert-skip "PYSCH_PYTHON is not set"))
     (let* ((pysch-test--dir (make-temp-file "pysch-test-" t))
            (temporary-file-directory (file-name-as-directory
                                       (expand-file-name "tmp" pysch-test--dir)))
            (py-schematron-python python)
            (py-schematron-jing (or (getenv "JING") "no-such-jing"))
            (py-schematron-script (expand-file-name "bin/py-schematron.py" pysch-test--dir))
            (py-schematron-live-max-size nil)
            (py-schematron-schema nil)
            (py-schematron-frontend 'flymake)
            (py-schematron-nxml-schema nil)
            (py-schematron-trang (or (and (getenv "PYSCH_TRANG")
                                           (split-string-shell-command (getenv "PYSCH_TRANG")))
                                      "no-such-trang"))
            (py-schematron--trang-warned nil)
            (user-emacs-directory (file-name-as-directory (expand-file-name "emacs.d" pysch-test--dir)))
            (trusted-content (list (file-name-as-directory
                                    (abbreviate-file-name (file-truename pysch-test--dir))))))
       (make-directory temporary-file-directory)
       (make-directory (expand-file-name "bin" pysch-test--dir))
       (copy-file (expand-file-name "py-schematron.py" pysch-test--repo) py-schematron-script)
       (pysch-test--write "schema.rng" (pysch-test--rng 2))
       (unwind-protect (progn ,@body)
         (dolist (b (buffer-list))
           (when (and (buffer-file-name b)
                      (string-prefix-p pysch-test--dir (buffer-file-name b)))
             (with-current-buffer b (set-buffer-modified-p nil))
             (kill-buffer b)))
         (pysch-test--delete-directory pysch-test--dir)))))

(defun pysch-test--wait (pred what &optional secs)
  "Wait until PRED returns non-nil, at most SECS seconds.
WHAT names what is awaited, for the error: a string, or a function that
returns one (called only on time-out)."
  (let ((end (+ (float-time) (or secs 60))))
    (while (not (funcall pred))
      (when (> (float-time) end)
        (error "Timed out waiting for %s" (if (functionp what) (funcall what) what)))
      (accept-process-output nil 0.05))))

(defun pysch-test--check ()
  "Check the current buffer and wait for the result; return the diagnostics."
  (flymake-start nil t)
  (pysch-test--wait (lambda () (and (memq #'py-schematron-flymake (flymake-reporting-backends))
                                   (null py-schematron--run)))
                   "the check")
  (sort (flymake-diagnostics) (lambda (a b) (< (flymake-diagnostic-beg a) (flymake-diagnostic-beg b)))))

(defun pysch-test--open (name)
  "Visit NAME in the test folder, with `py-schematron-mode' on."
  (find-file (expand-file-name name pysch-test--dir))
  (nxml-mode)
  (py-schematron-mode 1)
  (current-buffer))

(defun pysch-test--lines (diags origin)
  "Lines of DIAGS from ORIGIN."
  (sort (mapcar (lambda (d) (line-number-at-pos (flymake-diagnostic-beg d)))
                (seq-filter (lambda (d) (equal (flymake-diagnostic-origin d) origin)) diags))
        #'<))

(defun pysch-test--describe (diags)
  "DIAGS as text, for failure messages."
  (mapconcat (lambda (d) (format "L%d %s [%s] %s" (line-number-at-pos (flymake-diagnostic-beg d))
                                 (flymake-diagnostic-type d) (flymake-diagnostic-origin d)
                                 (flymake-diagnostic-text d)))
             diags "\n"))

(defun pysch-test--visible (diags)
  "Every diagnostic covers at least one character."
  (dolist (d diags)
    (should (< (flymake-diagnostic-beg d) (flymake-diagnostic-end d)))))

(ert-deftest pysch-real-invalid ()
  "Schematron and RelaxNG errors are reported on the offending lines."
  (pysch-test--with-env
    (pysch-test--write "invalid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n<p>b</p>\n<p>c<bogus/></p>\n</TEI>\n"))
    (with-current-buffer (pysch-test--open "invalid.xml")
      (let ((ds (pysch-test--check)))
        (message "%s" (pysch-test--describe ds))
        (should (equal (pysch-test--lines ds "Schematron") '(2)))
        (should (string-match-p "A TEI may contain at most 2 p, found 3"
                                (flymake-diagnostic-text (car ds))))
        (should (equal (flymake-diagnostic-code (car ds)) "max-p"))
        (when (getenv "JING")
          (should (equal (pysch-test--lines ds "RelaxNG") '(5)))
          (let ((d (car (last ds))))
            (should (equal (buffer-substring (flymake-diagnostic-beg d) (flymake-diagnostic-end d))
                           "<bogus/>"))))
        (should (seq-every-p (lambda (d) (eq (flymake-diagnostic-type d) :error)) ds))
        (pysch-test--visible ds)
        ;; nothing left behind: no process, no temporary copy
        (should-not (seq-filter (lambda (p) (string-prefix-p "py-schematron" (process-name p)))
                                (process-list)))
        (should-not (directory-files temporary-file-directory nil "^py-schematron-"))))))

(ert-deftest pysch-real-jing-alongside ()
  "From the second check on, jing starts with the last check's schema,
before py-schematron.py; with a wrong guess, it runs again with the
right schema, and the result is the same."
  (pysch-test--with-env
    (unless (getenv "JING") (ert-skip "JING is not set"))
    (pysch-test--write "invalid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n<p>b</p>\n<p>c<bogus/></p>\n</TEI>\n"))
    ;; otro esquema, que no permite p: la suposición equivocada
    (let ((other (pysch-test--write "other.rng" "<grammar xmlns=\"http://relaxng.org/ns/structure/1.0\" ns=\"http://www.tei-c.org/ns/1.0\"><start><element name=\"TEI\"><empty/></element></start></grammar>\n"))
          started)
      (with-current-buffer (pysch-test--open "invalid.xml")
        (cl-letf* ((start (symbol-function 'py-schematron--start))
                   ((symbol-function 'py-schematron--start)
                    (lambda (run name program args callback)
                      (push (cons name (car (last args 2))) started)
                      (funcall start run name program args callback))))
          (let* ((describe (lambda (ds) (mapcar (lambda (d) (list (line-number-at-pos (flymake-diagnostic-beg d))
                                                                  (flymake-diagnostic-origin d)
                                                                  (flymake-diagnostic-text d)))
                                                ds)))
                 (first (funcall describe (pysch-test--check))))
            (message "%S" first)
            (should (equal (pysch-test--lines (pysch-test--check) "RelaxNG") '(5)))
            ;; 1: py-schematron.py first, then jing; 2: jing first
            (should (equal (mapcar #'car (reverse started))
                           '("py-schematron" "py-schematron-jing" "py-schematron-jing" "py-schematron")))
            (should (string-suffix-p "schema.rng" (cdr (nth 1 started))))
            ;; a wrong guess: jing runs again, with schema.rng, and its
            ;; result alone counts
            (setq started nil
                  py-schematron--last-schema (cons other "rng"))
            (let ((third (funcall describe (pysch-test--check))))
              (should (equal (mapcar #'car (reverse started))
                             '("py-schematron-jing" "py-schematron" "py-schematron-jing")))
              (should (equal (cdr (car started)) (car py-schematron--last-schema)))
              (should (string-suffix-p "schema.rng" (cdr (car started))))
              (should (equal third first)))
            ;; nothing left behind
            (should-not (seq-filter (lambda (p) (string-prefix-p "py-schematron" (process-name p)))
                                    (process-list)))))))))

(ert-deftest pysch-real-typo ()
  "A typo: the error points at the unclosed tag as well."
  (pysch-test--with-env
    (pysch-test--write "typo.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a <notde>x\n</p>\n<p>b</note></p>\n</TEI>\n"))
    (with-current-buffer (pysch-test--open "typo.xml")
      (let ((ds (pysch-test--check)))
        (message "%s" (pysch-test--describe ds))
        (should (memq 3 (pysch-test--lines ds "XML")))
        (should (seq-some (lambda (d) (string-match-p "<notde> opened here is never closed"
                                                      (flymake-diagnostic-text d)))
                          ds))
        (pysch-test--visible ds)))))

(ert-deftest pysch-real-utf-8 ()
  "The program's output is read as UTF-8, whatever the system's code page.
As on Windows, where the default for processes is not UTF-8: here, Latin-1."
  (pysch-test--with-env
    (pysch-test--write "typo.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a <notde>x\n</p>\n</TEI>\n"))
    (let ((default-process-coding-system '(latin-1-dos . latin-1-unix))
          (process-coding-system-alist nil))
      (with-current-buffer (pysch-test--open "typo.xml")
        (let ((ds (pysch-test--check)))
          (should (seq-some (lambda (d) (string-match-p "no está bien formado"
                                                        (flymake-diagnostic-text d)))
                            ds))
          (should-not (seq-some (lambda (d) (string-match-p "Ã" (flymake-diagnostic-text d)))
                                ds)))))))

(ert-deftest pysch-real-unsaved ()
  "Unsaved changes are checked; the file is not touched."
  (pysch-test--with-env
    (let* ((text (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n</TEI>\n"))
           (file (pysch-test--write "valid.xml" text)))
      (with-current-buffer (pysch-test--open "valid.xml")
        (should (null (pysch-test--check)))
        (goto-char (point-min)) (forward-line 3)
        (insert "<p>b</p>\n<p>c</p>\n")
        (let ((ds (pysch-test--check)))
          (message "%s" (pysch-test--describe ds))
          (should (buffer-modified-p))
          (should (equal (with-temp-buffer (insert-file-contents file) (buffer-string)) text))
          (should (equal (pysch-test--lines ds "Schematron") '(2)))
          (pysch-test--visible ds))))))

(ert-deftest pysch-real-cancel ()
  "A new check cancels the one under way; only the last one reports."
  (pysch-test--with-env
    (pysch-test--write "valid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n</TEI>\n"))
    (with-current-buffer (pysch-test--open "valid.xml")
      (flymake-start nil t)
      (goto-char (point-min)) (forward-line 3)
      (insert "<p>b</p>\n<p>c</p>\n")
      (let ((ds (pysch-test--check)))
        (should (equal (pysch-test--lines ds "Schematron") '(2)))
        (should-not (directory-files temporary-file-directory nil "^py-schematron-"))))))

(ert-deftest pysch-real-no-schema ()
  "A document without <?xml-model?> is left alone."
  (pysch-test--with-env
    (pysch-test--write "plain.xml" "<doc><a/></doc>\n")
    (with-current-buffer (pysch-test--open "plain.xml")
      (should (null (pysch-test--check))))))

(defconst pysch-test--invalid
  (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n<p>b</p>\n<p>c</p>\n</TEI>\n")
  "A document with one Schematron violation, on line 2.")

(defmacro pysch-test--capturing-warnings (var &rest body)
  "Run BODY collecting in VAR the texts of the package's warnings.
Flymake's own warnings are left out."
  (declare (indent 1))
  `(let ((,var nil))
     (cl-letf (((symbol-function 'display-warning)
                (lambda (type text &rest _)
                  (when (eq type 'py-schematron) (push text ,var)))))
       ,@body)))

(ert-deftest pysch-real-untrusted ()
  "A file outside `trusted-content' is not checked, and the user is told why, once."
  (pysch-test--with-env
    (pysch-test--write "invalid.xml" pysch-test--invalid)
    (let ((trusted-content nil)
          (py-schematron--warned (make-hash-table :test #'equal)))
      (pysch-test--capturing-warnings warnings
        (with-current-buffer (pysch-test--open "invalid.xml")
          (should (= (length warnings) 1))
          (should (string-match-p "invalid.xml is not in .trusted-content., so it is not checked as you type" (car warnings)))
          (should (string-match-p "M-x py-schematron-trust-file" (car warnings)))
          (should (string-match-p "(add-to-list 'trusted-content \".*invalid.xml\")" (car warnings)))
          (flymake-start nil t)
          (ert-info ((format "Flymake: disabled %S, running %S, trusted-content-p %S, file %S"
                             (flymake-disabled-backends) (flymake-running-backends)
                             (trusted-content-p) buffer-file-truename))
            ;; (Flymake does not call the backend for an untrusted file, but
            ;; it does on Windows: the backend must refuse it itself)
            (should-not py-schematron--run)
            (let ((reported :none))
              (py-schematron-flymake (lambda (diags &rest _) (setq reported diags)))
              (should (null reported))
              (should-not py-schematron--run))
            (should (null (flymake-diagnostics))))
          ;; the commands explain instead of doing nothing
          (should (string-match-p "is not in .trusted-content."
                                  (cadr (should-error (py-schematron-check) :type 'user-error))))
          (should-error (py-schematron-refresh-schema) :type 'user-error)
          ;; turning the mode on again does not warn again
          (py-schematron-mode -1) (py-schematron-mode 1)
          (should (= (length warnings) 1))
          (should-not (directory-files temporary-file-directory nil "^py-schematron-")))))))

(ert-deftest pysch-real-trust-file ()
  "`py-schematron-trust-file' trusts the file or its folder, and checks."
  (pysch-test--with-env
    (pysch-test--write "invalid.xml" pysch-test--invalid)
    (let ((trusted-content nil)
          (py-schematron--warned (make-hash-table :test #'equal))
          (kill-ring nil))
      (pysch-test--capturing-warnings warnings
        (with-current-buffer (pysch-test--open "invalid.xml")
          ;; "quit" changes nothing
          (cl-letf (((symbol-function 'read-multiple-choice) (lambda (&rest _) '(?q "quit"))))
            (py-schematron-trust-file))
          (should (null trusted-content))
          ;; "file" trusts only this file, and the check runs
          (cl-letf (((symbol-function 'read-multiple-choice) (lambda (&rest _) '(?f "file"))))
            (py-schematron-trust-file))
          (should (equal trusted-content (list (abbreviate-file-name buffer-file-truename))))
          (should (equal (car kill-ring)
                         (format "(add-to-list 'trusted-content %S)" (car trusted-content))))
          (pysch-test--wait (lambda () (and (memq #'py-schematron-flymake (flymake-reporting-backends))
                                           (null py-schematron--run)))
                           "the check after trusting")
          (should (equal (pysch-test--lines (flymake-diagnostics) "Schematron") '(2)))
          ;; "folder" trusts the folder
          (setq trusted-content nil)
          (cl-letf (((symbol-function 'read-multiple-choice) (lambda (&rest _) '(?d "folder"))))
            (py-schematron-trust-file))
          (should (equal trusted-content (list (file-name-directory (abbreviate-file-name buffer-file-truename)))))
          (should (trusted-content-p))
          (should (= (length warnings) 1)))))))  ; the one on opening

(ert-deftest pysch-real-report-untrusted ()
  "The report runs on an untrusted file, and ends saying live checking is off."
  (pysch-test--with-env
    (pysch-test--write "invalid.xml" pysch-test--invalid)
    (let ((trusted-content nil)
          (py-schematron--warned (make-hash-table :test #'equal)))
      (pysch-test--capturing-warnings warnings
        (with-current-buffer (pysch-test--open "invalid.xml")
          (py-schematron-report))
        (should (= (length warnings) 1)))
      (let ((report (get-buffer "*py-schematron report*")))
        (pysch-test--wait (lambda () (with-current-buffer report
                                      (string-match-p "^Note: " (buffer-string))))
                         "the report's note")
        (with-current-buffer report
          (should (string-match-p "at most 2 p, found 3" (buffer-string)))
          (should (string-match-p "Note: .*invalid.xml is not in .trusted-content." (buffer-string))))
        (kill-buffer report)))))

(ert-deftest pysch-real-schema-setting ()
  "`py-schematron-schema' applies to documents without <?xml-model?>."
  (pysch-test--with-env
    (pysch-test--write "plain.xml" "<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n<p>b</p>\n<p>c</p>\n</TEI>\n")
    (with-current-buffer (pysch-test--open "plain.xml")
      (setq-local py-schematron-schema "schema.rng")
      (should (equal (pysch-test--lines (pysch-test--check) "Schematron") '(1))))))

(ert-deftest pysch-real-missing-python ()
  "A Python that cannot be run is explained, not a silent failure."
  (pysch-test--with-env
    (pysch-test--write "valid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n</TEI>\n"))
    (with-current-buffer (pysch-test--open "valid.xml")
      (let* ((py-schematron-python "/no/such/python")
             (ds (pysch-test--check)))
        (should (= (length ds) 1))
        (should (string-match-p "Could not run the Python interpreter \"/no/such/python\""
                                (flymake-diagnostic-text (car ds))))))))

(ert-deftest pysch-real-fatal-error ()
  "The program's own fatal error comes from its JSON, word for word."
  (pysch-test--with-env
    (pysch-test--write "valid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n</TEI>\n"))
    (with-current-buffer (pysch-test--open "valid.xml")
      (let* ((py-schematron-schema (expand-file-name "missing.sch" pysch-test--dir))
             (py-schematron-schema-type 'sch)
             (ds (pysch-test--check)))
        (should (= (length ds) 1))
        (should (string-match-p "missing\\.sch" (flymake-diagnostic-text (car ds))))
        (should-not (string-match-p "^\\[" (flymake-diagnostic-text (car ds))))))))

(ert-deftest pysch-downloaded-url ()
  "The URL of a download: from the report's events, or an older script's stderr."
  (let ((report (lambda (events)
                  (json-parse-string (json-serialize
                                      `((documents . []) ,@(and events `((events . ,events))))))))
        (url "https://example.org/s.rng"))
    (should (equal (py-schematron--downloaded-url
                    (funcall report `[((kind . "xml-model") (message . "m"))
                                      ((kind . "download") (message . ,url) (url . ,url))])
                    "")
                   url))
    ;; events without a download: nothing was downloaded, whatever stderr says
    (should-not (py-schematron--downloaded-url
                 (funcall report `[((kind . "cache") (message . "m") (url . ,url))])
                 (concat "[descarga] " url)))
    ;; an older script: no events, so stderr
    (should (equal (py-schematron--downloaded-url (funcall report nil)
                                                   (concat "[xml-model] x\n[descarga] " url "\n"))
                   url))
    (should (equal (py-schematron--downloaded-url nil (concat "[descarga] " url)) url))
    (should-not (py-schematron--downloaded-url nil ""))))

(ert-deftest pysch-rule-links ()
  "Violations and XPath errors link to their rules; older JSON has none."
  (let* ((json (json-parse-string
                (json-serialize
                 '((documents
                    . [((file . "d.xml")
                        (violations
                         . [((pattern . "p") (context . "tei:p") (type . "assert") (role . "")
                             (message . "m") (text . "m") (path . "/x") (line . 3)
                             (rule . ((file . "/s/smed-schema.xml") (line . 186))))
                            ((pattern . "p") (context . "tei:p") (type . "assert") (role . "")
                             (message . "old") (text . "old") (path . "/y") (line . 4))])
                        (xpath_errors
                         . [((message . "broken") (context . "tei:q") (error . "XPTY0004")
                             (nodes . 2) (rule . ((file . "/s/smed-schema.xml") (line . 200))))]))])))))
         (items (py-schematron--json-items json)))
    (should (equal (plist-get (nth 0 items) :rules)
                   '((:file "/s/smed-schema.xml" :line 186
                      :label "The rule: smed-schema.xml, line 186"))))
    (should-not (plist-get (nth 1 items) :rules))
    (should (equal (plist-get (nth 2 items) :rules)
                   '((:file "/s/smed-schema.xml" :line 200
                      :label "Failed: broken: smed-schema.xml, line 200"))))))

(ert-deftest pysch-real-goto-rule ()
  "From the Schematron error on line 2 to the assert in schema.rng, and back."
  (pysch-test--with-env
    (pysch-test--write "invalid.xml" pysch-test--invalid)
    (let ((doc (pysch-test--open "invalid.xml")))
      (with-current-buffer doc
        (should (pysch-test--check))
        (goto-char (point-min))
        (should-error (py-schematron-goto-rule) :type 'user-error)   ; line 1: none
        (forward-line 1))
      (set-buffer doc)
      (py-schematron-goto-rule)                ; (it visits the schema)
      (should (equal (file-name-nondirectory buffer-file-name) "schema.rng"))
      (should (looking-at-p "<sch:assert"))
      (kill-buffer))))

(ert-deftest pysch-installer-python ()
  "With `py-schematron-python' nil, the installer's Python if it exists, else python3."
  ;; (this system's layout, with its home and data folders in a temporary one)
  (let* ((dir (file-name-as-directory (make-temp-file "pysch-data-" t)))
         (process-environment (append (list (concat "HOME=" dir) (concat "XDG_DATA_HOME=" dir)
                                            (concat "LOCALAPPDATA=" dir))
                                      process-environment))
         (python (py-schematron--installer-python)))
    (unwind-protect
        (progn
          (should (string-prefix-p (file-truename dir) (file-truename python)))
          (should (string-match-p "py-schematron[/\\\\]venv" python))
          (let ((py-schematron-python nil))
            (should (equal (py-schematron--python) "python3"))      ; (not installed)
            (make-directory (file-name-directory python) t)
            (with-temp-file python (insert "#!/bin/sh\n"))
            (set-file-modes python #o755)
            (should (equal (py-schematron--python) python)))
          (let ((py-schematron-python "/my/python"))                 ; (a setting wins)
            (should (equal (py-schematron--python) "/my/python"))))
      (delete-directory dir t))))

(ert-deftest pysch-jing-command ()
  "jing: a program, a jing.jar run with Java, a command line, or JING_JAR."
  (let* ((dir (make-temp-file "pysch-jing-" t))
         (jar (expand-file-name "jing.jar" dir))
         (java (executable-find "java"))
         (process-environment (cons "JING_JAR" process-environment)))  ; (unset)
    (unwind-protect
        (progn
          (with-temp-file jar)
          (let ((py-schematron-jing "/no/such/jing"))
            (should-not (py-schematron--jing-command)))
          (let ((py-schematron-jing (list (expand-file-name invocation-name invocation-directory)
                                          "--batch")))                ; (any program will do)
            (should (equal (cdr (py-schematron--jing-command)) '("--batch"))))
          (when java                                                 ; (with Java)
            (let ((py-schematron-jing jar))
              (should (equal (py-schematron--jing-command) (list java "-jar" jar))))
            (let ((py-schematron-jing "/no/such/jing")
                  (process-environment (cons (concat "JING_JAR=" jar) process-environment)))
              (should (equal (py-schematron--jing-command) (list java "-jar" jar))))))
      (delete-directory dir t))))

(ert-deftest pysch-former-names-gone ()
  "1.0 removed the names of the package until 0.7.0 (py-xmlvalidate)."
  (let ((out (pysch-test--fresh-emacs
              '(require 'py-schematron)
              '(princ (format "%S %S %S" (fboundp 'py-xmlvalidate-mode)
                              (boundp 'py-xmlvalidate-python)
                              (locate-library "py-xmlvalidate"))))))
    (should (string-search "nil nil nil" out))))

(ert-deftest pysch-real-refresh ()
  "Refresh: a changed remote schema is downloaded again and applied."
  (pysch-test--with-env
    (let* ((served (expand-file-name "served" pysch-test--dir))
           (server nil) (port nil))
      (make-directory served)
      (with-temp-file (expand-file-name "remote.rng" served) (insert (pysch-test--rng 2)))
      (setq server (make-process
                    :name "pysch-server" :buffer (generate-new-buffer " *pysch-server*")
                    :command (list py-schematron-python "-u" "-m" "http.server" "0"
                                   "--bind" "127.0.0.1" "--directory" served)
                    ;; (a pipe: a pseudo-terminal may hold the output back on macOS)
                    :connection-type 'pipe
                    :noquery t))
      (unwind-protect
          (progn
            (pysch-test--wait (lambda () (with-current-buffer (process-buffer server)
                                          (goto-char (point-min))
                                          (when (re-search-forward "port \\([0-9]+\\)" nil t)
                                            (setq port (match-string 1)))))
                             (lambda ()
                               (format "the HTTP server (it said: %S)"
                                       (with-current-buffer (process-buffer server) (buffer-string))))
                             60)
            (pysch-test--write "remote.xml"
                              (concat (replace-regexp-in-string
                                       "schema\\.rng" (format "http://127.0.0.1:%s/remote.rng" port)
                                       pysch-test--pi)
                                      "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n<p>b</p>\n</TEI>\n"))
            (with-current-buffer (pysch-test--open "remote.xml")
              (should (null (pysch-test--check)))
              ;; the schema changes upstream: now at most 1 p
              (with-temp-file (expand-file-name "remote.rng" served) (insert (pysch-test--rng 1)))
              (should (null (pysch-test--check)))   ; the cached copy still applies
              (setq py-schematron--refresh t)
              (let ((ds (pysch-test--check)))
                (should (= (length ds) 1))
                (should (string-match-p "at most 1 p, found 2" (flymake-diagnostic-text (car ds)))))
              (should (string-match-p "downloaded again from http://127.0.0.1"
                                      (with-current-buffer "*Messages*"
                                        (buffer-substring (line-beginning-position 0) (point-max)))))))
        (delete-process server)))))

(ert-deftest pysch-real-broken-schema ()
  "A RelaxNG schema that jing rejects is reported on line 1, not taken
for a valid document."
  (pysch-test--with-env
    (unless (getenv "JING") (ert-skip "JING is not set"))
    ;; the test schema, with its Schematron rule, and type twice on TEI
    (pysch-test--write "broken.rng"
                       (string-replace "<oneOrMore><element name=\"p\">"
                                       "<attribute name=\"type\"/><attribute name=\"type\"/><oneOrMore><element name=\"p\">"
                                       (pysch-test--rng 2)))
    (pysch-test--write "doc.xml" "<?xml-model href=\"broken.rng\" type=\"application/xml\" schematypens=\"http://relaxng.org/ns/structure/1.0\"?>\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\"><bogus/></TEI>\n")
    (with-current-buffer (pysch-test--open "doc.xml")
      (let ((ds (pysch-test--check)))
        (should (= (length ds) 1))
        (should (= (line-number-at-pos (flymake-diagnostic-beg (car ds))) 1))
        (should (string-match-p "The RelaxNG schema has errors, so jing could not check the document: broken.rng:[0-9]+: duplicate attribute \"type\""
                                (flymake-diagnostic-text (car ds))))))))

(ert-deftest pysch-real-refresh-local ()
  "Refresh on a local schema says there is nothing to download."
  (pysch-test--with-env
    (pysch-test--write "valid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n</TEI>\n"))
    (with-current-buffer (pysch-test--open "valid.xml")
      (setq py-schematron--refresh t)
      (pysch-test--check)
      (should (string-match-p "the schema is local (schema.rng); nothing to download"
                              (with-current-buffer "*Messages*"
                                (buffer-substring (line-beginning-position 0) (point-max))))))))

(ert-deftest pysch-real-live-max-size ()
  "Buffers over `py-schematron-live-max-size' are checked on save only."
  (pysch-test--with-env
    (pysch-test--write "valid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n</TEI>\n"))
    (let ((py-schematron-live-max-size 50))
      (with-current-buffer (pysch-test--open "valid.xml")
        (should (null flymake-no-changes-timeout))
        (py-schematron-mode -1)
        (should (eql flymake-no-changes-timeout (default-value 'flymake-no-changes-timeout)))))))

(ert-deftest pysch-real-report ()
  "The report command links its detailed lines to the file."
  (pysch-test--with-env
    (pysch-test--write "invalid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n<p>b</p>\n<p>c</p>\n</TEI>\n"))
    (let ((file-buffer (pysch-test--open "invalid.xml")))
      (with-current-buffer file-buffer (py-schematron-report))
      (let ((report (get-buffer "*py-schematron report*")))
        (should report)
        (pysch-test--wait (lambda () (not (get-buffer-process report))) "the report")
        (with-current-buffer report
          (should (string-match-p "at most 2 p, found 3" (buffer-string)))
          (should (string-match-p "py-schematron violations found at " (buffer-string)))
          (should-not (string-match-p "^Note: " (buffer-string)))
          (goto-char (point-min))
          (compilation-next-error 1)
          (compile-goto-error))
        (should (eq (current-buffer) file-buffer))
        (should (= (line-number-at-pos) 2))
        (kill-buffer report)))))

(ert-deftest pysch-real-check-setup ()
  "The setup check finds the Python and the script."
  (pysch-test--with-env
    (py-schematron-check-setup)
    (with-current-buffer "*py-schematron setup*"
      (should (string-match-p "ok   Python: .*with saxonche and lxml" (buffer-string)))
      (should (string-match-p "ok   Script: " (buffer-string))))))

;;;; Flycheck

;; Flycheck is loaded only when the tests run (from FLYCHECK_DIR).
(defvar flycheck-last-status-change)
(defvar flycheck-current-errors)
(defvar flycheck-mode)
(defvar flycheck-checker)
(declare-function flycheck-mode "ext:flycheck")
(declare-function flycheck-buffer "ext:flycheck")
(declare-function flycheck-running-p "ext:flycheck")
(declare-function flycheck-line-column-to-position "ext:flycheck")
(declare-function flycheck-error-line "ext:flycheck")
(declare-function flycheck-error-column "ext:flycheck")
(declare-function flycheck-error-end-line "ext:flycheck")
(declare-function flycheck-error-end-column "ext:flycheck")
(declare-function flycheck-error-level "ext:flycheck")
(declare-function flycheck-error-message "ext:flycheck")
(declare-function flycheck-error-id "ext:flycheck")

(defmacro pysch-test--with-flycheck (&rest body)
  "Run BODY with Flycheck loaded from FLYCHECK_DIR, and the Flycheck front end."
  (declare (indent 0))
  `(let ((dir (getenv "FLYCHECK_DIR")))
     (unless (and dir (file-exists-p (expand-file-name "flycheck.el" dir)))
       (ert-skip "FLYCHECK_DIR is not set"))
     (add-to-list 'load-path dir)
     (require 'flycheck)
     (let ((py-schematron-frontend 'flycheck))
       ,@body)))

(defun pysch-test--flycheck-check ()
  "Check the current buffer with Flycheck; return its errors."
  (flycheck-buffer)
  (pysch-test--wait (lambda () (and (not (flycheck-running-p))
                                   (memq flycheck-last-status-change
                                         '(finished no-checker errored interrupted suspicious))))
                   "Flycheck")
  flycheck-current-errors)

(defun pysch-test--flycheck-text (err)
  "The buffer text Flycheck marks for ERR."
  (buffer-substring (flycheck-line-column-to-position (flycheck-error-line err) (flycheck-error-column err))
                    (flycheck-line-column-to-position (flycheck-error-end-line err)
                                                      (flycheck-error-end-column err))))

(ert-deftest pysch-flycheck-invalid ()
  "With Flycheck, the same problems on the same lines, with layer and pattern."
  (pysch-test--with-env
    (pysch-test--with-flycheck
      (pysch-test--write "invalid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n<p>b</p>\n<p>c<bogus/></p>\n</TEI>\n"))
      (with-current-buffer (pysch-test--open "invalid.xml")
        (should (eq py-schematron--using 'flycheck))
        (should flycheck-mode)
        (should (eq flycheck-checker 'py-schematron))
        (let ((errs (pysch-test--flycheck-check)))
          (message "%s" (mapconcat (lambda (e) (format "L%d %s %s" (flycheck-error-line e)
                                                       (flycheck-error-level e) (flycheck-error-message e)))
                                   errs "\n"))
          (should (equal (mapcar #'flycheck-error-line errs) (if (getenv "JING") '(2 5) '(2))))
          (let ((s (car errs)))
            (should (eq (flycheck-error-level s) 'error))
            (should (equal (flycheck-error-id s) "max-p"))
            (should (string-match-p "\\`Schematron: A TEI may contain at most 2 p, found 3" (flycheck-error-message s))))
          (when (getenv "JING")
            (should (string-prefix-p "RelaxNG: " (flycheck-error-message (cadr errs))))
            (should (equal (pysch-test--flycheck-text (cadr errs)) "<bogus/>"))))
        ;; turning the mode off turns off the Flycheck it turned on
        (py-schematron-mode -1)
        (should-not flycheck-mode)
        (should-not (local-variable-p 'flycheck-checker))
        (should-not (directory-files temporary-file-directory nil "^py-schematron-"))))))

(ert-deftest pysch-flycheck-unsaved-and-cancel ()
  "With Flycheck, unsaved text is checked, and a new check replaces a running one."
  (pysch-test--with-env
    (pysch-test--with-flycheck
      (pysch-test--write "valid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n</TEI>\n"))
      (with-current-buffer (pysch-test--open "valid.xml")
        (should (null (pysch-test--flycheck-check)))
        (flycheck-buffer)                          ; started, then replaced
        (goto-char (point-min)) (forward-line 3)
        (insert "<p>b</p>\n<p>c</p>\n")
        (let ((errs (pysch-test--flycheck-check)))
          (should (equal (mapcar #'flycheck-error-line errs) '(2)))
          (should (buffer-modified-p)))
        (should-not (seq-filter (lambda (p) (string-prefix-p "py-schematron" (process-name p)))
                                (process-list)))))))

(ert-deftest pysch-flycheck-untrusted ()
  "With Flycheck too, an untrusted file is not checked, and the user is told once."
  (pysch-test--with-env
    (pysch-test--with-flycheck
      (pysch-test--write "invalid.xml" pysch-test--invalid)
      (let ((trusted-content nil)
            (py-schematron--warned (make-hash-table :test #'equal)))
        (pysch-test--capturing-warnings warnings
          (with-current-buffer (pysch-test--open "invalid.xml")
            (should (= (length warnings) 1))
            (should (null (pysch-test--flycheck-check)))
            (should-error (py-schematron-check) :type 'user-error)
            (should-not (directory-files temporary-file-directory nil "^py-schematron-"))
            ;; trusting it starts the check with Flycheck
            (cl-letf (((symbol-function 'read-multiple-choice) (lambda (&rest _) '(?f "file"))))
              (py-schematron-trust-file))
            (pysch-test--wait (lambda () (and (not (flycheck-running-p))
                                             (eq flycheck-last-status-change 'finished)))
                             "Flycheck after trusting")
            (should (equal (mapcar #'flycheck-error-line flycheck-current-errors) '(2)))))))))

(ert-deftest pysch-flycheck-already-on ()
  "If Flycheck was already on, turning the mode off leaves it on."
  (pysch-test--with-env
    (pysch-test--with-flycheck
      (pysch-test--write "valid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n</TEI>\n"))
      (find-file (expand-file-name "valid.xml" pysch-test--dir))
      (nxml-mode)
      (flycheck-mode 1)
      (py-schematron-mode 1)
      (should-not py-schematron--own-flycheck)
      (py-schematron-mode -1)
      (should flycheck-mode)
      (flycheck-mode -1))))


;;;; The schema for nxml

(defmacro pysch-test--with-trang (&rest body)
  "Run BODY with trang (PYSCH_TRANG) and the nxml schema feature on."
  (declare (indent 0))
  `(progn
     (unless (getenv "PYSCH_TRANG") (ert-skip "PYSCH_TRANG is not set"))
     (let ((py-schematron-nxml-schema t))
       ,@body)))

(defun pysch-test--nxml-ready (rnc-prefix)
  "Wait until nxml's schema is a compact schema in the cache; return it."
  (pysch-test--wait (lambda () (and rng-current-schema-file-name
                                   (string-prefix-p rnc-prefix rng-current-schema-file-name)))
                   "the nxml schema" 60)
  rng-current-schema-file-name)

(ert-deftest pysch-nxml-schema ()
  "nxml gets the document's schema: completion, and validation without false errors."
  (pysch-test--with-env
    (pysch-test--with-trang
      (pysch-test--write "valid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p ed=\"#U2 %A\">a</p>\n</TEI>\n"))
      (with-current-buffer (pysch-test--open "valid.xml")
        (should (null rng-current-schema-file-name))          ; vacuous at first
        (should (null (pysch-test--check)))
        (let* ((cache (expand-file-name "py-schematron/rnc/" user-emacs-directory))
               (rnc (pysch-test--nxml-ready cache)))
          (should (string-suffix-p "-schema.rnc" rnc))
          (should (equal py-schematron--nxml-rnc rnc))
          ;; nxml's copy is trang's, with TEI's word pattern unchanged
          (should (string-search pysch-test--word-pattern
                                 (with-temp-buffer (insert-file-contents rnc) (buffer-string))))
          (should (advice-member-p #'py-schematron--xsdre-copy-ranges 'xsdre-range-list-union))
          ;; nothing was written next to the document
          (should-not (file-exists-p (expand-file-name "schemas.xml" pysch-test--dir)))
          ;; completion: inside TEI, p is offered
          (goto-char (point-min)) (search-forward "<TEI")
          (end-of-line)
          (rng-set-state-after (point))
          (should (member "p" (mapcar #'cdr (rng-match-possible-start-tag-names))))
          ;; nxml's validation: ed="#U2 %A" is valid (nxml alone would reject it)
          (rng-validate-mode 1)
          (while (rng-do-some-validation))
          (should (= rng-error-count 0))
          ;; and an element the schema does not allow is an error
          (goto-char (point-min)) (search-forward "</p>") (insert "<bogus/>")
          (while (rng-do-some-validation))
          (should (= rng-error-count 1))
          ;; turning the mode off gives nxml back its vacuous schema
          (py-schematron-mode -1)
          (should (null rng-current-schema-file-name)))))))

(ert-deftest pysch-nxml-schema-cached ()
  "A second document with the same schema uses the cached compact schema at once."
  (pysch-test--with-env
    (pysch-test--with-trang
      (dolist (f '("a.xml" "b.xml"))
        (pysch-test--write f (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n</TEI>\n")))
      (let ((cache (expand-file-name "py-schematron/rnc/" user-emacs-directory)) first)
        (with-current-buffer (pysch-test--open "a.xml")
          (pysch-test--check)
          (setq first (pysch-test--nxml-ready cache)))
        (let ((mtime (file-attribute-modification-time (file-attributes first))))
          (with-current-buffer (pysch-test--open "b.xml")
            (pysch-test--check)
            ;; set by the time the check reports: no conversion needed
            (should (equal rng-current-schema-file-name first))
            (should (equal mtime (file-attribute-modification-time (file-attributes first))))))))))

(ert-deftest pysch-nxml-schema-respects-user-choice ()
  "A schema the user gave nxml is never replaced."
  (pysch-test--with-env
    (pysch-test--with-trang
      (pysch-test--write "mine.rnc" "default namespace = \"http://www.tei-c.org/ns/1.0\"\nstart = element TEI { element p { text }* }\n")
      (pysch-test--write "valid.xml" (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n</TEI>\n"))
      (with-current-buffer (pysch-test--open "valid.xml")
        (let ((mine (expand-file-name "mine.rnc" pysch-test--dir)))
          (rng-set-schema-file-1 mine)
          (pysch-test--check)
          (sleep-for 1)
          (accept-process-output nil 2)
          (should (equal rng-current-schema-file-name mine))
          (py-schematron-mode -1)
          (should (equal rng-current-schema-file-name mine)))))))

(ert-deftest pysch-nxml-schema-no-trang ()
  "Without trang, one message and no error; the check itself is unaffected."
  (pysch-test--with-env
    (let ((py-schematron-nxml-schema t)
          (py-schematron-trang "no-such-trang")
          (py-schematron--trang-warned nil))
      (pysch-test--write "invalid.xml" pysch-test--invalid)
      (with-current-buffer (pysch-test--open "invalid.xml")
        (should (equal (pysch-test--lines (pysch-test--check) "Schematron") '(2)))
        (should py-schematron--trang-warned)
        (should (null rng-current-schema-file-name))
        (should (string-match-p "trang not found"
                                (with-current-buffer "*Messages*" (buffer-string))))))))

(declare-function xsdre-translate "xsd-regexp" (regexp))

(defun pysch-test--fresh-emacs (&rest forms)
  "Evaluate FORMS in a new batch Emacs with the package; return what they print."
  (let ((process-environment (cons (concat "PATH=" invocation-directory path-separator
                                           (getenv "PATH"))
                                   process-environment)))
    (with-temp-buffer
      (let ((code (apply #'call-process (expand-file-name invocation-name invocation-directory)
                         nil t nil "--batch" "-Q" "-L" pysch-test--repo
                         (mapcan (lambda (f) (list "--eval" (prin1-to-string f))) forms))))
        (unless (eq code 0) (error "Emacs failed (%s): %s" code (buffer-string)))
        (buffer-string)))))

(defconst pysch-test--nxml-probe
  '(progn
     (defun probe (pattern s)
       (string-match-p (concat "\\`" (xsdre-translate pattern) "\\'") s))
     (princ (format "fixes=%S\n" py-schematron--nxml-fixes))
     ;; \p{P} used three times, in different patterns (translations are cached)
     (princ (format "P=%S\n" (list (and (probe "\\p{P}" "#") t) (and (probe "[\\p{P}]" "#") t)
                                   (and (probe "(\\p{P})" "#") t))))
     ;; (the characters by their code points: the command line of the new
     ;; Emacs is decoded with Windows's code page there)
     (princ (format "L=%S\n" (mapcar (lambda (c) (and (probe "\\p{L}+" (string c)) t))
                                     '(#xA751 #x1D504 #x4E2D))))
     (princ (format "dot=%S\n" (and (probe "." (string #x1D504)) t)))
     (princ (format "tei=%S\n" (list (and (probe "[^\\p{C}\\p{Z}]+" (concat (string #xA751) "#U2")) t)
                                     (and (probe "(\\p{L}|\\p{N}|\\p{P}|\\p{S})+"
                                                 (concat (string #xA751 #x2E17) "#U2"))
                                          t))))
     (princ (format "token=%S\n"
                    (and (rng-dt-make-value
                          (cdr (rng-xsd-compile 'token '((pattern . "(\\p{L}|\\p{N}|\\p{P}|\\p{S})+"))))
                          " #U2")
                         t))))
  "Prints what nxml's XSD code does with the cases its bugs get wrong.")

(ert-deftest pysch-nxml-mending ()
  "nxml's three bugs are mended when the mode starts in an nxml buffer.
Loading the package alone changes nothing."
  (let ((out (pysch-test--fresh-emacs
              '(require 'py-schematron) '(require 'nxml-mode) '(require 'rng-xsd)
              '(princ (format "before=%S\n" py-schematron--nxml-fixes))
              '(with-temp-buffer (nxml-mode) (py-schematron-mode 1))
              pysch-test--nxml-probe)))
    (should (string-match-p "^before=nil$" out))
    (should (string-match-p "^fixes=(whitespace unicode category-tables)$" out))
    (should (string-match-p "^P=(t t t)$" out))
    (should (string-match-p "^L=(t t t)$" out))
    (should (string-match-p "^dot=t$" out))
    (should (string-match-p "^tei=(t t)$" out))
    (should (string-match-p "^token=t$" out))))

(ert-deftest pysch-nxml-mending-off ()
  "With `py-schematron-fix-nxml' nil, nxml is left as it is, bugs and all."
  (let ((out (pysch-test--fresh-emacs
              '(require 'py-schematron) '(setq py-schematron-fix-nxml nil) '(require 'nxml-mode)
              '(with-temp-buffer (nxml-mode) (py-schematron-mode 1))
              '(require 'rng-xsd) pysch-test--nxml-probe)))
    (should (string-match-p "^fixes=nil$" out))
    (should (string-match-p "^P=(t nil nil)$" out))         ; damaged after the first use
    (should (string-match-p "^L=(nil nil nil)$" out))
    (should (string-match-p "^token=nil$" out))))

(ert-deftest pysch-nxml-mending-late ()
  "Loaded after nxml has damaged its tables, the package still mends them."
  (let ((out (pysch-test--fresh-emacs
              '(require 'rng-xsd)
              '(progn (xsdre-translate "\\p{P}") (xsdre-translate "\\p{P}"))   ; (the damage)
              '(require 'py-schematron)
              '(py-schematron--fix-xsdre) '(py-schematron--fix-rng-xsd)
              pysch-test--nxml-probe)))
    (should (string-match-p "^P=(t t t)$" out))
    (should (string-match-p "^L=(t t t)$" out))
    (should (string-match-p "^token=t$" out))))

(declare-function xsdre-make-range-list "xsd-regexp" (list))

(ert-deftest pysch-xsdre-fixed-emacs ()
  "An Emacs whose union copies its lists is left alone: no advice."
  (require 'xsd-regexp)
  (let ((fixed (lambda (range-lists)
                 (xsdre-make-range-list (apply #'append (append range-lists (list nil))))))
        (had (advice-member-p #'py-schematron--xsdre-copy-ranges 'xsdre-range-list-union)))
    (advice-remove 'xsdre-range-list-union #'py-schematron--xsdre-copy-ranges)
    (unwind-protect
        (cl-letf (((symbol-function 'xsdre-range-list-union) fixed))
          (let ((py-schematron--xsdre-checked nil))
            (should-not (py-schematron--xsdre-buggy-p))
            (py-schematron--fix-xsdre)
            (should-not (advice-member-p #'py-schematron--xsdre-copy-ranges
                                         'xsdre-range-list-union))
            (should py-schematron--xsdre-checked)))
      (when had
        (advice-add 'xsdre-range-list-union :filter-args #'py-schematron--xsdre-copy-ranges)))))

;;;; Recreating the schema for nxml

(defun pysch-test--offered (after)
  "Element names nxml offers just after the first occurrence of AFTER."
  (save-excursion
    (goto-char (point-min))
    (search-forward after)
    (rng-set-state-after (point))
    (sort (mapcar #'cdr (rng-match-possible-start-tag-names)) #'string<)))

(defconst pysch-test--valid
  (concat pysch-test--pi "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n</TEI>\n")
  "A valid document for the test schema.")

(ert-deftest pysch-nxml-schema-recreate ()
  "The command converts the schema again, and every buffer using it reloads it."
  (pysch-test--with-env
    (pysch-test--with-trang
      (dolist (f '("a.xml" "b.xml")) (pysch-test--write f pysch-test--valid))
      (let ((cache (expand-file-name "py-schematron/rnc/" user-emacs-directory))
            (a (pysch-test--open "a.xml")) b rnc)
        (with-current-buffer a (pysch-test--check) (setq rnc (pysch-test--nxml-ready cache)))
        (setq b (pysch-test--open "b.xml"))
        (with-current-buffer b (pysch-test--check) (should (equal rng-current-schema-file-name rnc)))
        ;; spoil the cached copy (p becomes q) and load it in both buffers
        (let ((text (with-temp-buffer (insert-file-contents rnc) (buffer-string))))
          (should (string-search "element p " text))
          (with-temp-file rnc (insert (string-replace "element p " "element q " text))))
        (dolist (buf (list a b))
          (with-current-buffer buf
            (rng-set-schema-file-1 rnc)
            (should-not (member "p" (pysch-test--offered "<TEI")))))
        ;; recreate it from one of them
        (with-current-buffer a (py-schematron-recreate-nxml-schema))
        (pysch-test--wait (lambda () (with-current-buffer b (member "p" (pysch-test--offered "<TEI"))))
                         "the other buffer to reload" 60)
        (with-current-buffer a (should (member "p" (pysch-test--offered "<TEI"))))
        (should-not (string-search "element q " (with-temp-buffer (insert-file-contents rnc) (buffer-string))))
        (should (string-search pysch-test--word-pattern
                               (with-temp-buffer (insert-file-contents rnc) (buffer-string))))
        (should (string-match-p "nxml.s schema recreated from schema.rng (2 buffers)"
                                (with-current-buffer "*Messages*" (buffer-string))))
        (should-not (file-exists-p (expand-file-name "schemas.xml" pysch-test--dir)))))))

(ert-deftest pysch-nxml-schema-follows-rng ()
  "When the RelaxNG file changes, the next check converts it again and the
open buffer reloads it, although the compact file keeps its name."
  (pysch-test--with-env
    (pysch-test--with-trang
      (pysch-test--write "a.xml" pysch-test--valid)
      (let ((cache (expand-file-name "py-schematron/rnc/" user-emacs-directory))
            (rng (expand-file-name "schema.rng" pysch-test--dir)) rnc)
        (with-current-buffer (pysch-test--open "a.xml")
          (pysch-test--check)
          (setq rnc (pysch-test--nxml-ready cache))
          (should (member "note" (pysch-test--offered "<p>")))
          ;; the schema changes on disk: note becomes remark
          (let ((text (with-temp-buffer (insert-file-contents rng) (buffer-string))))
            (with-temp-file rng (insert (string-replace "<element name=\"note\">" "<element name=\"remark\">" text))))
          (set-file-times rng (time-add nil 10))
          (pysch-test--check)
          (pysch-test--wait (lambda () (member "remark" (pysch-test--offered "<p>")))
                           "the reloaded schema" 60)
          (should (equal rng-current-schema-file-name rnc))
          (should-not (member "note" (pysch-test--offered "<p>"))))))))

(ert-deftest pysch-odd-source ()
  "The ODD of a RelaxNG file is found above out/ or beside it, and only an ODD."
  (let ((dir (make-temp-file "pysch-odd-" t)))
    (unwind-protect
        (let ((rng (expand-file-name "out/s.rng" dir))
              (odd (expand-file-name "s.xml" dir)))
          (make-directory (expand-file-name "out" dir))
          (with-temp-file rng (insert "<grammar/>"))
          (should-not (py-schematron--odd-source rng))
          ;; a document of the same name is not an ODD
          (with-temp-file odd (insert "<TEI><text/></TEI>"))
          (should-not (py-schematron--odd-source rng))
          (with-temp-file odd (insert "<TEI xmlns=\"http://www.tei-c.org/ns/1.0\"><text><body>\n<schemaSpec ident=\"s\"/></body></text></TEI>"))
          (should (equal (py-schematron--odd-source rng) odd))
          ;; con prefijo, y un .odd junto al RelaxNG
          (let ((rng2 (expand-file-name "t.rng" dir))
                (odd2 (expand-file-name "t.odd" dir)))
            (with-temp-file rng2 (insert "<grammar/>"))
            (with-temp-file odd2 (insert "<tei:TEI><tei:schemaSpec ident=\"t\"></tei:schemaSpec></tei:TEI>"))
            (should (equal (py-schematron--odd-source rng2) odd2))))
      (delete-directory dir t))))

(defun pysch-test--converter-calls (file)
  "The (ODD RNG) pairs that the fake converter noted in FILE, as true names.
On Windows the same file may come with a short name (RUNNER~1) or with
backslashes."
  (mapcar (lambda (line) (mapcar #'file-truename (split-string line " -o ")))
          (split-string (with-temp-buffer (insert-file-contents file) (buffer-string))
                        "\n" t)))

(ert-deftest pysch-real-reload-schema ()
  "The command remakes the RelaxNG file from its newer ODD, checks the
buffer, and checks again the other buffer that uses the same schema."
  (pysch-test--with-env
    (let* ((doc (concat "<?xml-model href=\"sch/out/s.rng\" type=\"application/xml\" schematypens=\"http://relaxng.org/ns/structure/1.0\"?>"
                        "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n<p>b</p>\n</TEI>\n"))
           (calls (expand-file-name "calls.txt" pysch-test--dir))
           ;; a stand-in for odd2rng.py: it notes its arguments and
           ;; writes the next schema, which allows a single p
           (fake (pysch-test--write
                  "fake-odd2rng.py"
                  (format "import shutil, sys\nopen(%S, 'a').write(' '.join(sys.argv[1:]) + '\\n')\nshutil.copy(%S, sys.argv[3])\n"
                          calls (expand-file-name "next.rng" pysch-test--dir))))
           (py-schematron-odd2rng (list py-schematron-python fake))
           odd rng a b)
      (make-directory (expand-file-name "sch/out" pysch-test--dir) t)
      (setq rng (pysch-test--write "sch/out/s.rng" (pysch-test--rng 2))
            odd (pysch-test--write "sch/s.xml" "<TEI xmlns=\"http://www.tei-c.org/ns/1.0\"><schemaSpec ident=\"s\"/></TEI>\n"))
      (pysch-test--write "next.rng" (pysch-test--rng 1))
      (pysch-test--write "a.xml" doc)
      (pysch-test--write "b.xml" doc)
      (setq a (pysch-test--open "a.xml"))
      (with-current-buffer a (should-not (pysch-test--check)))
      (setq b (pysch-test--open "b.xml"))
      (with-current-buffer b (should-not (pysch-test--check)))
      ;; the ODD changes, and the command is run in a
      (set-file-times odd (time-add nil 10))
      (with-current-buffer a (py-schematron-reload-schema))
      (dolist (buf (list a b))
        (with-current-buffer buf
          (pysch-test--wait
           (lambda () (seq-some (lambda (d) (string-match-p "at most 1 p, found 2" (flymake-diagnostic-text d)))
                                (flymake-diagnostics)))
           (format "the new schema in %s" (buffer-name)) 60)))
      (should (equal (pysch-test--converter-calls calls)
                     (list (mapcar #'file-truename (list odd rng)))))
      (pysch-test--wait (lambda () (string-match-p "s.rng reloaded; 1 other buffer checked again"
                                                   (with-current-buffer "*Messages*" (buffer-string))))
                        "the closing message" 10)
      ;; now the RelaxNG file is newer: it is not made again
      (set-file-times odd (time-add nil -100))
      (with-current-buffer a
        (py-schematron-reload-schema)
        (pysch-test--wait (lambda () (null py-schematron--run)) "the check")
        (should (equal py-schematron--after-check nil)))
      (should (= 1 (length (split-string (with-temp-buffer (insert-file-contents calls) (buffer-string))
                                         "\n" t)))))))

(ert-deftest pysch-real-reload-schema-failure ()
  "When the ODD cannot be converted, the schema is not reloaded and the
reason is told."
  (pysch-test--with-env
    (let* ((fake (pysch-test--write "fail.py" "import sys\nsys.exit('the ODD is broken')\n"))
           (py-schematron-odd2rng (list py-schematron-python fake))
           (odd (pysch-test--write "schema.xml" "<schemaSpec ident=\"schema\"/>")))
      (pysch-test--write "a.xml" pysch-test--valid)
      (with-current-buffer (pysch-test--open "a.xml")
        (pysch-test--check)
        (set-file-times odd (time-add nil 10))
        (py-schematron-reload-schema)
        (pysch-test--wait (lambda () (string-match-p "schema.rng could not be made from schema.xml: the ODD is broken"
                                                     (with-current-buffer "*Messages*" (buffer-string))))
                          "the failure" 30)
        (should-not py-schematron--refresh)
        (should-not py-schematron--after-check)))))

(ert-deftest pysch-real-make-rng ()
  "From the ODD's own buffer, the command makes out/NAME.rng, and the
document checked against it takes it up; with no such document, it
only says so."
  (pysch-test--with-env
    (let* ((calls (expand-file-name "calls.txt" pysch-test--dir))
           (fake (pysch-test--write
                  "fake-odd2rng.py"
                  (format "import shutil, sys\nopen(%S, 'a').write(' '.join(sys.argv[1:]) + '\\n')\nshutil.copy(%S, sys.argv[3])\n"
                          calls (expand-file-name "next.rng" pysch-test--dir))))
           (py-schematron-odd2rng (list py-schematron-python fake))
           odd rng a)
      (make-directory (expand-file-name "sch/out" pysch-test--dir) t)
      (setq rng (pysch-test--write "sch/out/s.rng" (pysch-test--rng 2))
            odd (pysch-test--write "sch/s.xml" "<TEI xmlns=\"http://www.tei-c.org/ns/1.0\"><schemaSpec ident=\"s\"/></TEI>\n"))
      (pysch-test--write "next.rng" (pysch-test--rng 1))
      (pysch-test--write "a.xml" (concat "<?xml-model href=\"sch/out/s.rng\" type=\"application/xml\" schematypens=\"http://relaxng.org/ns/structure/1.0\"?>"
                                         "\n<TEI xmlns=\"http://www.tei-c.org/ns/1.0\">\n<p>a</p>\n<p>b</p>\n</TEI>\n"))
      (setq a (pysch-test--open "a.xml"))
      (with-current-buffer a (should-not (pysch-test--check)))
      (with-current-buffer (find-file-noselect odd)
        (call-interactively #'py-schematron-make-rng))
      (with-current-buffer a
        (pysch-test--wait
         (lambda () (seq-some (lambda (d) (string-match-p "at most 1 p, found 2" (flymake-diagnostic-text d)))
                              (flymake-diagnostics)))
         "the new schema" 60))
      (should (equal (pysch-test--converter-calls calls)
                     (list (mapcar #'file-truename (list odd rng)))))
      ;; a RelaxNG file that no buffer uses
      (let ((other (expand-file-name "sch/out/other.rng" pysch-test--dir)))
        (py-schematron-make-rng odd other)
        (pysch-test--wait (lambda () (file-exists-p other)) "the new file" 30)
        (pysch-test--wait (lambda () (string-match-p "other.rng made from s.xml"
                                                     (with-current-buffer "*Messages*" (buffer-string))))
                          "the message" 10)))))

(ert-deftest pysch-nxml-schema-recreate-refusals ()
  "The command explains why it cannot run."
  (pysch-test--with-env
    (pysch-test--write "a.xml" pysch-test--valid)
    (let ((py-schematron-nxml-schema t)
          (py-schematron--warned (make-hash-table :test #'equal)))
      (pysch-test--capturing-warnings warnings
        (with-current-buffer (pysch-test--open "a.xml")
          (let ((py-schematron-trang "no-such-trang"))
            (should (string-match-p "No trang found"
                                    (cadr (should-error (py-schematron-recreate-nxml-schema)
                                                        :type 'user-error)))))
          (let ((py-schematron-nxml-schema nil))
            (should-error (py-schematron-recreate-nxml-schema) :type 'user-error))
          (when (getenv "PYSCH_TRANG")
            (let ((trusted-content nil))
              (should (string-match-p "is not in .trusted-content."
                                      (cadr (should-error (py-schematron-recreate-nxml-schema)
                                                          :type 'user-error))))))
          (should (<= (length warnings) 1)))))))

;;;; About

(ert-deftest pysch-real-about ()
  "The about buffer: the package's version from its header, author, links,
and the program's own --about; a missing Python is said, not an error."
  (pysch-test--with-env
    (let ((version (with-temp-buffer
                     (insert-file-contents (expand-file-name "py-schematron.el" pysch-test--repo))
                     (lm-version)))
          (py-schematron-script nil))
      (py-schematron-about)
      (with-current-buffer "*py-schematron about*"
        (should (string-prefix-p (format "py-schematron for Emacs %s\n" version) (buffer-string)))
        (should (string-search "Nicolas Vaughan <nicolasvaughan@proton.me>" (buffer-string)))
        (should (string-match-p "^py-schematron\\.py [0-9]+\\.[0-9]+$" (buffer-string)))
        (should (string-search "saxonche:" (buffer-string)))
        (should (string-match-p "^nxml:     " (buffer-string)))
        (goto-char (point-min))
        (search-forward "https://github.com/nivaca/py-schematron.el")
        (should (button-at (1- (point))))
        (should buffer-read-only))
      (let ((py-schematron-python "/no/such/python"))
        (py-schematron-about)
        (with-current-buffer "*py-schematron about*"
          (should (string-search "was not found" (buffer-string))))))))

;;;; M-x py-schematron-setup

(ert-deftest pysch-setup-command ()
  "The installer runs with sh, or with PowerShell on Windows."
  ;; (en Windows, expand-file-name antepone la unidad: d:/p/...)
  (should (equal (py-schematron--setup-command "/p/installers/" 'gnu/linux)
                 (list "sh" (expand-file-name "/p/installers/install.sh"))))
  (should (equal (car (py-schematron--setup-command "/p/installers/" 'windows-nt)) "powershell"))
  (should (member "Bypass" (py-schematron--setup-command "/p/installers/" 'windows-nt)))
  (should (string-suffix-p "install.ps1" (car (last (py-schematron--setup-command "/p/installers/" 'windows-nt))))))

(ert-deftest pysch-setup-reason ()
  "A failure is explained by the installer's last lines, not the command."
  (should (equal (py-schematron--setup-reason "$ sh install.sh\n\nfirst\n\nsecond\n")
                 "first second"))
  (should (equal (py-schematron--setup-reason "a\nb\nc\nd\n") "b c d"))
  (should-not (py-schematron--setup-reason "$ sh install.sh\n\n")))

(ert-deftest pysch-setup-installers-found ()
  "The package's own copy of the installers is found."
  (should (seq-find (lambda (d) (file-readable-p (expand-file-name "install.sh" d)))
                    (py-schematron--installers-candidates))))

(defun pysch-test--fake-setup (script)
  "Run `py-schematron-setup' with a fake install.sh holding SCRIPT.
The installer's folder is a temporary XDG_DATA_HOME.  Returns (BUFFER-TEXT
. MESSAGES)."
  (let* ((tmp (make-temp-file "pysch-setup-" t))
         (installers (expand-file-name "installers/" tmp))
         (process-environment (cons (concat "XDG_DATA_HOME=" tmp) process-environment))
         (messages nil)
         (py-schematron-python nil))
    (unwind-protect
        (progn
          (make-directory installers)
          (with-temp-file (expand-file-name "install.sh" installers) (insert script))
          (cl-letf (((symbol-function 'py-schematron--installers-candidates) (lambda () (list installers)))
                    ((symbol-function 'message)
                     (lambda (fmt &rest args) (push (apply #'format fmt args) messages))))
            (let ((p (py-schematron-setup)))
              (while (process-live-p p) (accept-process-output p 0.1))
              ;; (the sentinel runs after the process ends)
              (accept-process-output nil 0.2)))
          (cons (with-current-buffer py-schematron--setup-buffer (buffer-string))
                messages))
      (delete-directory tmp t))))

(ert-deftest pysch-setup-fake-success ()
  "A run that makes the environment's Python says so."
  (skip-unless (not (eq system-type 'windows-nt)))
  (let ((r (pysch-test--fake-setup
            "echo installing\nmkdir -p \"$XDG_DATA_HOME/py-schematron/venv/bin\"
printf '#!/bin/sh\\n' > \"$XDG_DATA_HOME/py-schematron/venv/bin/python\"
chmod +x \"$XDG_DATA_HOME/py-schematron/venv/bin/python\"\n")))
    (should (string-prefix-p "$ sh " (car r)))
    (should (string-search "installing" (car r)))
    (should (string-search "Done: the package now runs py-schematron.py with" (car r)))
    (should (seq-find (lambda (m) (string-search "saxonche and lxml are installed" m)) (cdr r)))))

(ert-deftest pysch-setup-fake-failure ()
  "A failure quotes the installer's own reason, and lists the common causes."
  (skip-unless (not (eq system-type 'windows-nt)))
  (let ((r (pysch-test--fake-setup
            "echo 'install.sh: py-schematron needs Python 3.14 or later, and none was found.' >&2\nexit 1\n")))
    (should (string-search "The installer failed (exit code 1)" (car r)))
    (should (string-search "Common causes:" (car r)))
    (should (seq-find (lambda (m) (and (string-search "exit code 1" m)
                                       (string-search "needs Python 3.14 or later" m)))
                      (cdr r)))))

(ert-deftest pysch-setup-real ()
  "The real installer, from the package's copy, into a temporary home.
Only with PYSCH_SETUP=1 (it downloads saxonche and lxml from PyPI);
PYSCH_SETUP_FROM names the py-schematron to install (default: the
clone next to this one)."
  (skip-unless (and (equal (getenv "PYSCH_SETUP") "1") (not (eq system-type 'windows-nt))))
  (let* ((home (make-temp-file "pysch-home-" t))
         (from (or (getenv "PYSCH_SETUP_FROM")
                   (expand-file-name "../py-schematron" pysch-test--repo)))
         (process-environment (append (list (concat "HOME=" home) (concat "XDG_DATA_HOME=" home "/data"))
                                      process-environment))
         (py-schematron-python nil)
         ;; (a default-directory written with ~ would point into the new HOME)
         (default-directory (file-name-as-directory home)))
    (unwind-protect
        (let ((p (py-schematron-setup (list "--from" from "--no-tei-stylesheets"))))
          (while (process-live-p p) (accept-process-output p 0.5))
          (accept-process-output nil 0.2)
          (with-current-buffer py-schematron--setup-buffer
            (should (string-search "Done: the package now runs py-schematron.py with" (buffer-string))))
          (should (eq 0 (call-process (py-schematron--installer-python) nil nil nil
                                      "-c" "import saxonche, lxml"))))
      (delete-directory home t))))

;;; py-schematron-tests.el ends here
