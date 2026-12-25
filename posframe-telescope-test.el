;;; posframe-telescope-test.el --- ERT tests for posframe-telescope -*- lexical-binding: t; -*-

;;; Commentary:

;; Automated unit tests for non-GUI components of `posframe-telescope'.

;;; Code:

(require 'ert)
(require 'posframe-telescope)

(defun posframe-telescope-test--make-temp-tree ()
  "Create a temporary directory tree for path discovery tests."
  (let ((root (make-temp-file "posframe-telescope-test-" t)))
    (make-directory (expand-file-name "src" root))
    (make-directory (expand-file-name "src/sub" root))
    (make-directory (expand-file-name ".git" root))
    (make-directory (expand-file-name "node_modules" root))
    (make-directory (expand-file-name ".hidden" root))
    (with-temp-file (expand-file-name "README.md" root)
      (insert "hello"))
    (with-temp-file (expand-file-name "src/main.el" root)
      (insert "(message \"hi\")\n"))
    (with-temp-file (expand-file-name "src/sub/helper.el" root)
      (insert "(defun helper () nil)\n"))
    (with-temp-file (expand-file-name ".git/config" root)
      (insert "[core]\n"))
    (with-temp-file (expand-file-name "node_modules/pkg.js" root)
      (insert "module.exports = {};\n"))
    (with-temp-file (expand-file-name ".hidden/secret.txt" root)
      (insert "secret\n"))
    root))

(ert-deftest posframe-telescope-test-traversable-directory-p ()
  "Check hidden, ignore-name, and ignore-pattern directory filtering."
  (let ((posframe-telescope-ignore-patterns '("/build/"))
        (posframe-telescope-ignored-directories '(".git" "node_modules")))
    (let ((posframe-telescope-include-hidden t))
      (should (posframe-telescope--traversable-directory-p "/tmp/project/src"))
      (should (posframe-telescope--traversable-directory-p "/tmp/project/src/"))
      (should (posframe-telescope--traversable-directory-p "/tmp/project/.hidden"))
      (should-not (posframe-telescope--traversable-directory-p "/tmp/project/.git"))
      (should-not (posframe-telescope--traversable-directory-p "/tmp/project/.git/"))
      (should-not (posframe-telescope--traversable-directory-p "/tmp/project/node_modules"))
      (should-not (posframe-telescope--traversable-directory-p "/tmp/project/build"))
      (should-not (posframe-telescope--traversable-directory-p "/tmp/project/."))
      (should-not (posframe-telescope--traversable-directory-p "/tmp/project/..")))
    (let ((posframe-telescope-include-hidden nil))
      (should (posframe-telescope--traversable-directory-p "/tmp/project/src"))
      (should-not (posframe-telescope--traversable-directory-p "/tmp/project/.hidden")))))

(ert-deftest posframe-telescope-test-path-discovery ()
  "Check recursive discovery including hidden files and ignored directories."
  (let ((root (posframe-telescope-test--make-temp-tree))
        (posframe-telescope-ignore-patterns nil)
        (posframe-telescope-ignored-directories '(".git" "node_modules")))
    (unwind-protect
        (let* ((posframe-telescope-include-hidden t)
               (all (posframe-telescope--get-path-candidates root)))
          (should (equal
                   all
                   '(".hidden/" "src/" "src/sub/"
                     ".hidden/secret.txt" "README.md"
                     "src/main.el" "src/sub/helper.el")))
          (should-not (seq-some (lambda (p) (string-match-p "\\.git" p)) all))
          (should-not (seq-some (lambda (p) (string-match-p "node_modules" p)) all))
          (let ((posframe-telescope-include-hidden nil))
            (should (equal
                     (posframe-telescope--get-path-candidates root)
                     '("src/" "src/sub/"
                       "README.md" "src/main.el" "src/sub/helper.el")))))
      (delete-directory root t))))

(ert-deftest posframe-telescope-test-ignored-directories-at-depth ()
  "Check base-name and regexp ignores apply at any depth."
  (let ((root (posframe-telescope-test--make-temp-tree))
        (posframe-telescope-ignore-patterns '("/\\.hidden/"))
        (posframe-telescope-ignored-directories
         '(".git" "node_modules" "sub")))
    (unwind-protect
        (let ((all (posframe-telescope--get-path-candidates root)))
          (should (equal all '("src/" "README.md" "src/main.el")))
          (should-not (seq-some (lambda (p) (string-match-p "sub/" p)) all)))
      (delete-directory root t))))

(ert-deftest posframe-telescope-test-lazy-file-candidates ()
  "Check path completion lists only the directory selected by the query."
  (let ((root (posframe-telescope-test--make-temp-tree))
        (posframe-telescope-ignore-patterns nil)
        (posframe-telescope-ignored-directories '(".git" "node_modules")))
    (unwind-protect
        (let ((posframe-telescope-include-hidden t))
          (should (equal (posframe-telescope--lazy-file-candidates root "")
                         '(".hidden/" "src/" "README.md")))
          (should (equal (posframe-telescope--lazy-file-candidates root "sr")
                         '(".hidden/" "src/" "README.md")))
          (should (equal (posframe-telescope--lazy-file-candidates root "src/")
                         '("src/sub/" "src/main.el")))
          (should (equal (posframe-telescope--lazy-file-candidates root "src/m")
                         '("src/sub/" "src/main.el")))
          (should (equal (posframe-telescope--lazy-file-candidates root "src/sub/")
                         '("src/sub/helper.el")))
          (should (equal (posframe-telescope--lazy-file-candidates root ".hidden/")
                         '(".hidden/secret.txt")))
          (should-not (posframe-telescope--lazy-file-candidates root "missing/"))
          (let ((posframe-telescope-include-hidden nil))
            (should (equal (posframe-telescope--lazy-file-candidates root "")
                           '("src/" "README.md")))))
      (delete-directory root t))))

(ert-deftest posframe-telescope-test-dynamic-completions-update ()
  "Check dynamic candidate sources update as the query path changes."
  (let* ((root (posframe-telescope-test--make-temp-tree))
         (input-name (generate-new-buffer-name " *posframe-input-test*"))
         (comp-name (generate-new-buffer-name " *posframe-completions-test*"))
         (posframe-telescope--buffer-input input-name)
         (posframe-telescope--buffer-completions comp-name)
         (input (get-buffer-create input-name))
         (session nil))
    (unwind-protect
        (with-current-buffer input
          (insert "> src/ma")
          (let ((posframe-telescope--session
                 (setq session
                       (posframe-telescope--make-session
                        :prompt "> "
                        :prompt-end 3
                        :candidates nil
                        :ranked nil
                        :all-ranked nil
                        :dynamic-completions-fn
                        (lambda (query)
                          (posframe-telescope--lazy-file-candidates root query))
                        :layout (posframe-telescope--compute-layout nil nil)))))
            (posframe-telescope--completions-update)
            (should (equal (posframe-telescope--session-candidates session)
                           '("src/sub/" "src/main.el")))
            (should (equal (mapcar #'car
                                   (posframe-telescope--session-ranked session))
                           '("src/main.el")))
            (with-current-buffer comp-name
              (should (equal (buffer-string) "> src/main.el\n")))))
      (when (get-buffer input-name)
        (kill-buffer input-name))
      (when (get-buffer comp-name)
        (kill-buffer comp-name))
      (delete-directory root t))))

(ert-deftest posframe-telescope-test-accept-raw-input ()
  "Check raw query acceptance fallback and candidate precedence."
  (let* ((input-name (generate-new-buffer-name " *posframe-input-test*"))
         (input (get-buffer-create input-name))
         (posframe-telescope--buffer-input input-name)
         (session (posframe-telescope--make-session
                   :prompt "> "
                   :prompt-end 3
                   :ranked nil
                   :accept-raw-input-p t))
         (posframe-telescope--session session))
    (unwind-protect
        (progn
          (with-current-buffer input
            (insert "> new.txt"))
          (should (equal (posframe-telescope--accept-result) "new.txt"))
          (with-current-buffer input
            (erase-buffer)
            (insert "> newdir/"))
          (should-not (posframe-telescope--accept-result))
          (with-current-buffer input
            (erase-buffer)
            (insert ">   "))
          (should-not (posframe-telescope--accept-result))
          (with-current-buffer input
            (erase-buffer)
            (insert "> REA"))
          (setf (posframe-telescope--session-ranked session)
                '(("README.md" . nil)))
          (should (equal (posframe-telescope--accept-result) "README.md"))
          (setf (posframe-telescope--session-ranked session) nil)
          (setf (posframe-telescope--session-accept-raw-input-p session) nil)
          (with-current-buffer input
            (erase-buffer)
            (insert "> new.txt"))
          (should-not (posframe-telescope--accept-result)))
      (kill-buffer input))))

(ert-deftest posframe-telescope-test-find-file-raw-input ()
  "Check find-file enables raw input and opens new paths or directories."
  (let* ((root (make-temp-file "posframe-telescope-test-" t))
         (sub (expand-file-name "sub" root))
         captured opened reopened)
    (make-directory sub)
    (unwind-protect
        (progn
          (cl-letf (((symbol-function 'posframe-telescope--input-show)
                     (lambda (&rest args) (setq captured args))))
            (posframe-telescope-find-file root))
          (should (eq (nth 8 captured) t))
          (cl-letf (((symbol-function 'find-file)
                     (lambda (path &rest _) (setq opened path))))
            (funcall (nth 2 captured) "new.txt"))
          (should (equal opened (expand-file-name "new.txt" root)))
          (cl-letf (((symbol-function 'posframe-telescope-find-file)
                     (lambda (&optional directory)
                       (setq reopened directory))))
            (funcall (nth 2 captured) "sub/"))
          (should (equal reopened (expand-file-name "sub/" root))))
      (delete-directory root t))))

(ert-deftest posframe-telescope-test-emulated-cursor-native-settings ()
  "Check native cursor settings when emulation is enabled or disabled."
  (let ((buf (get-buffer-create (generate-new-buffer-name " *posframe-mode-test*"))))
    (unwind-protect
        (progn
          (with-current-buffer buf
            (let ((posframe-telescope-use-emulated-cursor t))
              (posframe-telescope-input-mode)
              (should-not cursor-type)))
          (with-current-buffer buf
            (let ((posframe-telescope-use-emulated-cursor nil))
              (posframe-telescope-input-mode)
              (should (eq cursor-type 'bar))))
          (let* ((posframe-telescope-use-emulated-cursor t)
                 (override (plist-get
                            (posframe-telescope--base-frame-params t)
                            :override-parameters)))
            (should (assq 'cursor-type override))
            (should-not (cdr (assq 'cursor-type override))))
          (let* ((posframe-telescope-use-emulated-cursor nil)
                 (override (plist-get
                            (posframe-telescope--base-frame-params t)
                            :override-parameters)))
            (should (eq (cdr (assq 'cursor-type override)) 'bar))))
      (when (buffer-live-p buf)
        (kill-buffer buf)))))

(ert-deftest posframe-telescope-test-emulated-cursor-overlay ()
  "Check emulated cursor placement, blinking, and cleanup on close."
  (let* ((input-name (generate-new-buffer-name " *posframe-input-test*"))
         (comp-name (generate-new-buffer-name " *posframe-completions-test*"))
         (preview-name (generate-new-buffer-name " *posframe-preview-test*"))
         (input (get-buffer-create input-name))
         (posframe-telescope--buffer-input input-name)
         (posframe-telescope--buffer-completions comp-name)
         (posframe-telescope--buffer-preview preview-name)
         (session (posframe-telescope--make-session
                   :prompt "> "
                   :prompt-end 3
                   :active-p t))
         (posframe-telescope--session session)
         (posframe-telescope-use-emulated-cursor t)
         (blink-cursor-mode nil))
    (unwind-protect
        (progn
          (with-current-buffer input
            (insert "> main")
            (goto-char 4)
            (posframe-telescope--cursor-render)
            (let ((ov (posframe-telescope--session-cursor-overlay session)))
              (should (overlayp ov))
              (should (= (overlay-start ov) 4))
              (should (= (overlay-end ov) 5))
              (should (eq (overlay-get ov 'face)
                          'posframe-telescope-cursor))
              (should-not (overlay-get ov 'after-string)))
            (setf (posframe-telescope--session-cursor-visible-p session) nil)
            (posframe-telescope--cursor-render)
            (should-not (overlay-get
                         (posframe-telescope--session-cursor-overlay session)
                         'face))
            (setf (posframe-telescope--session-cursor-visible-p session) t)
            (goto-char (point-max))
            (posframe-telescope--cursor-render)
            (let* ((ov (posframe-telescope--session-cursor-overlay session))
                   (after (overlay-get ov 'after-string)))
              (should (= (overlay-start ov) (point-max)))
              (should (= (overlay-end ov) (point-max)))
              (should-not (overlay-get ov 'face))
              (should (stringp after))
              (should (eq (get-text-property 0 'face after)
                          'posframe-telescope-cursor))
              (setf (posframe-telescope--session-cursor-visible-p session) nil)
              (posframe-telescope--cursor-render)
              (should-not (overlay-get ov 'after-string))))
          (cl-letf (((symbol-function 'posframe-delete-frame)
                     (lambda (&rest _) nil)))
            (posframe-telescope--close))
          (should-not posframe-telescope--session)
          (should-not (overlay-buffer
                       (posframe-telescope--session-cursor-overlay session))))
      (when (and (overlayp (posframe-telescope--session-cursor-overlay session))
                 (overlay-buffer
                  (posframe-telescope--session-cursor-overlay session)))
        (delete-overlay
         (posframe-telescope--session-cursor-overlay session)))
      (when (get-buffer input-name)
        (kill-buffer input-name))
      (when (get-buffer comp-name)
        (kill-buffer comp-name))
      (when (get-buffer preview-name)
        (kill-buffer preview-name)))))

(ert-deftest posframe-telescope-test-emulated-cursor-timer ()
  "Check emulated cursor blink timer scheduling, toggling, and cancellation."
  (let* ((session (posframe-telescope--make-session :active-p t))
         (posframe-telescope--session session)
         (posframe-telescope-use-emulated-cursor t)
         (blink-cursor-mode t)
         (blink-cursor-interval 0.5)
         (scheduled 0)
         (cancelled nil)
         (timer-callback nil))
    (cl-letf (((symbol-function 'run-with-timer)
               (lambda (delay repeat function &rest args)
                 (setq scheduled (1+ scheduled)
                       timer-callback function)
                 (should (= delay 0.5))
                 (should (= repeat 0.5))
                 (should (eq (car args) session))
                 'fake-cursor-timer))
              ((symbol-function 'cancel-timer)
               (lambda (timer) (setq cancelled timer)))
              ((symbol-function 'posframe-telescope--cursor-render)
               (lambda () nil)))
      (setf (posframe-telescope--session-cursor-visible-p session) nil)
      (posframe-telescope--cursor-reset-blink)
      (should (posframe-telescope--session-cursor-visible-p session))
      (should (= scheduled 1))
      (should (eq (posframe-telescope--session-cursor-timer session)
                  'fake-cursor-timer))
      (funcall timer-callback session)
      (should-not (posframe-telescope--session-cursor-visible-p session))
      (posframe-telescope--cursor-reset-blink)
      (should (eq cancelled 'fake-cursor-timer))
      (should (posframe-telescope--session-cursor-visible-p session))
      (should (= scheduled 2))
      (setq cancelled nil)
      (posframe-telescope--cancel-cursor-timer)
      (should (eq cancelled 'fake-cursor-timer))
      (should-not (posframe-telescope--session-cursor-timer session)))))

(ert-deftest posframe-telescope-test-unreadable-directory-preserves-candidates ()
  "Check an unreadable branch does not discard the rest of the scan."
  (let* ((root (make-temp-file "posframe-telescope-unreadable-" t))
         (bad (expand-file-name "bad" root))
         (good (expand-file-name "good" root)))
    (unwind-protect
        (progn
          (make-directory bad)
          (make-directory good)
          (with-temp-file (expand-file-name "secret.txt" bad)
            (insert "secret\n"))
          (with-temp-file (expand-file-name "keep.txt" good)
            (insert "keep\n"))
          (let ((original (symbol-function 'directory-files-and-attributes)))
            (cl-letf (((symbol-function 'directory-files-and-attributes)
                       (lambda (dir &rest args)
                         (if (string-match-p "/bad/?\\'" dir)
                             (error "Permission denied")
                           (apply original dir args)))))
              (let ((all (posframe-telescope--get-path-candidates root)))
                (should (member "good/" all))
                (should (member "good/keep.txt" all))
                (should-not (member "bad/secret.txt" all))))))
      (delete-directory root t))))

(ert-deftest posframe-telescope-test-symlink-directory-not-traversed ()
  "Check symlinked directories are candidates but are not followed."
  (let ((root (posframe-telescope-test--make-temp-tree)))
    (unwind-protect
        (let ((link (expand-file-name "loop" root)))
          (condition-case nil
              (progn
                (make-symbolic-link root link)
                (let ((all (posframe-telescope--get-path-candidates root)))
                  (should (member "loop" all))
                  (should-not (seq-some
                               (lambda (p) (string-prefix-p "loop/" p))
                               all))))
            (file-error nil)))
      (delete-directory root t))))

(ert-deftest posframe-telescope-test-match-and-rank ()
  "Check empty, substring, multi-token, fuzzy, and smart-case matching."
  (let ((cands '("src/main.el" "src/sub/helper.el" "README.md" "MyFile.txt")))
    (should (equal (posframe-telescope--filter-candidates "" cands) cands))
    (should (equal (posframe-telescope--filter-candidates "   " cands) cands))
    ;; Multi-token out-of-order match.
    (should (equal (posframe-telescope--filter-candidates "helper src" cands)
                   '("src/sub/helper.el")))
    ;; Fuzzy match.
    (should (member "src/main.el"
                    (posframe-telescope--filter-candidates "smn" cands)))
    ;; Smart-case: lowercase matches uppercase; uppercase is case-sensitive.
    (should (equal (posframe-telescope--filter-candidates "myfile" cands)
                   '("MyFile.txt")))
    (should-not (posframe-telescope--filter-candidates "Myfile" cands))
    ;; Exact/substring beats scattered fuzzy match.
    (let ((ranked (posframe-telescope--filter-candidates
                   "main" '("m/a/i/n.el" "src/main.el" "main.el"))))
      (should (equal (car ranked) "main.el"))
      (should (equal (cadr ranked) "src/main.el")))))

(ert-deftest posframe-telescope-test-indexed-ranking-equivalence ()
  "Check indexed ranking preserves ordering and defers match positions."
  (let* ((candidates '("src/main.el" "src/sub/helper.el"
                       "README.md" "MyFile.txt" "m/a/i/n.el"))
         (index (posframe-telescope--build-candidate-index candidates)))
    (dolist (query '("" "   " "main" "MAIN" "helper src"
                     "smn" "myfile" "Myfile" "src/sub"))
      (let ((expected (mapcar #'car
                              (posframe-telescope--rank-candidates
                               query candidates)))
            (indexed (posframe-telescope--rank-candidates-indexed
                      query index)))
        (should (equal (mapcar #'car indexed) expected))
        (should (seq-every-p (lambda (entry) (null (cdr entry))) indexed))))))

(ert-deftest posframe-telescope-test-completions-highlights-indexed ()
  "Check indexed ranking still highlights visible matches."
  (let* ((input-name (generate-new-buffer-name " *posframe-input-test*"))
         (comp-name (generate-new-buffer-name " *posframe-completions-test*"))
         (posframe-telescope--buffer-input input-name)
         (posframe-telescope--buffer-completions comp-name)
         (input (get-buffer-create input-name))
         (candidates '("main.el" "other.el"))
         (all-ranked (mapcar (lambda (c) (cons c nil)) candidates))
         (session nil))
    (unwind-protect
        (with-current-buffer input
          (insert "> ma")
          (let ((posframe-telescope--session
                 (setq session
                       (posframe-telescope--make-session
                        :prompt "> "
                        :prompt-end 3
                        :candidates candidates
                        :ranked all-ranked
                        :all-ranked all-ranked
                        :candidate-index
                        (posframe-telescope--build-candidate-index candidates)
                        :layout (posframe-telescope--compute-layout nil nil)))))
            (posframe-telescope--completions-update)
            (with-current-buffer comp-name
              (should (equal (buffer-string) "> main.el\n"))
              (let ((face (get-text-property 3 'face)))
                (should (memq 'posframe-telescope-match
                              (if (listp face) face (list face))))))))
      (when (get-buffer input-name)
        (kill-buffer input-name))
      (when (get-buffer comp-name)
        (kill-buffer comp-name)))))

(ert-deftest posframe-telescope-test-search-debounce ()
  "Check search scheduling, immediate blank updates, and pending flushes."
  (let* ((session (posframe-telescope--make-session :active-p t))
         (posframe-telescope--session session)
         (query "ma")
         (scheduled 0)
         (cancelled nil)
         (updates 0)
         (timer nil))
    (cl-letf (((symbol-function 'posframe-telescope--current-query)
               (lambda () query))
              ((symbol-function 'run-with-timer)
               (lambda (_delay _repeat function &rest _args)
                 (setq scheduled (1+ scheduled)
                       timer function)
                 'fake-timer))
              ((symbol-function 'cancel-timer)
               (lambda (value) (setq cancelled value)))
              ((symbol-function 'posframe-telescope--completions-update)
               (lambda () (setq updates (1+ updates)))))
      (let ((posframe-telescope-search-debounce 0.03))
        (posframe-telescope--schedule-search)
        (should (= scheduled 1))
        (should (= updates 0))
        (should (eq (posframe-telescope--session-search-timer session)
                    'fake-timer))
        (posframe-telescope--flush-pending-search)
        (should (eq cancelled 'fake-timer))
        (should (= updates 1))
        (should-not (posframe-telescope--session-search-timer session))
        ;; Blank queries update immediately without scheduling a timer.
        (setq query "" scheduled 0 updates 0)
        (posframe-telescope--schedule-search)
        (should (= scheduled 0))
        (should (= updates 1))
        ;; A zero debounce also updates immediately.
        (setq query "ma" scheduled 0 updates 0)
        (let ((posframe-telescope-search-debounce 0))
          (posframe-telescope--schedule-search))
        (should (= scheduled 0))
        (should (= updates 1))))))

(ert-deftest posframe-telescope-test-propertize-candidate ()
  "Check match and selection faces on propertized candidate strings."
  (let* ((raw "src/main.el")
         (out (posframe-telescope--propertize-candidate raw '(4 5) t)))
    (should (equal out raw))
    (let ((face-at-match (get-text-property 4 'face out))
          (face-outside (get-text-property 0 'face out)))
      (should (memq 'posframe-telescope-match
                    (if (listp face-at-match) face-at-match (list face-at-match))))
      (should (memq 'posframe-telescope-selection
                    (if (listp face-at-match) face-at-match (list face-at-match))))
      (should (eq face-outside 'posframe-telescope-selection)))))

(ert-deftest posframe-telescope-test-layout-geometry ()
  "Check exact rectangular alignment for prompt positions, borders, and gaps."
  (dolist (pos '(bottom top))
    (dolist (border '(0 1 3))
      (dolist (gap '(0 8))
        (let* ((posframe-telescope-prompt-position pos)
               (posframe-telescope-border-width border)
               (posframe-telescope-gap gap)
               (layout (posframe-telescope--compute-layout))
               (input (plist-get layout :input))
               (comp (plist-get layout :completions))
               (prev (plist-get layout :preview))
               (fringes (+ posframe-telescope--left-fringe
                           posframe-telescope--right-fringe)))
          (should (> (plist-get input :width) 0))
          (should (= (plist-get input :height) 1))
          (should (>= (plist-get comp :height) 3))
          (should (>= (plist-get prev :height) 4))
          ;; Input and completions share exact left edge and outer width.
          (should (= (plist-get input :x) (plist-get comp :x)))
          (should (= (plist-get input :pixel-width) (plist-get comp :pixel-width)))
          ;; Text dimensions plus fringes/borders equal exact outer pixel size.
          (should (= (+ (plist-get input :text-width) fringes (* 2 border))
                     (plist-get input :pixel-width)))
          (should (= (+ (plist-get prev :text-width) fringes (* 2 border))
                     (plist-get prev :pixel-width)))
          (should (= (+ (plist-get prev :text-height) (* 2 border))
                     (plist-get prev :pixel-height)))
          ;; Left column and preview pane separated by exact gap.
          (should (= (+ (plist-get input :x) (plist-get input :pixel-width) gap)
                     (plist-get prev :x)))
          ;; Top and bottom outer edges match preview exactly (0px drift).
          (if (eq pos 'bottom)
              (progn
                (should (= (plist-get comp :y) (plist-get prev :y)))
                (should (= (+ (plist-get comp :y) (plist-get comp :pixel-height) gap)
                           (plist-get input :y)))
                (should (= (+ (plist-get input :y) (plist-get input :pixel-height))
                           (+ (plist-get prev :y) (plist-get prev :pixel-height)))))
            (should (= (plist-get input :y) (plist-get prev :y)))
            (should (= (+ (plist-get input :y) (plist-get input :pixel-height) gap)
                       (plist-get comp :y)))
            (should (= (+ (plist-get comp :y) (plist-get comp :pixel-height))
                       (+ (plist-get prev :y) (plist-get prev :pixel-height))))))))))

(ert-deftest posframe-telescope-test-layout-without-completions ()
  "Check two-pane layout geometry when completions are omitted."
  (dolist (pos '(bottom top))
    (dolist (border '(0 1 3))
      (dolist (gap '(0 8))
        (let* ((posframe-telescope-prompt-position pos)
               (posframe-telescope-border-width border)
               (posframe-telescope-gap gap)
               (layout (posframe-telescope--compute-layout nil t))
               (input (plist-get layout :input))
               (prev (plist-get layout :preview))
               (fringes (+ posframe-telescope--left-fringe
                           posframe-telescope--right-fringe)))
          (should-not (plist-get layout :completions))
          (should (> (plist-get input :width) 0))
          (should (= (plist-get input :height) 1))
          (should (>= (plist-get prev :height) 4))
          ;; Input and preview share exact left edge and full picker width.
          (should (= (plist-get input :x) (plist-get prev :x)))
          (should (= (plist-get input :pixel-width) (plist-get prev :pixel-width)))
          (should (> (plist-get input :pixel-width) 0))
          ;; Text dimensions plus fringes/borders equal exact outer pixel size.
          (should (= (+ (plist-get input :text-width) fringes (* 2 border))
                     (plist-get input :pixel-width)))
          (should (= (+ (plist-get prev :text-width) fringes (* 2 border))
                     (plist-get prev :pixel-width)))
          (should (= (+ (plist-get input :text-height) (* 2 border))
                     (plist-get input :pixel-height)))
          (should (= (+ (plist-get prev :text-height) (* 2 border))
                     (plist-get prev :pixel-height)))
          ;; Panes are stacked and separated by the exact gap.
          (if (eq pos 'bottom)
              (should (= (+ (plist-get prev :y) (plist-get prev :pixel-height) gap)
                         (plist-get input :y)))
            (should (= (+ (plist-get input :y) (plist-get input :pixel-height) gap)
                       (plist-get prev :y)))))))))

(ert-deftest posframe-telescope-test-preview-line-numbers ()
  "Check preview line-number flag survives major mode setup and toggles."
  (let* ((posframe-telescope--buffer-preview
          (generate-new-buffer-name " *posframe-preview-test*"))
         (session (posframe-telescope--make-session
                   :active-p t
                   :preview-line-numbers-p t)))
    (unwind-protect
        (progn
          (let ((posframe-telescope--session session))
            (posframe-telescope--preview-update
             "(defun demo ()\n  (message \"hi\"))" #'emacs-lisp-mode 2))
          (with-current-buffer posframe-telescope--buffer-preview
            (should display-line-numbers))
          (should (overlayp (posframe-telescope--session-preview-overlay session)))
          (setf (posframe-telescope--session-preview-line-numbers-p session) nil)
          (let ((posframe-telescope--session session))
            (posframe-telescope--preview-update "plain text" nil))
          (with-current-buffer posframe-telescope--buffer-preview
            (should-not display-line-numbers)))
      (when (get-buffer posframe-telescope--buffer-preview)
        (kill-buffer posframe-telescope--buffer-preview)))))

(ert-deftest posframe-telescope-test-omit-completions-update ()
  "Check ranking updates without creating a completions buffer when omitted."
  (let* ((input-name (generate-new-buffer-name " *posframe-input-test*"))
         (comp-name (generate-new-buffer-name " *posframe-completions-test*"))
         (posframe-telescope--buffer-input input-name)
         (posframe-telescope--buffer-completions comp-name)
         (input (get-buffer-create input-name))
         (session nil))
    (unwind-protect
        (with-current-buffer input
          (insert "> be")
          (let ((posframe-telescope--session
                 (setq session
                       (posframe-telescope--make-session
                        :prompt "> "
                        :prompt-end 3
                        :candidates '("alpha" "beta")
                        :ranked (mapcar (lambda (c) (cons c nil))
                                        '("alpha" "beta"))
                        :layout (posframe-telescope--compute-layout nil t)
                        :omit-completions-p t))))
            (posframe-telescope--completions-update)
            (should (equal (mapcar #'car
                                   (posframe-telescope--session-ranked session))
                           '("beta")))
            (should (equal (posframe-telescope--session-last-query session) "be"))
            (should-not (get-buffer comp-name))
            (should (overlayp (posframe-telescope--session-counter-overlay session)))))
      (when (get-buffer input-name)
        (kill-buffer input-name))
      (when (get-buffer comp-name)
        (kill-buffer comp-name)))))

(ert-deftest posframe-telescope-test-appearance-params ()
  "Check background color resolution and border-width frame parameters."
  (let ((posframe-telescope-border-width 3)
        (posframe-telescope-background-color "#1e222a"))
    (should (equal (posframe-telescope--background-color) "#1e222a"))
    (let ((params (posframe-telescope--base-frame-params nil)))
      (should (equal (plist-get params :background-color) "#1e222a"))
      (should (= (plist-get params :border-width) 3))
      (should (= (plist-get params :internal-border-width) 3))))
  (let ((posframe-telescope-background-color nil))
    (should (stringp (posframe-telescope--background-color)))
    (should (stringp (posframe-telescope--border-color)))))

(ert-deftest posframe-telescope-test-clamp-and-scroll ()
  "Check index clamping and scroll offset updates."
  (should (= (posframe-telescope--clamp-index -3 10) 0))
  (should (= (posframe-telescope--clamp-index 15 10) 9))
  (should (= (posframe-telescope--clamp-index 4 10) 4))
  (should (= (posframe-telescope--clamp-index 0 0) 0))
  (let ((session (posframe-telescope--make-session
                  :layout '(:completions (:height 5))
                  :index 7
                  :scroll-offset 0)))
    (posframe-telescope--adjust-scroll session)
    (should (= (posframe-telescope--session-scroll-offset session) 3))
    (setf (posframe-telescope--session-index session) 1)
    (posframe-telescope--adjust-scroll session)
    (should (= (posframe-telescope--session-scroll-offset session) 1))))

(ert-deftest posframe-telescope-test-file-preview ()
  "Check text, truncated, binary, directory, and missing file previews."
  (let* ((root (posframe-telescope-test--make-temp-tree))
         (text-file (expand-file-name "src/main.el" root))
         (bin-file (expand-file-name "blob.bin" root))
         (big-file (expand-file-name "big.txt" root))
         (posframe-telescope-preview-max-bytes 64))
    (unwind-protect
        (progn
          (with-temp-file bin-file
            (set-buffer-multibyte nil)
            (insert "ABC\0DEF"))
          (with-temp-file big-file
            (insert (make-string 200 ?x)))
          (let ((txt (posframe-telescope--read-file-preview text-file)))
            (should (string-match-p "message" (car txt)))
            (should (eq (cadr txt) 'emacs-lisp-mode)))
          (let ((bin (posframe-telescope--read-file-preview bin-file)))
            (should (string-match-p "Binary file" (car bin)))
            (should-not (cadr bin)))
          (let ((big (posframe-telescope--read-file-preview big-file)))
            (should (string-match-p "truncated" (car big))))
          (let ((dir (posframe-telescope--read-file-preview root)))
            (should (string-match-p "Directory:" (car dir))))
          (let ((missing (posframe-telescope--read-file-preview
                          (expand-file-name "nope.txt" root))))
            (should (string-match-p "does not exist" (car missing)))))
      (delete-directory root t))))

(ert-deftest posframe-telescope-test-candidate-collectors ()
  "Check buffer, variable, function, face, and goto-line candidate builders."
  (should (member "posframe-telescope-find-file"
                  (posframe-telescope--function-candidates)))
  (should (member "posframe-telescope-gap"
                  (posframe-telescope--variable-candidates)))
  (should (member "posframe-telescope-prompt"
                  (posframe-telescope--face-candidates)))
  (with-temp-buffer
    (insert "alpha\nbeta\ngamma")
    (let ((lines (posframe-telescope--buffer-line-candidates (current-buffer))))
      (should (= (length lines) 3))
      (should (= (posframe-telescope--candidate-line-number (nth 1 lines)) 2))
      (should (string-match-p "beta" (nth 1 lines)))))
  (let ((bufs (posframe-telescope--visible-buffers)))
    (should-not (member posframe-telescope--buffer-input bufs))
    (should-not (member posframe-telescope--buffer-completions bufs))
    (should-not (member posframe-telescope--buffer-preview bufs))))

(ert-deftest posframe-telescope-test-goto-line-options ()
  "Check goto-line omits completions and enables preview line numbers."
  (with-temp-buffer
    (insert "alpha\nbeta\ngamma\n")
    (let (captured)
      (cl-letf (((symbol-function 'posframe-telescope--input-show)
                 (lambda (&rest args)
                   (setq captured args))))
        (posframe-telescope-goto-line))
      (should captured)
      ;; Args: PROMPT COMPLETIONS-FUNC CMD PREVIEW-FUNC
      ;;       OMIT-COMPLETIONS PREVIEW-LINE-NUMBERS-P RANK-FUNC
      (should (nth 3 captured))
      (should (eq (nth 4 captured) t))
      (should (eq (nth 5 captured) t))
      (should (eq (nth 6 captured)
                  #'posframe-telescope--goto-line-rank-candidates)))))

(ert-deftest posframe-telescope-test-goto-line-exact-number-match ()
  "Check numeric goto-line queries match only the exact line number."
  (with-temp-buffer
    (dotimes (i 100)
      (insert (format "line %d\n" (1+ i))))
    (let* ((candidates (posframe-telescope--buffer-line-candidates
                        (current-buffer)))
           (ranked-10 (posframe-telescope--goto-line-rank-candidates
                       "10" candidates))
           (ranked-100 (posframe-telescope--goto-line-rank-candidates
                        "100" candidates))
           (ranked-text (posframe-telescope--goto-line-rank-candidates
                         "line 42" candidates)))
      (should (= (length ranked-10) 1))
      (should (= (posframe-telescope--candidate-line-number
                  (car (car ranked-10)))
                 10))
      (should (= (length ranked-100) 1))
      (should (= (posframe-telescope--candidate-line-number
                  (car (car ranked-100)))
                 100))
      (should-not (posframe-telescope--goto-line-rank-candidates
                   "999" candidates))
      (should (= (posframe-telescope--candidate-line-number
                  (car (car ranked-text)))
                 42)))))

(ert-deftest posframe-telescope-test-resize-pane ()
  "Check resize-pane applies geometry only when a pane frame exists."
  (let ((applied nil)
        (geom '(:x 10 :y 20)))
    (cl-letf (((symbol-function 'posframe-telescope--pane-frame)
               (lambda (_buffer) 'pane-frame))
              ((symbol-function 'posframe-telescope--apply-frame-style-and-geometry)
               (lambda (frame geometry)
                 (setq applied (list frame geometry)))))
      (posframe-telescope--resize-pane "pane-buffer" geom)
      (should (equal applied (list 'pane-frame geom))))
    (setq applied nil)
    (cl-letf (((symbol-function 'posframe-telescope--pane-frame)
               (lambda (_buffer) nil)))
      (posframe-telescope--resize-pane "pane-buffer" geom)
      (should-not applied))))

(ert-deftest posframe-telescope-test-resize-handler ()
  "Check parent resizes recompute layout and update visible panes."
  (let* ((frame (selected-frame))
         (layout-calls nil)
         (resized nil)
         (completions-updated 0)
         (recentered 0)
         (new-layout '(:input (:x 1) :completions (:x 2) :preview (:x 3)))
         (session (posframe-telescope--make-session
                   :parent-frame frame
                   :active-p t
                   :omit-completions-p nil
                   :layout nil))
         (posframe-telescope--session session))
    (cl-letf (((symbol-function 'posframe-telescope--compute-layout)
               (lambda (&optional f omit)
                 (push (list f omit) layout-calls)
                 new-layout))
              ((symbol-function 'posframe-telescope--resize-pane)
               (lambda (buffer geometry)
                 (push (cons buffer geometry) resized)))
              ((symbol-function 'posframe-telescope--completions-update)
               (lambda () (setq completions-updated (1+ completions-updated))))
              ((symbol-function 'posframe-telescope--recenter-preview)
               (lambda () (setq recentered (1+ recentered)))))
      (posframe-telescope--on-frame-resize frame)
      (should (equal layout-calls (list (list frame nil))))
      (should (equal (posframe-telescope--session-layout session) new-layout))
      (should (= (length resized) 3))
      (should (member (cons posframe-telescope--buffer-input
                            (plist-get new-layout :input))
                      resized))
      (should (member (cons posframe-telescope--buffer-completions
                            (plist-get new-layout :completions))
                      resized))
      (should (member (cons posframe-telescope--buffer-preview
                            (plist-get new-layout :preview))
                      resized))
      (should (= completions-updated 1))
      (should (= recentered 1))
      ;; Resizes of other frames are ignored.
      (setq resized nil)
      (posframe-telescope--on-frame-resize 'other-frame)
      (should-not resized)
      (should (= completions-updated 1))
      ;; Sessions without completions resize only input and preview.
      (setf (posframe-telescope--session-omit-completions-p session) t)
      (setq resized nil layout-calls nil completions-updated 0)
      (posframe-telescope--on-frame-resize frame)
      (should (equal layout-calls (list (list frame t))))
      (should (= (length resized) 2))
      (should (member (cons posframe-telescope--buffer-input
                            (plist-get new-layout :input))
                      resized))
      (should (member (cons posframe-telescope--buffer-preview
                            (plist-get new-layout :preview))
                      resized))
      (should (zerop completions-updated))
      ;; Inactive sessions ignore resizes.
      (setf (posframe-telescope--session-active-p session) nil)
      (setq resized nil)
      (posframe-telescope--on-frame-resize frame)
      (should-not resized))))

(ert-deftest posframe-telescope-test-symbol-previews ()
  "Check variable, function, and face preview builders."
  (let ((vprev (posframe-telescope--variable-preview "posframe-telescope-gap"))
        (fprev (posframe-telescope--function-preview "posframe-telescope-find-file"))
        (faceprev (posframe-telescope--face-preview "posframe-telescope-prompt")))
    (should (string-match-p "Variable: posframe-telescope-gap" (car vprev)))
    (should (string-match-p "Signature: (posframe-telescope-find-file" (car fprev)))
    (should (string-match-p "Face: posframe-telescope-prompt" (car faceprev)))))

(ert-deftest posframe-telescope-test-minor-mode-remaps ()
  "Check global minor mode command remappings on enable and disable."
  (unwind-protect
      (progn
        (posframe-telescope-mode 1)
        (should posframe-telescope-mode)
        (should (eq (command-remapping 'find-file) #'posframe-telescope-find-file))
        (should (eq (command-remapping 'recentf-open-files) #'posframe-telescope-recent-files))
        (should (eq (command-remapping 'recentf-open) #'posframe-telescope-recent-files))
        (should (eq (command-remapping 'switch-to-buffer) #'posframe-telescope-switch-to-buffer))
        (should (eq (command-remapping 'describe-variable) #'posframe-telescope-describe-variable))
        (should (eq (command-remapping 'describe-function) #'posframe-telescope-describe-function))
        (should (eq (command-remapping 'describe-face) #'posframe-telescope-describe-face))
        (should (eq (command-remapping 'goto-line) #'posframe-telescope-goto-line))
        (should (eq (key-binding (kbd "C-x C-f"))
                    #'posframe-telescope-find-file))
        (should (eq (key-binding (kbd "C-x b"))
                    #'posframe-telescope-switch-to-buffer))
        (should (eq (key-binding (kbd "C-h v"))
                    #'posframe-telescope-describe-variable))
        (should (eq (key-binding (kbd "C-h f"))
                    #'posframe-telescope-describe-function))
        (should (eq (key-binding (kbd "M-g g"))
                    #'posframe-telescope-goto-line))
        (posframe-telescope-mode -1)
        (should-not posframe-telescope-mode)
        (should-not (command-remapping 'find-file))
        (should-not (command-remapping 'switch-to-buffer))
        (should-not (command-remapping 'goto-line))
        (should (eq (key-binding (kbd "C-x C-f")) #'find-file)))
    (posframe-telescope-mode -1)))

(provide 'posframe-telescope-test)

;;; posframe-telescope-test.el ends here
