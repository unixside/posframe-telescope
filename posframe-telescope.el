;;; posframe-telescope.el --- Telescope-like fuzzy picker using posframe -*- lexical-binding: t; -*-

;; Author: lean
;; Version: 0.2.0
;; Package-Requires: ((emacs "28.1") (posframe "1.4.0"))
;; Keywords: convenience, matching, frames

;;; Commentary:

;; A Telescope-inspired floating fuzzy picker built on top of `posframe'.
;; Displays three coordinated child frames centered over the parent frame:
;; an input prompt, a filtered candidate list, and a live preview pane.
;;
;; Provided interactive commands:
;; - `posframe-telescope-find-file'
;; - `posframe-telescope-find-file-recursively'
;; - `posframe-telescope-recent-files'
;; - `posframe-telescope-switch-to-buffer'
;; - `posframe-telescope-describe-variable'
;; - `posframe-telescope-describe-function'
;; - `posframe-telescope-describe-face'
;; - `posframe-telescope-goto-line'
;;
;; Enable `posframe-telescope-mode' to remap the corresponding standard
;; Emacs commands (`find-file', `switch-to-buffer', `describe-variable',
;; `describe-function', `describe-face', `goto-line', and `recentf-open')
;; to their `posframe-telescope' counterparts.

;;; Code:

(require 'cl-lib)
(require 'help-fns)
(require 'posframe)
(require 'recentf)
(require 'seq)
(require 'subr-x)

(declare-function project-current "project" (&optional maybe-prompt dir))
(declare-function project-root "project" (project))

;;; Customization

(defgroup posframe-telescope nil
  "Telescope-like floating fuzzy picker using `posframe'."
  :group 'convenience
  :prefix "posframe-telescope-")

(defgroup posframe-telescope-faces nil
  "Faces used by `posframe-telescope'."
  :group 'posframe-telescope)

(defcustom posframe-telescope-width-ratio 0.85
  "Fraction of the parent frame width occupied by the picker."
  :type 'number
  :group 'posframe-telescope)

(defcustom posframe-telescope-height-ratio 0.80
  "Fraction of the parent frame height occupied by the picker."
  :type 'number
  :group 'posframe-telescope)

(defcustom posframe-telescope-preview-ratio 0.55
  "Fraction of the picker width reserved for the preview pane."
  :type 'number
  :group 'posframe-telescope)

(defcustom posframe-telescope-prompt-position 'bottom
  "Where to place the input posframe relative to the completions list."
  :type '(choice (const :tag "Bottom (Telescope default)" bottom)
                 (const :tag "Top" top))
  :group 'posframe-telescope)

(defcustom posframe-telescope-border-width 1
  "Border width in pixels for each picker posframe."
  :type 'integer
  :group 'posframe-telescope)

(defcustom posframe-telescope-background-color nil
  "Background color for picker posframes.
When nil, uses the background of `posframe-telescope-background', which
inherits from the `fringe' face."
  :type '(choice (const :tag "Use face background (fringe)" nil)
                 (color :tag "Color"))
  :group 'posframe-telescope)

(defcustom posframe-telescope-gap 8
  "Gap in pixels between adjacent picker posframes."
  :type 'integer
  :group 'posframe-telescope)

(defcustom posframe-telescope-max-displayed-candidates 200
  "Maximum number of candidate lines rendered in the completions buffer."
  :type 'integer
  :group 'posframe-telescope)

(defcustom posframe-telescope-preview-max-bytes 102400
  "Maximum number of bytes loaded into the preview buffer for files."
  :type 'integer
  :group 'posframe-telescope)

(defcustom posframe-telescope-preview-debounce 0.05
  "Delay in seconds before refreshing the preview after input or movement."
  :type 'number
  :group 'posframe-telescope)

(defcustom posframe-telescope-search-debounce 0.03
  "Delay in seconds before re-ranking candidates after input changes.
Set to 0 to rank synchronously on every input change."
  :type 'number
  :group 'posframe-telescope)

(defcustom posframe-telescope-use-emulated-cursor t
  "When non-nil, draw an emulated cursor in the input posframe.
The cursor follows point and blinks according to `blink-cursor-mode' and
`blink-cursor-interval'."
  :type 'boolean
  :group 'posframe-telescope)

(defcustom posframe-telescope-ignore-patterns
  '("/\\.git/" "/node_modules/" "/__pycache__/")
  "List of regular expressions matching directories excluded from file search.
Patterns are matched against both the absolute directory path and its
trailing-slash form."
  :type '(repeat regexp)
  :group 'posframe-telescope)

(defcustom posframe-telescope-ignored-directories
  '(".git" ".hg" ".svn" "node_modules" "__pycache__")
  "List of directory base names excluded from file search.
Each entry is compared with the directory's name, regardless of its
depth in the tree."
  :type '(repeat string)
  :group 'posframe-telescope)

(defcustom posframe-telescope-include-hidden t
  "When non-nil, include hidden files and directories in file search.
Hidden entries may still be excluded by `posframe-telescope-ignored-directories'
or `posframe-telescope-ignore-patterns'."
  :type 'boolean
  :group 'posframe-telescope)

(defcustom posframe-telescope-use-project-root nil
  "When non-nil, `posframe-telescope-find-file' starts from the project root."
  :type 'boolean
  :group 'posframe-telescope)

;;; Faces

(defface posframe-telescope-background
  '((t :inherit default))
  "Face whose background color is used for the picker posframes."
  :group 'posframe-telescope-faces)

(defface posframe-telescope-prompt
  '((t :inherit minibuffer-prompt :weight bold))
  "Face for the prompt prefix inside the input posframe."
  :group 'posframe-telescope-faces)

(defface posframe-telescope-border
  '((t :inherit default))
  "Face whose foreground color is used for posframe borders."
  :group 'posframe-telescope-faces)

(defface posframe-telescope-selection
  '((t :inherit highlight :extend t))
  "Face applied to the currently selected candidate line."
  :group 'posframe-telescope-faces)

(defface posframe-telescope-match
  '((t :inherit match :weight bold))
  "Face applied to matching characters inside candidates."
  :group 'posframe-telescope-faces)

(defface posframe-telescope-counter
  '((t :inherit shadow))
  "Face applied to the match count indicator in the input posframe."
  :group 'posframe-telescope-faces)

(defface posframe-telescope-cursor
  '((t :inherit cursor))
  "Face used for the emulated cursor in the input posframe."
  :group 'posframe-telescope-faces)

(defface posframe-telescope-preview-highlight
  '((t :inherit highlight :extend t))
  "Face used to highlight a target line inside the preview posframe."
  :group 'posframe-telescope-faces)

;;; Internal variables and session state

(defvar posframe-telescope--buffer-input " *posframe-input*"
  "Buffer name used for the input prompt posframe.")

(defvar posframe-telescope--buffer-completions " *posframe-completions*"
  "Buffer name used for the completions list posframe.")

(defvar posframe-telescope--buffer-preview " *posframe-preview*"
  "Buffer name used for the preview posframe.")

(defvar posframe-telescope--completions-list nil
  "Current list of filtered completion candidates for the active session.")

(cl-defstruct (posframe-telescope--session
               (:constructor posframe-telescope--make-session))
  "Runtime state for a single `posframe-telescope' interaction."
  prompt
  (prompt-end 1)
  (last-query nil)
  candidates
  ranked
  all-ranked
  candidate-index
  (index 0)
  (scroll-offset 0)
  completions-fn
  dynamic-completions-fn
  rank-fn
  preview-fn
  action-fn
  accept-raw-input-p
  parent-frame
  parent-window
  parent-buffer
  preview-timer
  search-timer
  layout
  omit-completions-p
  preview-line-numbers-p
  active-p
  result
  aborted-p
  counter-overlay
  cursor-overlay
  cursor-timer
  (cursor-visible-p t)
  preview-overlay)

(defvar posframe-telescope--session nil
  "Currently active `posframe-telescope--session' struct, or nil.")

;;; Keymap and input major mode

(defvar posframe-telescope-input-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-n") #'posframe-telescope-next)
    (define-key map (kbd "<down>") #'posframe-telescope-next)
    (define-key map (kbd "C-p") #'posframe-telescope-previous)
    (define-key map (kbd "<up>") #'posframe-telescope-previous)
    (define-key map (kbd "RET") #'posframe-telescope-accept)
    (define-key map (kbd "<return>") #'posframe-telescope-accept)
    (define-key map (kbd "C-g") #'posframe-telescope-abort)
    (define-key map (kbd "ESC ESC ESC") #'posframe-telescope-abort)
    (define-key map (kbd "M-n") #'posframe-telescope-preview-scroll-down)
    (define-key map (kbd "C-v") #'posframe-telescope-preview-scroll-down)
    (define-key map (kbd "M-p") #'posframe-telescope-preview-scroll-up)
    (define-key map (kbd "M-v") #'posframe-telescope-preview-scroll-up)
    (define-key map (kbd "C-a") #'posframe-telescope-beginning-of-line)
    (define-key map (kbd "<home>") #'posframe-telescope-beginning-of-line)
    (define-key map (kbd "TAB") #'posframe-telescope-complete)
    (define-key map (kbd "<tab>") #'posframe-telescope-complete)
    map)
  "Keymap used inside the `posframe-telescope' input posframe.")

(define-derived-mode posframe-telescope-input-mode fundamental-mode
  "Posframe-Telescope"
  "Major mode for the `posframe-telescope' input posframe buffer."
  (setq-local mode-line-format nil)
  (setq-local header-line-format nil)
  (setq-local cursor-type (unless posframe-telescope-use-emulated-cursor 'bar))
  (setq-local truncate-lines t)
  (buffer-disable-undo))

;;; Path discovery helpers

(defun posframe-telescope--ignored-directory-p (directory)
  "Return non-nil if DIRECTORY is excluded by user configuration.
Checks `posframe-telescope-ignored-directories' against the directory's
base name and `posframe-telescope-ignore-patterns' against its full path."
  (let* ((trimmed (directory-file-name directory))
         (name (file-name-nondirectory trimmed))
         (normalized (file-name-as-directory (expand-file-name trimmed))))
    (or (member name posframe-telescope-ignored-directories)
        (seq-some (lambda (re)
                    (or (string-match-p re normalized)
                        (string-match-p re trimmed)))
                  posframe-telescope-ignore-patterns))))

(defun posframe-telescope--traversable-directory-p (directory)
  "Return non-nil if DIRECTORY should be traversed.
Excludes `.'/`..', hidden directories when
`posframe-telescope-include-hidden' is nil, and directories excluded by
`posframe-telescope-ignored-directories' or
`posframe-telescope-ignore-patterns'."
  (let* ((trimmed (directory-file-name directory))
         (name (file-name-nondirectory trimmed)))
    (and (not (member name '("." "..")))
         (or posframe-telescope-include-hidden
             (not (string-prefix-p "." name)))
         (not (posframe-telescope--ignored-directory-p trimmed)))))

(defun posframe-telescope--collect-directory-tree (directory)
  "Return (FILES . DIRECTORIES) under DIRECTORY in a single traversal.
Paths are relative to DIRECTORY and directories end with a slash.
Unreadable directories are skipped without aborting the rest of the scan.
Symbolic links are included as candidates but are not traversed."
  (let* ((root (file-name-as-directory (expand-file-name directory)))
         (stack (list ""))
         (files nil)
         (directories nil))
    (while stack
      (let* ((relative (pop stack))
             (absolute (if (string-empty-p relative)
                           root
                         (expand-file-name relative root)))
             (entries (condition-case nil
                          (directory-files-and-attributes absolute nil nil t)
                        (error nil))))
        (dolist (entry entries)
          (let* ((name (car entry))
                 (attrs (cdr entry))
                 (relative-path (if (string-empty-p relative)
                                    name
                                  (concat relative "/" name)))
                 (absolute-path (expand-file-name relative-path root)))
            (unless (member name '("." ".."))
              (when (or posframe-telescope-include-hidden
                        (not (string-prefix-p "." name)))
                (if (eq t (file-attribute-type attrs))
                    (when (posframe-telescope--traversable-directory-p
                           absolute-path)
                      (push (concat relative-path "/") directories)
                      (push relative-path stack))
                  (push relative-path files))))))))
    (cons (sort files #'string<)
          (sort directories #'string<))))

(defun posframe-telescope--get-path-candidates (&optional directory)
  "Return relative files and subdirectory candidates under DIRECTORY.
When DIRECTORY is nil, `default-directory' is used."
  (let* ((dir (expand-file-name (or directory default-directory)))
         (tree (posframe-telescope--collect-directory-tree dir)))
    (delete-dups (append (cdr tree) (car tree)))))

(defun posframe-telescope--project-root ()
  "Return the current project root as a directory, or nil."
  (when (require 'project nil t)
    (let ((proj (project-current nil default-directory)))
      (when proj
        (file-name-as-directory (expand-file-name (project-root proj)))))))

(defun posframe-telescope--resolve-search-dir ()
  "Return the starting directory for `posframe-telescope-find-file'."
  (if posframe-telescope-use-project-root
      (or (posframe-telescope--project-root)
          (expand-file-name default-directory))
    (expand-file-name default-directory)))

(defun posframe-telescope--lazy-file-candidates (root query)
  "Return immediate filesystem candidates under ROOT for QUERY.
The directory part of QUERY selects which directory is listed; the last
path component filters entries through the normal picker ranking."
  (let* ((dir-part (or (file-name-directory query) ""))
         (directory (if (string-empty-p dir-part)
                        (file-name-as-directory (expand-file-name root))
                      (expand-file-name dir-part root)))
         (entries (condition-case nil
                      (directory-files-and-attributes directory nil nil t)
                    (error nil)))
         (candidates nil))
    (dolist (entry entries)
      (let* ((name (car entry))
             (attrs (cdr entry))
             (directory-entry-p (eq t (file-attribute-type attrs)))
             (path (expand-file-name name directory)))
        (unless (member name '("." ".."))
          (when (if directory-entry-p
                    (posframe-telescope--traversable-directory-p path)
                  (or posframe-telescope-include-hidden
                      (not (string-prefix-p "." name))))
            (let ((candidate (concat dir-part name)))
              (when directory-entry-p
                (setq candidate (file-name-as-directory candidate)))
              (push candidate candidates))))))
    (sort (nreverse candidates)
          (lambda (a b)
            (let ((ad (string-suffix-p "/" a))
                  (bd (string-suffix-p "/" b)))
              (if (eq ad bd)
                  (string< a b)
                ad))))))

;;; Matching and highlighting engine

(defun posframe-telescope--word-boundary-p (str index)
  "Return non-nil if INDEX in STR starts a word boundary."
  (or (= index 0)
      (let ((prev (aref str (1- index))))
        (memq prev '(?/ ?\\ ?- ?_ ?. ?\s ?\t ?:)))))

(defun posframe-telescope--fuzzy-match-token (token candidate case-fold)
  "Fuzzy-match TOKEN against CANDIDATE using CASE-FOLD.
Return (SCORE . POSITIONS) on match, or nil."
  (let* ((needle (if case-fold (downcase token) token))
         (haystack (if case-fold (downcase candidate) candidate))
         (nlen (length needle))
         (hlen (length haystack))
         (ni 0)
         (hi 0)
         (prev-match -2)
         (score 0)
         (positions nil))
    (while (and (< ni nlen) (< hi hlen))
      (when (eq (aref needle ni) (aref haystack hi))
        (setq score (+ score 10))
        (when (= hi (1+ prev-match))
          (setq score (+ score 15)))
        (when (posframe-telescope--word-boundary-p candidate hi)
          (setq score (+ score 12)))
        (when (> prev-match -1)
          (setq score (- score (min 8 (- hi prev-match 1)))))
        (push hi positions)
        (setq prev-match hi)
        (setq ni (1+ ni)))
      (setq hi (1+ hi)))
    (when (= ni nlen)
      (cons score (nreverse positions)))))

(defun posframe-telescope--match-token (token candidate case-fold)
  "Match TOKEN against CANDIDATE preferring contiguous substrings.
When CASE-FOLD is non-nil, matching ignores case.
Return (SCORE . POSITIONS) on match, or nil."
  (let* ((case-fold-search case-fold)
         (tlen (length token))
         (idx (string-search token (if case-fold (downcase candidate) candidate))))
    (cond
     (idx
      (let ((score (+ 100
                      (if (= idx 0) 30 0)
                      (if (posframe-telescope--word-boundary-p candidate idx) 20 0)
                      (max -20 (- (/ idx 2)))))
            (positions (number-sequence idx (+ idx tlen -1))))
        (cons score positions)))
     (t
      (posframe-telescope--fuzzy-match-token token candidate case-fold)))))

(defun posframe-telescope--match-candidate (query candidate)
  "Match multi-token QUERY against CANDIDATE using smart-case.
Return (SCORE . POSITIONS) when every token matches, or nil otherwise."
  (let ((trimmed (string-trim query)))
    (if (string-empty-p trimmed)
        (cons 0 nil)
      (let* ((case-fold (string= trimmed (downcase trimmed)))
             (tokens (split-string trimmed "[ \t]+" t))
             (total-score 0)
             (all-positions nil)
             (matched t))
        (while (and matched tokens)
          (let ((res (posframe-telescope--match-token
                      (car tokens) candidate case-fold)))
            (if res
                (progn
                  (setq total-score (+ total-score (car res)))
                  (setq all-positions (nconc all-positions (cdr res))))
              (setq matched nil)))
          (setq tokens (cdr tokens)))
        (when matched
          ;; Slightly prefer shorter candidates on otherwise equal matches.
          (setq total-score (- total-score (* 0.01 (length candidate))))
          (cons total-score
                (sort (delete-dups all-positions) #'<)))))))

(cl-defstruct (posframe-telescope--compiled-query
               (:constructor posframe-telescope--make-compiled-query))
  "Pre-parsed query used by the indexed candidate ranker."
  (case-fold nil)
  needles
  (empty-p nil))

(defun posframe-telescope--compile-query (query)
  "Parse QUERY for repeated matching against many candidates.
Return a `posframe-telescope--compiled-query' value."
  (let ((trimmed (string-trim query)))
    (if (string-empty-p trimmed)
        (posframe-telescope--make-compiled-query :empty-p t)
      (let* ((case-fold (string= trimmed (downcase trimmed)))
             (tokens (split-string trimmed "[ \t]+" t)))
        (posframe-telescope--make-compiled-query
         :case-fold case-fold
         :needles (if case-fold
                      (mapcar #'downcase tokens)
                    tokens))))))

(defun posframe-telescope--fuzzy-match-token-score (needle candidate haystack)
  "Return the fuzzy match score of NEEDLE in HAYSTACK, or nil.
CANDIDATE supplies the original text used for word-boundary scoring."
  (let ((nlen (length needle))
        (hlen (length haystack))
        (ni 0)
        (hi 0)
        (prev-match -2)
        (score 0))
    (while (and (< ni nlen) (< hi hlen))
      (when (eq (aref needle ni) (aref haystack hi))
        (setq score (+ score 10))
        (when (= hi (1+ prev-match))
          (setq score (+ score 15)))
        (when (posframe-telescope--word-boundary-p candidate hi)
          (setq score (+ score 12)))
        (when (> prev-match -1)
          (setq score (- score (min 8 (- hi prev-match 1)))))
        (setq prev-match hi)
        (setq ni (1+ ni)))
      (setq hi (1+ hi)))
    (when (= ni nlen)
      score)))

(defun posframe-telescope--match-token-score (needle candidate haystack)
  "Return the match score of NEEDLE in HAYSTACK, or nil.
CANDIDATE supplies the original text used for word-boundary scoring."
  (let ((idx (string-search needle haystack)))
    (if idx
        (+ 100
           (if (= idx 0) 30 0)
           (if (posframe-telescope--word-boundary-p candidate idx) 20 0)
           (max -20 (- (/ idx 2))))
      (posframe-telescope--fuzzy-match-token-score needle candidate haystack))))

(defun posframe-telescope--match-query-score (compiled candidate lower length)
  "Return the score of COMPILED matching CANDIDATE with LOWERCASE and LENGTH.
Return nil when any token does not match."
  (let ((needles (posframe-telescope--compiled-query-needles compiled))
        (haystack (if (posframe-telescope--compiled-query-case-fold compiled)
                      lower
                    candidate))
        (total-score 0)
        (matched t))
    (while (and matched needles)
      (let ((score (posframe-telescope--match-token-score
                    (car needles) candidate haystack)))
        (if score
            (setq total-score (+ total-score score))
          (setq matched nil)))
      (setq needles (cdr needles)))
    (when matched
      (- total-score (* 0.01 length)))))

(defun posframe-telescope--build-candidate-index (candidates)
  "Return a vector index for CANDIDATES.
Each entry contains the candidate string, its lowercase form, and its length."
  (let* ((count (length candidates))
         (index (make-vector count nil))
         (i 0))
    (dolist (candidate candidates index)
      (aset index i (vector candidate
                            (downcase candidate)
                            (length candidate)))
      (setq i (1+ i)))))

(defun posframe-telescope--rank-candidates-indexed (query index)
  "Return ranked (CANDIDATE . nil) entries for QUERY using INDEX.
Match positions are omitted and can be computed later for visible rows."
  (let ((compiled (posframe-telescope--compile-query query)))
    (if (posframe-telescope--compiled-query-empty-p compiled)
        (let ((result nil)
              (i 0)
              (count (length index)))
          (while (< i count)
            (push (cons (aref (aref index i) 0) nil) result)
            (setq i (1+ i)))
          (nreverse result))
      (let ((matches nil)
            (i 0)
            (count (length index)))
        (while (< i count)
          (let* ((entry (aref index i))
                 (candidate (aref entry 0))
                 (lower (aref entry 1))
                 (length (aref entry 2))
                 (score (posframe-telescope--match-query-score
                         compiled candidate lower length)))
            (when score
              (push (list score candidate length) matches)))
          (setq i (1+ i)))
        (setq matches
              (sort matches
                    (lambda (a b)
                      (or (> (car a) (car b))
                          (and (= (car a) (car b))
                               (< (nth 2 a) (nth 2 b)))))))
        (mapcar (lambda (entry) (cons (nth 1 entry) nil)) matches)))))

(defun posframe-telescope--rank-candidates (query candidates)
  "Return ranked list of (CANDIDATE . POSITIONS) matching QUERY in CANDIDATES."
  (if (string-blank-p query)
      (mapcar (lambda (c) (cons c nil)) candidates)
    (let ((matches nil))
      (dolist (cand candidates)
        (let ((res (posframe-telescope--match-candidate query cand)))
          (when res
            (push (list (car res) cand (cdr res)) matches))))
      (setq matches
            (sort matches
                  (lambda (a b)
                    (or (> (car a) (car b))
                        (and (= (car a) (car b))
                             (< (length (cadr a)) (length (cadr b))))))))
      (mapcar (lambda (entry) (cons (cadr entry) (caddr entry))) matches))))

(defun posframe-telescope--filter-candidates (query candidates)
  "Return CANDIDATES filtered and ranked against QUERY."
  (mapcar #'car (posframe-telescope--rank-candidates query candidates)))

(defun posframe-telescope--propertize-candidate (candidate positions selected-p)
  "Return a display string for CANDIDATE with POSITIONS and SELECTED-P faces."
  (let* ((str (copy-sequence candidate))
         (len (length str)))
    (dolist (pos positions)
      (when (and (integerp pos) (>= pos 0) (< pos len))
        (add-face-text-property pos (1+ pos) 'posframe-telescope-match nil str)))
    (when selected-p
      (add-face-text-property 0 len 'posframe-telescope-selection nil str))
    str))

;;; Layout calculation

(defconst posframe-telescope--left-fringe 4
  "Left fringe width in pixels for picker posframes.")

(defconst posframe-telescope--right-fringe 4
  "Right fringe width in pixels for picker posframes.")

(defun posframe-telescope--first-color (&rest candidates)
  "Return the first non-empty color string among CANDIDATES."
  (seq-find (lambda (color)
              (and (stringp color)
                   (not (string-empty-p color))))
            candidates))

(defun posframe-telescope--border-color ()
  "Return the color string used for posframe borders."
  (or (posframe-telescope--first-color
       (face-attribute 'posframe-telescope-border :foreground nil t)
       (face-attribute 'default :foreground nil t))
      "gray"))

(defun posframe-telescope--background-color ()
  "Return the background color string used for picker posframes.
Prefers `posframe-telescope-background-color', then the background of
`posframe-telescope-background' (inheriting `fringe'), falling back to
`mode-line-inactive' or `default' if unspecified."
  (or (posframe-telescope--first-color
       posframe-telescope-background-color
       (face-attribute 'posframe-telescope-background :background nil t)
       (face-attribute 'fringe :background nil t)
       (face-attribute 'mode-line-inactive :background nil t)
       (face-attribute 'default :background nil t))
      "gray20"))

(defun posframe-telescope--compute-layout (&optional parent-frame omit-completions)
  "Compute exact pixel and character geometry for the picker posframes.
Calculations are relative to PARENT-FRAME (defaulting to the selected frame).
When OMIT-COMPLETIONS is non-nil, return only `:input' and `:preview'
panes stacked vertically across the full picker width.  Otherwise return
three posframes where the left column (`input' + gap + `completions') and
`preview' share exact outer top, bottom, and combined rectangular bounds."
  (let* ((frame (or parent-frame (selected-frame)))
         (parent-w (max 640 (or (frame-pixel-width frame) 800)))
         (parent-h (max 320 (or (frame-pixel-height frame) 600)))
         (char-w (max 1 (or (ignore-errors (default-font-width)) 8)))
         (char-h (max 1 (or (ignore-errors (default-line-height)) 16)))
         (border (max 0 posframe-telescope-border-width))
         (fringes (+ posframe-telescope--left-fringe
                     posframe-telescope--right-fringe))
         (horiz-chrome (+ fringes (* 2 border)))
         (vert-chrome (* 2 border))
         (gap (max 0 posframe-telescope-gap))
         (total-w (min parent-w
                       (max (* 48 char-w)
                            (floor (* parent-w posframe-telescope-width-ratio)))))
         (total-h (min parent-h
                       (max (* 10 char-h)
                            (floor (* parent-h posframe-telescope-height-ratio)))))
         (prompt-bottom (eq posframe-telescope-prompt-position 'bottom)))
    (if omit-completions
        (let* ((pane-w-px total-w)
               (pane-text-w (max char-w (- pane-w-px horiz-chrome)))
               (pane-w-chars (max 18 (/ pane-text-w char-w)))
               (input-h-chars 1)
               (input-text-h (* input-h-chars char-h))
               (input-outer-h (+ input-text-h vert-chrome))
               (preview-outer-h (max (+ (* 4 char-h) vert-chrome)
                                     (- total-h input-outer-h gap)))
               (preview-text-h (max char-h (- preview-outer-h vert-chrome)))
               (preview-h-chars (max 4 (/ preview-text-h char-h)))
               (combined-h (+ input-outer-h gap preview-outer-h))
               (origin-x (max 0 (/ (- parent-w pane-w-px) 2)))
               (origin-y (max 0 (/ (- parent-h combined-h) 2)))
               (preview-y (if prompt-bottom
                              origin-y
                            (+ origin-y input-outer-h gap)))
               (input-y (if prompt-bottom
                            (+ origin-y preview-outer-h gap)
                          origin-y)))
          (list
           :input (list :x origin-x
                        :y input-y
                        :width pane-w-chars
                        :height input-h-chars
                        :text-width pane-text-w
                        :text-height input-text-h
                        :pixel-width pane-w-px
                        :pixel-height input-outer-h)
           :preview (list :x origin-x
                          :y preview-y
                          :width pane-w-chars
                          :height preview-h-chars
                          :text-width pane-text-w
                          :text-height preview-text-h
                          :pixel-width pane-w-px
                          :pixel-height preview-outer-h)))
      (let* ((min-pane-w (+ (* 20 char-w) horiz-chrome))
             (preview-w-px (max min-pane-w
                                (floor (* (- total-w gap)
                                          posframe-telescope-preview-ratio))))
             (left-w-px (max min-pane-w (- total-w gap preview-w-px)))
             (preview-w-px (max min-pane-w (- total-w gap left-w-px)))
             (combined-w (+ left-w-px gap preview-w-px))
             (left-text-w (max char-w (- left-w-px horiz-chrome)))
             (preview-text-w (max char-w (- preview-w-px horiz-chrome)))
             (left-w-chars (max 18 (/ left-text-w char-w)))
             (preview-w-chars (max 18 (/ preview-text-w char-w)))
             (input-h-chars 1)
             (input-text-h (* input-h-chars char-h))
             (input-outer-h (+ input-text-h vert-chrome))
             (comp-target-outer-h (max (+ (* 3 char-h) vert-chrome)
                                       (- total-h input-outer-h gap)))
             (comp-h-chars (max 3 (/ (- comp-target-outer-h vert-chrome) char-h)))
             (comp-text-h (* comp-h-chars char-h))
             (comp-outer-h (+ comp-text-h vert-chrome))
             (preview-outer-h (+ input-outer-h gap comp-outer-h))
             (preview-text-h (max char-h (- preview-outer-h vert-chrome)))
             (preview-h-chars (max 4 (/ preview-text-h char-h)))
             (origin-x (max 0 (/ (- parent-w combined-w) 2)))
             (origin-y (max 0 (/ (- parent-h preview-outer-h) 2)))
             (comp-y (if prompt-bottom
                         origin-y
                       (+ origin-y input-outer-h gap)))
             (input-y (if prompt-bottom
                          (+ origin-y comp-outer-h gap)
                        origin-y))
             (preview-x (+ origin-x left-w-px gap)))
        (list
         :input (list :x origin-x
                      :y input-y
                      :width left-w-chars
                      :height input-h-chars
                      :text-width left-text-w
                      :text-height input-text-h
                      :pixel-width left-w-px
                      :pixel-height input-outer-h)
         :completions (list :x origin-x
                            :y comp-y
                            :width left-w-chars
                            :height comp-h-chars
                            :text-width left-text-w
                            :text-height comp-text-h
                            :pixel-width left-w-px
                            :pixel-height comp-outer-h)
         :preview (list :x preview-x
                        :y origin-y
                        :width preview-w-chars
                        :height preview-h-chars
                        :text-width preview-text-w
                        :text-height preview-text-h
                        :pixel-width preview-w-px
                        :pixel-height preview-outer-h))))))

(defun posframe-telescope--make-poshandler (x y)
  "Return a posframe poshandler that places a child frame at (X . Y)."
  (lambda (_info) (cons x y)))

(defun posframe-telescope--base-frame-params (&optional accept-focus)
  "Return shared `posframe-show' keyword parameters.
When ACCEPT-FOCUS is non-nil, allow the child frame to receive keyboard focus."
  (let ((border (max 0 posframe-telescope-border-width))
        (bg (posframe-telescope--background-color)))
    (list :background-color bg
          :border-width border
          :border-color (posframe-telescope--border-color)
          :internal-border-width border
          :left-fringe posframe-telescope--left-fringe
          :right-fringe posframe-telescope--right-fringe
          :respect-header-line nil
          :respect-mode-line nil
          :lines-truncate t
          :accept-focus accept-focus
          :override-parameters `((no-other-frame . t)
                                 (cursor-type
                                  . ,(if (and accept-focus
                                              (not posframe-telescope-use-emulated-cursor))
                                         'bar
                                       nil))))))

(defun posframe-telescope--apply-frame-style-and-geometry (frame geom)
  "Apply exact pixel geometry from GEOM and matching fringe color to FRAME."
  (when (frame-live-p frame)
    (let ((bg (posframe-telescope--background-color))
          (frame-resize-pixelwise t))
      (when (stringp bg)
        (ignore-errors (set-face-background 'fringe bg frame)))
      (set-frame-size frame
                      (plist-get geom :text-width)
                      (plist-get geom :text-height)
                      t)
      (set-frame-position frame
                          (plist-get geom :x)
                          (plist-get geom :y)))))

(defun posframe-telescope--show-pane (buffer geom parent-frame accept-focus)
  "Show BUFFER as a posframe using GEOM relative to PARENT-FRAME.
When ACCEPT-FOCUS is non-nil, allow the child frame to receive focus.
Return the created or reused child frame."
  (let ((frame (apply #'posframe-show
                      buffer
                      :parent-frame parent-frame
                      :poshandler (posframe-telescope--make-poshandler
                                   (plist-get geom :x)
                                   (plist-get geom :y))
                      :width (plist-get geom :width)
                      :height (plist-get geom :height)
                      (posframe-telescope--base-frame-params accept-focus))))
    (posframe-telescope--apply-frame-style-and-geometry frame geom)
    frame))

(defun posframe-telescope--pane-frame (buffer)
  "Return the live frame displaying posframe BUFFER, or nil."
  (when (buffer-live-p (get-buffer buffer))
    (let ((win (get-buffer-window buffer t)))
      (when (window-live-p win)
        (let ((frame (window-frame win)))
          (and (frame-live-p frame) frame))))))

(defun posframe-telescope--resize-pane (buffer geom)
  "Resize and reposition the posframe for BUFFER using GEOM."
  (when-let* ((frame (posframe-telescope--pane-frame buffer)))
    (posframe-telescope--apply-frame-style-and-geometry frame geom)))

(defun posframe-telescope--recenter-preview ()
  "Keep the highlighted preview line centered after a layout change."
  (let* ((session posframe-telescope--session)
         (buf (and session (get-buffer posframe-telescope--buffer-preview)))
         (win (and (buffer-live-p buf) (get-buffer-window buf t)))
         (ov (and session (posframe-telescope--session-preview-overlay session))))
    (when (and (window-live-p win)
               (overlayp ov)
               (eq (overlay-buffer ov) buf))
      (with-current-buffer buf
        (set-window-point win (overlay-start ov)))
      (with-selected-window win
        (recenter)))))

(defun posframe-telescope--on-frame-resize (frame)
  "Resize active posframes when parent FRAME changes size."
  (let ((session posframe-telescope--session))
    (when (and session
               (posframe-telescope--session-active-p session)
               (frame-live-p frame)
               (eq frame (posframe-telescope--session-parent-frame session)))
      (let* ((omit (posframe-telescope--session-omit-completions-p session))
             (layout (posframe-telescope--compute-layout frame omit)))
        (setf (posframe-telescope--session-layout session) layout)
        (posframe-telescope--resize-pane posframe-telescope--buffer-input
                                         (plist-get layout :input))
        (posframe-telescope--resize-pane posframe-telescope--buffer-preview
                                         (plist-get layout :preview))
        (unless omit
          (posframe-telescope--resize-pane
           posframe-telescope--buffer-completions
           (plist-get layout :completions))
          (posframe-telescope--completions-update))
        (posframe-telescope--recenter-preview)))))

;;; Session helpers

(defun posframe-telescope--current-query ()
  "Return the user query currently typed into the input buffer."
  (let ((session posframe-telescope--session))
    (if (and session (buffer-live-p (get-buffer posframe-telescope--buffer-input)))
        (with-current-buffer posframe-telescope--buffer-input
          (let ((start (min (point-max)
                            (posframe-telescope--session-prompt-end session))))
            (buffer-substring-no-properties start (point-max))))
      "")))

(defun posframe-telescope--current-candidate ()
  "Return the currently selected candidate string, or nil."
  (let ((session posframe-telescope--session))
    (when session
      (let* ((ranked (posframe-telescope--session-ranked session))
             (idx (posframe-telescope--session-index session)))
        (when (and ranked (>= idx 0) (< idx (length ranked)))
          (car (nth idx ranked)))))))

(defun posframe-telescope--cancel-preview-timer ()
  "Cancel any pending preview debounce timer on the active session."
  (when-let* ((session posframe-telescope--session)
              (timer (posframe-telescope--session-preview-timer session)))
    (cancel-timer timer)
    (setf (posframe-telescope--session-preview-timer session) nil)))

(defun posframe-telescope--cancel-search-timer ()
  "Cancel any pending search debounce timer on the active session."
  (when-let* ((session posframe-telescope--session)
              (timer (posframe-telescope--session-search-timer session)))
    (cancel-timer timer)
    (setf (posframe-telescope--session-search-timer session) nil)))

(defun posframe-telescope--refresh-search-now ()
  "Apply the pending query and refresh the completions pane."
  (let ((session posframe-telescope--session))
    (when session
      (setf (posframe-telescope--session-search-timer session) nil)
      (when (posframe-telescope--session-active-p session)
        (posframe-telescope--completions-update)))))

(defun posframe-telescope--schedule-search ()
  "Schedule a debounced candidate update for the active session.
Empty queries are updated immediately."
  (let ((session posframe-telescope--session))
    (when (and session (posframe-telescope--session-active-p session))
      (posframe-telescope--cancel-search-timer)
      (if (or (<= posframe-telescope-search-debounce 0)
              (string-blank-p (posframe-telescope--current-query)))
          (posframe-telescope--completions-update)
        (setf (posframe-telescope--session-search-timer session)
              (run-with-timer
               posframe-telescope-search-debounce
               nil
               #'posframe-telescope--refresh-search-now))))))

(defun posframe-telescope--flush-pending-search ()
  "Apply a pending debounced query update immediately, if any."
  (let ((session posframe-telescope--session))
    (when (and session (posframe-telescope--session-search-timer session))
      (posframe-telescope--cancel-search-timer)
      (posframe-telescope--completions-update))))

(defun posframe-telescope--update-counter ()
  "Update the right-aligned match counter overlay in the input buffer."
  (let ((session posframe-telescope--session)
        (buf (get-buffer posframe-telescope--buffer-input)))
    (when (and session (buffer-live-p buf))
      (with-current-buffer buf
        (let* ((total (length (posframe-telescope--session-candidates session)))
               (matched (length (posframe-telescope--session-ranked session)))
               (pos (if (> matched 0)
                        (1+ (posframe-telescope--session-index session))
                      0))
               (text (format " %d/%d " pos matched))
               (ov (posframe-telescope--session-counter-overlay session)))
          (ignore total)
          (unless (overlayp ov)
            (setq ov (make-overlay (point-max) (point-max) buf t t))
            (setf (posframe-telescope--session-counter-overlay session) ov))
          (move-overlay ov (point-max) (point-max) buf)
          (let ((space (propertize
                        " " 'display
                        `(space :align-to (- right ,(length text))))))
            (overlay-put
             ov 'after-string
             (concat space
                     (propertize text 'face 'posframe-telescope-counter)))))))))

(defun posframe-telescope--clamp-index (index count)
  "Clamp INDEX into the valid range for COUNT items."
  (cond
   ((<= count 0) 0)
   ((< index 0) 0)
   ((>= index count) (1- count))
   (t index)))

(defun posframe-telescope--adjust-scroll (session)
  "Keep the selected index visible in the completions pane for SESSION."
  (let* ((comp-geom (plist-get (posframe-telescope--session-layout session)
                               :completions))
         (visible (max 1 (or (plist-get comp-geom :height) 10)))
         (idx (posframe-telescope--session-index session))
         (offset (posframe-telescope--session-scroll-offset session)))
    (cond
     ((< idx offset)
      (setf (posframe-telescope--session-scroll-offset session) idx))
     ((>= idx (+ offset visible))
      (setf (posframe-telescope--session-scroll-offset session)
            (max 0 (- idx visible -1)))))))

;;; Posframe rendering and updates

(defun posframe-telescope--completions-show ()
  "Create and display the completions posframe for the active session."
  (let* ((session posframe-telescope--session)
         (geom (plist-get (posframe-telescope--session-layout session)
                          :completions))
         (buf (get-buffer-create posframe-telescope--buffer-completions)))
    (with-current-buffer buf
      (setq-local mode-line-format nil
                  header-line-format nil
                  truncate-lines t
                  cursor-type nil))
    (posframe-telescope--show-pane
     buf geom (posframe-telescope--session-parent-frame session) nil)
    (posframe-telescope--completions-update)))

(defun posframe-telescope--preview-show ()
  "Create and display the preview posframe for the active session."
  (let* ((session posframe-telescope--session)
         (geom (plist-get (posframe-telescope--session-layout session)
                          :preview))
         (buf (get-buffer-create posframe-telescope--buffer-preview)))
    (with-current-buffer buf
      (setq-local mode-line-format nil
                  header-line-format nil
                  cursor-type nil))
    (posframe-telescope--show-pane
     buf geom (posframe-telescope--session-parent-frame session) nil)
    (posframe-telescope--refresh-preview-now)))

(defun posframe-telescope--completions-update ()
  "Re-filter candidates and refresh the completions posframe buffer.
When the active session omits the completions pane, only update the
ranking and input counter."
  (let* ((session posframe-telescope--session)
         (rank-fn (and session (posframe-telescope--session-rank-fn session))))
    (when session
      (let* ((query (posframe-telescope--current-query))
             (query-changed (not (equal query
                                        (posframe-telescope--session-last-query session)))))
        (when query-changed
          (let* ((dynamic-fn
                  (posframe-telescope--session-dynamic-completions-fn session))
                 (candidates
                  (if (functionp dynamic-fn)
                      (let ((new (condition-case nil
                                     (funcall dynamic-fn query)
                                   (error nil))))
                        (setf (posframe-telescope--session-candidates session) new)
                        (setf (posframe-telescope--session-all-ranked session)
                              (mapcar (lambda (candidate)
                                        (cons candidate nil))
                                      new))
                        (setf (posframe-telescope--session-candidate-index session)
                              (unless rank-fn
                                (posframe-telescope--build-candidate-index new)))
                        new)
                    (posframe-telescope--session-candidates session)))
                 (ranked
                  (cond
                   ((functionp rank-fn)
                    (funcall rank-fn query candidates))
                   ((string-blank-p query)
                    (or (posframe-telescope--session-all-ranked session)
                        (let ((all (mapcar (lambda (candidate)
                                             (cons candidate nil))
                                           candidates)))
                          (setf (posframe-telescope--session-all-ranked session) all)
                          all)))
                   (t
                    (posframe-telescope--rank-candidates-indexed
                     query
                     (or (posframe-telescope--session-candidate-index session)
                         (setf (posframe-telescope--session-candidate-index session)
                               (posframe-telescope--build-candidate-index
                                candidates))))))))
            (setf (posframe-telescope--session-last-query session) query)
            (setf (posframe-telescope--session-ranked session) ranked)
            (setf (posframe-telescope--session-index session) 0)
            (setf (posframe-telescope--session-scroll-offset session) 0)))
      (unless (posframe-telescope--session-omit-completions-p session)
        (posframe-telescope--adjust-scroll session)
        (let* ((buf (get-buffer-create posframe-telescope--buffer-completions))
               (ranked (posframe-telescope--session-ranked session))
               (count (length ranked))
               (idx (posframe-telescope--session-index session))
               (offset (posframe-telescope--session-scroll-offset session))
               (default-positions-p (not (functionp rank-fn)))
               (comp-geom (plist-get (posframe-telescope--session-layout session)
                                     :completions))
               (height (max 1 (or (plist-get comp-geom :height) 10)))
               (limit (min count
                           (+ offset (max height posframe-telescope-max-displayed-candidates))))
               (slice (if (> count 0)
                          (seq-subseq ranked offset (min limit (+ offset height)))
                        nil))
               (inhibit-read-only t))
          (with-current-buffer buf
            (erase-buffer)
            (if (null slice)
                (insert (propertize "  No matches" 'face 'shadow))
              (let ((row 0))
                (dolist (entry slice)
                  (let* ((abs-idx (+ offset row))
                         (selected-p (= abs-idx idx))
                         (prefix (if selected-p
                                     (propertize "> " 'face 'posframe-telescope-prompt)
                                   "  "))
                         (candidate (car entry))
                         (positions (if (and default-positions-p
                                             (not (string-blank-p query)))
                                        (cdr (posframe-telescope--match-candidate
                                              query candidate))
                                      (cdr entry)))
                         (line (posframe-telescope--propertize-candidate
                                candidate positions selected-p)))
                    (when selected-p
                      (add-face-text-property
                       0 (length prefix) 'posframe-telescope-selection nil prefix))
                    (insert prefix line "\n")
                    (setq row (1+ row))))))
            (goto-char (point-min)))
          (let ((win (get-buffer-window buf t)))
            (when (window-live-p win)
              (set-window-start win 1)))))
      (posframe-telescope--update-counter)))))

(defun posframe-telescope--preview-update (content mode &optional line)
  "Display CONTENT in the preview posframe using major MODE.
When LINE is a positive integer, highlight and center that line.
Line numbers are shown when the active session enables them."
  (let* ((session posframe-telescope--session)
         (buf (get-buffer-create posframe-telescope--buffer-preview))
         (inhibit-read-only t))
    (with-current-buffer buf
      (when (and session (overlayp (posframe-telescope--session-preview-overlay session)))
        (delete-overlay (posframe-telescope--session-preview-overlay session))
        (setf (posframe-telescope--session-preview-overlay session) nil))
      (erase-buffer)
      (insert (or content ""))
      (when (functionp mode)
        (condition-case nil
            (progn
              (delay-mode-hooks (funcall mode))
              (setq-local mode-line-format nil)
              (setq-local header-line-format nil)
              (setq-local cursor-type nil)
              (when (<= (buffer-size) posframe-telescope-preview-max-bytes)
                (font-lock-ensure)))
          (error nil)))
      ;; Major modes reset local variables, so set this after calling MODE.
      (setq-local display-line-numbers
                  (and session
                       (posframe-telescope--session-preview-line-numbers-p session)
                       t))
      (let ((target-pos (point-min)))
        (when (and (integerp line) (> line 0))
          (goto-char (point-min))
          (forward-line (1- line))
          (setq target-pos (point))
          (when session
            (let ((ov (make-overlay (line-beginning-position)
                                    (min (point-max) (1+ (line-end-position))))))
              (overlay-put ov 'face 'posframe-telescope-preview-highlight)
              (setf (posframe-telescope--session-preview-overlay session) ov))))
        (goto-char target-pos)
        (let ((win (get-buffer-window buf t)))
          (when (window-live-p win)
            (set-window-point win target-pos)
            (if (and (integerp line) (> line 0))
                (with-selected-window win
                  (recenter))
              (set-window-start win (point-min)))))))))

(defun posframe-telescope--refresh-preview-now ()
  "Compute and display the preview for the currently selected candidate."
  (let ((session posframe-telescope--session))
    (when (and session (posframe-telescope--session-active-p session))
      (let ((preview-fn (posframe-telescope--session-preview-fn session))
            (cand (posframe-telescope--current-candidate)))
        (cond
         ((null cand)
          (posframe-telescope--preview-update "" nil))
         ((functionp preview-fn)
          (let ((data (condition-case err
                          (funcall preview-fn cand)
                        (error
                         (list (format "[Preview error: %s]" (error-message-string err))
                               nil)))))
            (posframe-telescope--preview-update
             (car data) (cadr data) (caddr data))))
         (t
          (posframe-telescope--preview-update "" nil)))))))

(defun posframe-telescope--schedule-preview ()
  "Schedule a debounced preview update for the active session."
  (let ((session posframe-telescope--session))
    (when (and session (posframe-telescope--session-active-p session))
      (posframe-telescope--cancel-preview-timer)
      (if (<= posframe-telescope-preview-debounce 0)
          (posframe-telescope--refresh-preview-now)
        (setf (posframe-telescope--session-preview-timer session)
              (run-with-timer
               posframe-telescope-preview-debounce
               nil
               #'posframe-telescope--refresh-preview-now))))))

;;; Emulated input cursor

(defun posframe-telescope--cancel-cursor-timer ()
  "Cancel any pending emulated-cursor blink timer on the active session."
  (when-let* ((session posframe-telescope--session)
              (timer (posframe-telescope--session-cursor-timer session)))
    (cancel-timer timer)
    (setf (posframe-telescope--session-cursor-timer session) nil)))

(defun posframe-telescope--cursor-render ()
  "Render the emulated input cursor at point for the active session."
  (let ((session posframe-telescope--session)
        (buf (get-buffer posframe-telescope--buffer-input)))
    (when (and session
               (posframe-telescope--session-active-p session)
               (buffer-live-p buf)
               posframe-telescope-use-emulated-cursor)
      (with-current-buffer buf
        (let* ((start (max (point-min)
                           (posframe-telescope--session-prompt-end session)))
               (pos (max start (point)))
               (at-end (>= pos (point-max)))
               (visible (posframe-telescope--session-cursor-visible-p session))
               (ov (posframe-telescope--session-cursor-overlay session)))
          (unless (and (overlayp ov) (eq (overlay-buffer ov) (current-buffer)))
            (when (overlayp ov)
              (delete-overlay ov))
            (setq ov (make-overlay pos pos (current-buffer) t t))
            (overlay-put ov 'priority 1000)
            (setf (posframe-telescope--session-cursor-overlay session) ov))
          (if at-end
              (progn
                (move-overlay ov pos pos (current-buffer))
                (overlay-put ov 'face nil)
                (overlay-put ov 'after-string
                             (when visible
                               (propertize " " 'face
                                           'posframe-telescope-cursor))))
            (move-overlay ov pos (min (point-max) (1+ pos))
                          (current-buffer))
            (overlay-put ov 'after-string nil)
            (overlay-put ov 'face
                         (when visible 'posframe-telescope-cursor))))))))

(defun posframe-telescope--cursor-blink (session)
  "Toggle the emulated cursor visibility for SESSION."
  (when (and (eq session posframe-telescope--session)
             (posframe-telescope--session-active-p session))
    (setf (posframe-telescope--session-cursor-visible-p session)
          (not (posframe-telescope--session-cursor-visible-p session)))
    (posframe-telescope--cursor-render)))

(defun posframe-telescope--cursor-reset-blink ()
  "Show the emulated cursor and restart its blink timer."
  (let ((session posframe-telescope--session))
    (when (and session
               (posframe-telescope--session-active-p session)
               posframe-telescope-use-emulated-cursor)
      (setf (posframe-telescope--session-cursor-visible-p session) t)
      (posframe-telescope--cursor-render)
      (posframe-telescope--cancel-cursor-timer)
      (when (and (bound-and-true-p blink-cursor-mode)
                 (numberp blink-cursor-interval)
                 (> blink-cursor-interval 0))
        (setf (posframe-telescope--session-cursor-timer session)
              (run-with-timer
               blink-cursor-interval
               blink-cursor-interval
               #'posframe-telescope--cursor-blink
               session))))))

;;; Input buffer hooks and lifecycle

(defun posframe-telescope--on-input-change (_beg _end _len)
  "Handle edits inside the input posframe buffer."
  (let ((session posframe-telescope--session))
    (when (and session (posframe-telescope--session-active-p session))
      (posframe-telescope--cursor-reset-blink)
      (posframe-telescope--schedule-search)
      (posframe-telescope--schedule-preview))))

(defun posframe-telescope--on-post-command ()
  "Keep point outside the read-only prompt prefix and refresh the counter."
  (let ((session posframe-telescope--session))
    (when (and session (posframe-telescope--session-active-p session))
      (let ((start (posframe-telescope--session-prompt-end session)))
        (when (< (point) start)
          (goto-char start)))
      (posframe-telescope--update-counter)
      (posframe-telescope--cursor-reset-blink))))

(defun posframe-telescope--focus-parent-frame (frame)
  "Restore input focus to parent FRAME.
On PGTK, `select-frame-set-input-focus' only presents the outer GTK
window and does not move widget focus away from a hidden child frame.
Calling `x-focus-frame' with NOACTIVATE non-nil grabs the parent
frame's GTK widget instead."
  (when (frame-live-p frame)
    (ignore-errors (select-frame-set-input-focus frame))
    (when (and (featurep 'pgtk) (fboundp 'x-focus-frame))
      (ignore-errors (x-focus-frame frame t)))
    (ignore-errors (raise-frame frame))))

(defun posframe-telescope--close ()
  "Tear down posframes, timers, and hooks for the active session."
  (let ((session posframe-telescope--session))
    (posframe-telescope--cancel-preview-timer)
    (posframe-telescope--cancel-search-timer)
    (posframe-telescope--cancel-cursor-timer)
    (remove-hook 'window-size-change-functions
                 #'posframe-telescope--on-frame-resize)
    (when (buffer-live-p (get-buffer posframe-telescope--buffer-input))
      (with-current-buffer posframe-telescope--buffer-input
        (remove-hook 'after-change-functions #'posframe-telescope--on-input-change t)
        (remove-hook 'post-command-hook #'posframe-telescope--on-post-command t)))
    (when (and session (overlayp (posframe-telescope--session-counter-overlay session)))
      (delete-overlay (posframe-telescope--session-counter-overlay session)))
    (when (and session (overlayp (posframe-telescope--session-cursor-overlay session)))
      (delete-overlay (posframe-telescope--session-cursor-overlay session)))
    (when (and session (overlayp (posframe-telescope--session-preview-overlay session)))
      (delete-overlay (posframe-telescope--session-preview-overlay session)))
    (let ((parent-frame (and session
                             (posframe-telescope--session-parent-frame session)))
          (parent-window (and session
                              (posframe-telescope--session-parent-window session))))
      (when session
        (setf (posframe-telescope--session-active-p session) nil))
      ;; Select the parent frame/window before tearing down the child frames.
      (when (window-live-p parent-window)
        (ignore-errors (select-window parent-window)))
      (posframe-telescope--focus-parent-frame parent-frame)
      ;; Delete rather than hide the posframe frames: on PGTK/Wayland
      ;; hiding a focused child frame leaves the parent without focus,
      ;; while deleting it transfers focus back (Emacs bug#81260).
      (dolist (buf-name (list posframe-telescope--buffer-input
                              posframe-telescope--buffer-completions
                              posframe-telescope--buffer-preview))
        (when (get-buffer buf-name)
          (ignore-errors (posframe-delete-frame buf-name))))
      (posframe-telescope--focus-parent-frame parent-frame))
    (setq posframe-telescope--session nil)))

(defun posframe-telescope--input-show
    (prompt completions-func cmd &optional preview-func
            omit-completions preview-line-numbers-p rank-func
            dynamic-completions-func accept-raw-input)
  "Show the picker with PROMPT, COMPLETIONS-FUNC, and CMD.
COMPLETIONS-FUNC is either a function returning a list of candidate strings
or a list directly.  CMD is called with the selected candidate on acceptance.
Optional PREVIEW-FUNC receives the selected candidate and returns
\(CONTENT MODE &optional LINE\).
When OMIT-COMPLETIONS is non-nil, show only the input and preview panes.
When PREVIEW-LINE-NUMBERS-P is non-nil, show line numbers in the preview.
Optional RANK-FUNC replaces `posframe-telescope--rank-candidates' when
non-nil; it receives QUERY and the candidate list and returns ranked
\(CANDIDATE . POSITIONS) entries.
When DYNAMIC-COMPLETIONS-FUNC is non-nil, it is called with the current
query on every changed input and returns the candidate list for that query.
When ACCEPT-RAW-INPUT is non-nil, accepting with no matching candidate uses
the non-blank query itself, unless it ends with a slash."
  (when posframe-telescope--session
    (posframe-telescope--close))
  (let* ((parent-frame (selected-frame))
         (parent-window (selected-window))
         (parent-buffer (current-buffer))
         (layout (posframe-telescope--compute-layout parent-frame omit-completions))
         (candidates (if dynamic-completions-func
                         (funcall dynamic-completions-func "")
                       (if (functionp completions-func)
                           (funcall completions-func)
                         completions-func)))
         (all-ranked (mapcar (lambda (c) (cons c nil)) candidates))
         (session (posframe-telescope--make-session
                   :prompt (or prompt "> ")
                   :candidates candidates
                   :ranked all-ranked
                   :all-ranked all-ranked
                   :candidate-index
                   (unless rank-func
                     (posframe-telescope--build-candidate-index candidates))
                   :completions-fn completions-func
                   :dynamic-completions-fn dynamic-completions-func
                   :rank-fn rank-func
                   :preview-fn preview-func
                   :action-fn cmd
                   :accept-raw-input-p accept-raw-input
                   :parent-frame parent-frame
                   :parent-window parent-window
                   :parent-buffer parent-buffer
                   :layout layout
                   :omit-completions-p omit-completions
                   :preview-line-numbers-p preview-line-numbers-p
                   :active-p nil))
         (input-buf (get-buffer-create posframe-telescope--buffer-input))
         (input-geom (plist-get layout :input))
         selected aborted)
    (setq posframe-telescope--session session
          posframe-telescope--completions-list candidates)
    (with-current-buffer input-buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (posframe-telescope-input-mode)
        (use-local-map posframe-telescope-input-mode-map)
        (let ((prompt-str (propertize
                           (posframe-telescope--session-prompt session)
                           'read-only t
                           'face 'posframe-telescope-prompt
                           'field 'prompt
                           'front-sticky '(read-only)
                           'rear-nonsticky '(read-only face field))))
          (insert prompt-str))
        (setf (posframe-telescope--session-prompt-end session) (point))
        (setf (posframe-telescope--session-last-query session) "")
        (add-hook 'after-change-functions #'posframe-telescope--on-input-change nil t)
        (add-hook 'post-command-hook #'posframe-telescope--on-post-command nil t)))
    (unwind-protect
        (progn
          (unless omit-completions
            (posframe-telescope--completions-show))
          (let ((input-frame
                 (posframe-telescope--show-pane
                  input-buf input-geom parent-frame t)))
            (setf (posframe-telescope--session-active-p session) t)
            (add-hook 'window-size-change-functions
                      #'posframe-telescope--on-frame-resize)
            (posframe-telescope--preview-show)
            (posframe-telescope--update-counter)
            (posframe-telescope--cursor-reset-blink)
            (when (frame-live-p input-frame)
              (select-frame-set-input-focus input-frame)
              (select-window (frame-root-window input-frame)))
            (with-current-buffer input-buf
              (goto-char (point-max)))
            (recursive-edit))
          (setq selected (posframe-telescope--session-result session))
          (setq aborted (posframe-telescope--session-aborted-p session)))
      (posframe-telescope--close))
    (when (and (not aborted) selected (functionp cmd))
      (when (buffer-live-p parent-buffer)
        (if (window-live-p parent-window)
            (with-selected-window parent-window
              (funcall cmd selected))
          (with-current-buffer parent-buffer
            (funcall cmd selected)))))))

;;; Navigation commands

(defun posframe-telescope-next ()
  "Select the next candidate in the completions posframe."
  (interactive)
  (let ((session posframe-telescope--session))
    (when session
      (posframe-telescope--flush-pending-search)
      (let* ((count (length (posframe-telescope--session-ranked session)))
             (next (posframe-telescope--clamp-index
                    (1+ (posframe-telescope--session-index session))
                    count)))
        (setf (posframe-telescope--session-index session) next)
        (posframe-telescope--completions-update)
        (posframe-telescope--schedule-preview)))))

(defun posframe-telescope-previous ()
  "Select the previous candidate in the completions posframe."
  (interactive)
  (let ((session posframe-telescope--session))
    (when session
      (posframe-telescope--flush-pending-search)
      (let* ((count (length (posframe-telescope--session-ranked session)))
             (prev (posframe-telescope--clamp-index
                    (1- (posframe-telescope--session-index session))
                    count)))
        (setf (posframe-telescope--session-index session) prev)
        (posframe-telescope--completions-update)
        (posframe-telescope--schedule-preview)))))

(defun posframe-telescope--accept-result ()
  "Return the candidate selected for acceptance, or nil.
Sessions with `accept-raw-input-p' fall back to the non-blank query when
nothing matches, except for queries ending in a slash."
  (let ((session posframe-telescope--session))
    (or (posframe-telescope--current-candidate)
        (when (and session
                   (posframe-telescope--session-accept-raw-input-p session))
          (let ((query (posframe-telescope--current-query)))
            (when (and (not (string-blank-p query))
                       (not (string-suffix-p "/" query)))
              query))))))

(defun posframe-telescope-accept ()
  "Accept the currently selected candidate and exit the picker."
  (interactive)
  (let ((session posframe-telescope--session))
    (when session
      (posframe-telescope--flush-pending-search)
      (setf (posframe-telescope--session-result session)
            (posframe-telescope--accept-result))
      (setf (posframe-telescope--session-aborted-p session) nil)
      (exit-recursive-edit))))

(defun posframe-telescope-abort ()
  "Abort the active picker session without executing its action."
  (interactive)
  (let ((session posframe-telescope--session))
    (when session
      (setf (posframe-telescope--session-result session) nil)
      (setf (posframe-telescope--session-aborted-p session) t)
      (exit-recursive-edit))))

(defun posframe-telescope-beginning-of-line ()
  "Move point to the start of user input, right after the prompt."
  (interactive)
  (let ((session posframe-telescope--session))
    (when session
      (goto-char (posframe-telescope--session-prompt-end session)))))

(defun posframe-telescope-complete ()
  "Replace the current query with the selected candidate."
  (interactive)
  (let ((session posframe-telescope--session))
    (when session
      (posframe-telescope--flush-pending-search)
      (let ((cand (posframe-telescope--current-candidate)))
        (when cand
          (let ((start (posframe-telescope--session-prompt-end session)))
            (delete-region start (point-max))
            (insert cand)))))))

(defun posframe-telescope-preview-scroll-down ()
  "Scroll the preview posframe window down."
  (interactive)
  (when-let* ((buf (get-buffer posframe-telescope--buffer-preview))
              (win (get-buffer-window buf t)))
    (with-selected-window win
      (ignore-errors (scroll-up-command)))))

(defun posframe-telescope-preview-scroll-up ()
  "Scroll the preview posframe window up."
  (interactive)
  (when-let* ((buf (get-buffer posframe-telescope--buffer-preview))
              (win (get-buffer-window buf t)))
    (with-selected-window win
      (ignore-errors (scroll-down-command)))))

;;; Preview builders

(defun posframe-telescope--mode-for-file (path)
  "Return the major mode function associated with PATH, or nil."
  (let ((entry (assoc-default path auto-mode-alist #'string-match-p)))
    (cond
     ((functionp entry) entry)
     ((and (consp entry) (functionp (car entry))) (car entry))
     (t nil))))

(defun posframe-telescope--binary-file-p (path)
  "Return non-nil if the initial bytes of PATH contain a NUL byte."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally path nil 0 4096)
    (goto-char (point-min))
    (not (null (search-forward "\0" nil t)))))

(defun posframe-telescope--read-file-preview (path)
  "Build preview data (CONTENT MODE) for filesystem PATH."
  (cond
   ((not (file-exists-p path))
    (list (format "[File does not exist: %s]" path) nil))
   ((file-directory-p path)
    (let ((entries (condition-case nil
                       (directory-files path nil nil nil)
                     (error nil))))
      (list (if entries
                (concat (format "Directory: %s\n\n" path)
                        (mapconcat #'identity entries "\n"))
              (format "Directory: %s\n\n[Empty or unreadable]" path))
            nil)))
   ((not (file-readable-p path))
    (list (format "[Unreadable file: %s]" path) nil))
   ((posframe-telescope--binary-file-p path)
    (let ((size (file-attribute-size (file-attributes path))))
      (list (format "[Binary file: %s (%s)]"
                    (file-name-nondirectory path)
                    (if size (file-size-human-readable size) "unknown size"))
            nil)))
   (t
    (let* ((size (or (file-attribute-size (file-attributes path)) 0))
           (max-bytes posframe-telescope-preview-max-bytes)
           (truncated (> size max-bytes))
           (content
            (with-temp-buffer
              (insert-file-contents path nil 0 max-bytes)
              (when truncated
                (goto-char (point-max))
                (insert (format "\n\n[... truncated at %s of %s ...]"
                                (file-size-human-readable max-bytes)
                                (file-size-human-readable size))))
              (buffer-string))))
      (list content (posframe-telescope--mode-for-file path))))))

(defun posframe-telescope--buffer-preview (buffer-name)
  "Build preview data (CONTENT MODE LINE) for BUFFER-NAME."
  (let ((buf (get-buffer buffer-name)))
    (if (not (buffer-live-p buf))
        (list (format "[Buffer no longer live: %s]" buffer-name) nil)
      (with-current-buffer buf
        (let* ((mode major-mode)
               (line (line-number-at-pos))
               (max-bytes posframe-telescope-preview-max-bytes)
               (end (min (point-max) (+ (point-min) max-bytes)))
               (content (buffer-substring-no-properties (point-min) end)))
          (when (< end (point-max))
            (setq content
                  (concat content
                          (format "\n\n[... truncated at %s ...]"
                                  (file-size-human-readable max-bytes)))))
          (list content mode line))))))

(defun posframe-telescope--variable-preview (symbol-name)
  "Build preview documentation for variable SYMBOL-NAME."
  (let ((sym (intern-soft symbol-name)))
    (if (not sym)
        (list (format "[Unknown symbol: %s]" symbol-name) nil)
      (let* ((doc (or (documentation-property sym 'variable-documentation t)
                      "No documentation available."))
             (file (find-lisp-object-file-name sym 'defvar))
             (val-str (if (boundp sym)
                          (condition-case err
                              (pp-to-string (symbol-value sym))
                            (error (format "<error: %s>\n" (error-message-string err))))
                        "<void>\n")))
        (list (concat
               (format "Variable: %s\n" symbol-name)
               (if file (format "Defined in: %s\n" file) "")
               (make-string 40 ?-) "\n"
               "Value:\n" val-str "\n"
               "Documentation:\n" doc "\n")
              nil)))))

(defun posframe-telescope--function-preview (symbol-name)
  "Build preview documentation for function SYMBOL-NAME."
  (let ((sym (intern-soft symbol-name)))
    (if (not (and sym (fboundp sym)))
        (list (format "[Not a bound function: %s]" symbol-name) nil)
      (let* ((fn (symbol-function sym))
             (kind (cond
                    ((commandp sym) "Interactive command")
                    ((macrop fn) "Macro")
                    ((special-form-p fn) "Special form")
                    (t "Function")))
             (arglist (condition-case nil
                          (help-function-arglist sym t)
                        (error nil)))
             (doc (or (documentation sym t) "No documentation available."))
             (file (find-lisp-object-file-name sym fn)))
        (list (concat
               (format "%s: %s\n" kind symbol-name)
               (format "Signature: (%s%s)\n"
                       symbol-name
                       (if arglist (format " %s" arglist) ""))
               (if file (format "Defined in: %s\n" file) "")
               (make-string 40 ?-) "\n\n"
               doc "\n")
              nil)))))

(defun posframe-telescope--face-preview (face-name)
  "Build preview sample and attributes for face FACE-NAME."
  (let ((face (intern-soft face-name)))
    (if (not (and face (facep face)))
        (list (format "[Unknown face: %s]" face-name) nil)
      (let* ((attrs (face-all-attributes face (selected-frame)))
             (sample (propertize
                      "The quick brown fox jumps over the lazy dog.\n0123456789 ()[]{} +-=*/"
                      'face face))
             (attr-lines
              (mapconcat
               (lambda (pair)
                 (format "  %-22s %S" (car pair) (cdr pair)))
               attrs
               "\n")))
        (list (concat
               (format "Face: %s\n" face-name)
               (make-string 40 ?-) "\n"
               "Sample:\n  " sample "\n\n"
               "Attributes:\n" attr-lines "\n")
              nil)))))

;;; Candidate collectors

(defun posframe-telescope--visible-buffers ()
  "Return names of live non-internal buffers excluding picker buffers."
  (let ((excluded (list posframe-telescope--buffer-input
                        posframe-telescope--buffer-completions
                        posframe-telescope--buffer-preview)))
    (delq nil
          (mapcar (lambda (buf)
                    (let ((name (buffer-name buf)))
                      (unless (or (string-prefix-p " " name)
                                  (member name excluded))
                        name)))
                  (buffer-list)))))

(defun posframe-telescope--variable-candidates ()
  "Return sorted list of variable symbol names."
  (let (vars)
    (mapatoms
     (lambda (sym)
       (when (or (boundp sym) (custom-variable-p sym))
         (push (symbol-name sym) vars))))
    (sort vars #'string<)))

(defun posframe-telescope--function-candidates ()
  "Return sorted list of function, macro, and command symbol names."
  (let (fns)
    (mapatoms
     (lambda (sym)
       (when (fboundp sym)
         (push (symbol-name sym) fns))))
    (sort fns #'string<)))

(defun posframe-telescope--face-candidates ()
  "Return sorted list of defined face names."
  (sort (mapcar #'symbol-name (face-list)) #'string<))

(defun posframe-telescope--recent-file-candidates ()
  "Return existing recent files from `recentf-list'."
  (unless recentf-mode
    (ignore-errors (recentf-mode 1)))
  (let ((files (seq-filter #'file-exists-p recentf-list)))
    (mapcar #'abbreviate-file-name files)))

(defun posframe-telescope--buffer-line-candidates (buffer)
  "Return formatted line candidates for BUFFER."
  (with-current-buffer buffer
    (let* ((lines (split-string
                   (buffer-substring-no-properties (point-min) (point-max))
                   "\n"))
           (width (length (number-to-string (max 1 (length lines)))))
           (fmt (format "%%%dd: %%s" width))
           (lineno 1)
           (result nil))
      (dolist (text lines)
        (let ((entry (format fmt lineno text)))
          (put-text-property 0 (length entry) 'posframe-telescope-line lineno entry)
          (push entry result)
          (setq lineno (1+ lineno))))
      (nreverse result))))

(defun posframe-telescope--candidate-line-number (candidate)
  "Extract the integer line number from a `goto-line' CANDIDATE string."
  (or (get-text-property 0 'posframe-telescope-line candidate)
      (when (string-match "\\`[ \t]*\\([0-9]+\\):" candidate)
        (string-to-number (match-string 1 candidate)))
      1))

(defun posframe-telescope--goto-line-rank-candidates (query candidates)
  "Rank `goto-line' CANDIDATES for QUERY.
When QUERY is a line number, match only the candidate for that exact
line number.  Otherwise fall back to the standard fuzzy ranking."
  (let ((trimmed (string-trim query)))
    (if (string-match-p "\\`[0-9]+\\'" trimmed)
        (let* ((target (string-to-number trimmed))
               (match (seq-find
                       (lambda (candidate)
                         (= (posframe-telescope--candidate-line-number candidate)
                            target))
                       candidates)))
          (when match
            (list (cons match nil))))
      (posframe-telescope--rank-candidates query candidates))))

;;; Interactive commands

;;;###autoload
(defun posframe-telescope-find-file (&optional directory)
  "Find and open a file or directory under DIRECTORY using posframe.
Complete paths lazily like `find-file': only the immediate entries of
the directory selected by the query's directory part are listed.  Accepting
a non-existent file path opens a new buffer for it like `find-file'."
  (interactive)
  (let ((root (expand-file-name (or directory (posframe-telescope--resolve-search-dir)))))
    (posframe-telescope--input-show
     "Find file: "
     (lambda () (posframe-telescope--lazy-file-candidates root ""))
     (lambda (choice)
       (let ((target (expand-file-name choice root)))
         (if (file-directory-p target)
             (posframe-telescope-find-file target)
           (find-file target))))
     (lambda (choice)
       (posframe-telescope--read-file-preview (expand-file-name choice root)))
     nil nil nil
     (lambda (query)
       (posframe-telescope--lazy-file-candidates root query))
     t)))

;;;###autoload
(defun posframe-telescope-find-file-recursively (&optional directory)
  "Find a file recursively under DIRECTORY or the current project.
When DIRECTORY is nil, search from the current project root if there is
one, otherwise from `default-directory'."
  (interactive)
  (let ((root (expand-file-name
               (or directory
                   (posframe-telescope--project-root)
                   default-directory))))
    (posframe-telescope--input-show
     "Find file recursively: "
     (lambda () (posframe-telescope--get-path-candidates root))
     (lambda (choice)
       (let ((target (expand-file-name choice root)))
         (if (file-directory-p target)
             (posframe-telescope-find-file-recursively target)
           (find-file target))))
     (lambda (choice)
       (posframe-telescope--read-file-preview (expand-file-name choice root))))))

;;;###autoload
(defun posframe-telescope-recent-files ()
  "Open a recently visited file from `recentf-list' using posframe."
  (interactive)
  (posframe-telescope--input-show
   "Recent files: "
   #'posframe-telescope--recent-file-candidates
   (lambda (choice)
     (find-file (expand-file-name choice)))
   (lambda (choice)
     (posframe-telescope--read-file-preview (expand-file-name choice)))))

;;;###autoload
(defun posframe-telescope-switch-to-buffer ()
  "Switch to an open buffer with live preview using posframe."
  (interactive)
  (posframe-telescope--input-show
   "Buffers: "
   #'posframe-telescope--visible-buffers
   #'switch-to-buffer
   #'posframe-telescope--buffer-preview))

;;;###autoload
(defun posframe-telescope-describe-variable ()
  "Browse and describe Emacs variables with live preview using posframe."
  (interactive)
  (posframe-telescope--input-show
   "Describe variable: "
   #'posframe-telescope--variable-candidates
   (lambda (choice)
     (describe-variable (intern choice)))
   #'posframe-telescope--variable-preview))

;;;###autoload
(defun posframe-telescope-describe-function ()
  "Browse and describe Emacs functions with live preview using posframe."
  (interactive)
  (posframe-telescope--input-show
   "Describe function: "
   #'posframe-telescope--function-candidates
   (lambda (choice)
     (describe-function (intern choice)))
   #'posframe-telescope--function-preview))

;;;###autoload
(defun posframe-telescope-describe-face ()
  "Browse and describe faces with a live sample preview using posframe."
  (interactive)
  (posframe-telescope--input-show
   "Describe face: "
   #'posframe-telescope--face-candidates
   (lambda (choice)
     (describe-face (intern choice)))
   #'posframe-telescope--face-preview))

;;;###autoload
(defun posframe-telescope-goto-line ()
  "Jump to a line in the current buffer with live preview using posframe.
The candidates pane is omitted; a full-width preview with line numbers
shows the target line instead."
  (interactive)
  (let* ((source-buf (current-buffer))
         (source-name (buffer-name source-buf)))
    (posframe-telescope--input-show
     "Goto line: "
     (lambda () (posframe-telescope--buffer-line-candidates source-buf))
     (lambda (choice)
       (let ((line (posframe-telescope--candidate-line-number choice)))
         (when (buffer-live-p source-buf)
           (goto-char (point-min))
           (forward-line (1- line))
           (recenter))))
     (lambda (choice)
       (let* ((line (posframe-telescope--candidate-line-number choice))
              (preview (posframe-telescope--buffer-preview source-name)))
         (list (car preview) (cadr preview) line)))
     t
     t
     #'posframe-telescope--goto-line-rank-candidates)))

;;; Global minor mode

(defvar posframe-telescope-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map [remap find-file] #'posframe-telescope-find-file)
    (define-key map [remap recentf-open-files] #'posframe-telescope-recent-files)
    (define-key map [remap recentf-open] #'posframe-telescope-recent-files)
    (define-key map [remap switch-to-buffer] #'posframe-telescope-switch-to-buffer)
    (define-key map [remap describe-variable] #'posframe-telescope-describe-variable)
    (define-key map [remap describe-function] #'posframe-telescope-describe-function)
    (define-key map [remap describe-face] #'posframe-telescope-describe-face)
    (define-key map [remap goto-line] #'posframe-telescope-goto-line)
    map)
  "Keymap for `posframe-telescope-mode' remapping standard Emacs commands.")

;;;###autoload
(define-minor-mode posframe-telescope-mode
  "Global minor mode remapping standard commands to `posframe-telescope'."
  :global t
  :lighter " PT"
  :group 'posframe-telescope
  :keymap posframe-telescope-mode-map)

(provide 'posframe-telescope)

;;; posframe-telescope.el ends here
