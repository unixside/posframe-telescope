# posframe-telescope

A Telescope-inspired fuzzy picker for Emacs built on top of
[`posframe`](https://github.com/tumashu/posframe).

It displays coordinated floating child frames centered over the parent frame:

- an input prompt,
- a filtered candidate list,
- and a live preview pane.

`posframe-telescope-goto-line` omits the candidate list and instead shows a
full-width preview with line numbers. Active picker panes also follow parent
frame resizes and remain centered.

The picker supports fuzzy matching, multi-token queries, smart-case matching,
and previews for files, buffers, variables, functions, faces, and buffer lines.

## Requirements

- Emacs 28.1 or newer
- [`posframe`](https://github.com/tumashu/posframe) 1.4.0 or newer
- A graphical Emacs build with multi-frame support

## Installation

Clone the repository and add it to your `load-path`:

```elisp
(add-to-list 'load-path "/path/to/posframe-telescope")
(require 'posframe-telescope)
```

Or with `use-package`:

```elisp
(use-package posframe-telescope
  :load-path "/path/to/posframe-telescope"
  :commands (posframe-telescope-mode
             posframe-telescope-find-file
             posframe-telescope-find-file-recursively
             posframe-telescope-recent-files
             posframe-telescope-switch-to-buffer
             posframe-telescope-describe-variable
             posframe-telescope-describe-function
             posframe-telescope-describe-face
             posframe-telescope-goto-line)
  :config
  (posframe-telescope-mode 1))
```

## Quick start

Enable the global minor mode to remap several standard Emacs commands to their
`posframe-telescope` counterparts:

```elisp
(posframe-telescope-mode 1)
```

With the mode enabled, `find-file`, `switch-to-buffer`, `recentf-open`, and the
describe/goto-line commands open the floating picker instead of their standard
UI.

You can also invoke any command directly, even without enabling the mode.

## Commands

| Command | Description |
| --- | --- |
| `posframe-telescope-find-file` | Find and open a file or directory using lazy path completion. Only the immediate entries of the directory selected by the query path are listed. Selecting a directory reopens the picker inside it. Accepting a non-existent file path opens a new buffer for it, like `find-file`. |
| `posframe-telescope-find-file-recursively` | Recursively search the current project (or `default-directory` when not in a project) for files and directories. Selecting a directory reopens the picker inside it. |
| `posframe-telescope-recent-files` | Open a recently visited file from `recentf-list`. |
| `posframe-telescope-switch-to-buffer` | Switch to an open buffer with a live preview. |
| `posframe-telescope-describe-variable` | Browse and describe Emacs variables with a live preview. |
| `posframe-telescope-describe-function` | Browse and describe Emacs functions with a live preview. |
| `posframe-telescope-describe-face` | Browse and describe faces with a sample preview. |
| `posframe-telescope-goto-line` | Jump to a line in the current buffer. Numeric queries match the exact line number. The candidate pane is omitted; a full-width preview with line numbers highlights the target line. |

### Minor mode remappings

When `posframe-telescope-mode` is active:

| Standard command | Remapped to |
| --- | --- |
| `find-file` | `posframe-telescope-find-file` |
| `recentf-open-files` / `recentf-open` | `posframe-telescope-recent-files` |
| `switch-to-buffer` | `posframe-telescope-switch-to-buffer` |
| `describe-variable` | `posframe-telescope-describe-variable` |
| `describe-function` | `posframe-telescope-describe-function` |
| `describe-face` | `posframe-telescope-describe-face` |
| `goto-line` | `posframe-telescope-goto-line` |

## Keybindings

| Key | Action |
| --- | --- |
| `C-n`, `<down>` | Select next candidate |
| `C-p`, `<up>` | Select previous candidate |
| `RET`, `<return>` | Accept the selected candidate |
| `C-g`, `ESC ESC ESC` | Abort and close the picker |
| `M-n`, `C-v` | Scroll the preview pane down |
| `M-p`, `M-v` | Scroll the preview pane up |
| `C-a`, `<home>` | Move point to the start of the query |
| `TAB`, `<tab>` | Replace the query with the selected candidate |

## Matching and ranking

- Queries are matched against candidate paths/names using fuzzy matching.
- Multi-token queries match tokens in any order.
- Matching is smart-case: lowercase queries ignore case, while queries
  containing uppercase characters are case-sensitive.
- Exact and substring matches are ranked above scattered fuzzy matches.
- Candidate paths are indexed once per picker session, queries are parsed
  once per update, and highlight positions are computed only for visible
  rows. Input changes are debounced by `posframe-telescope-search-debounce`.

`posframe-telescope-find-file` completes paths lazily, like Emacs's
`find-file`: a query such as `src/ma` lists `src` only and filters its
immediate entries. It never recursively scans the home directory or project
tree. Accepting a path that does not exist opens a new buffer for that file
through `find-file`, so the file is created on disk when saved. Hidden
entries are included in the listed directory by default; set
`posframe-telescope-include-hidden` to `nil` to skip them.

`posframe-telescope-find-file-recursively` retains recursive discovery for
projects. It traverses each directory once, includes hidden entries according
to `posframe-telescope-include-hidden`, and prunes directories by base name
through `posframe-telescope-ignored-directories` or by full-path regexps
through `posframe-telescope-ignore-patterns`. Unreadable directories are
skipped without aborting the rest of the search, and symlinked directories
are listed without being traversed.

## Preview pane

The preview pane updates automatically as you type or move through candidates:

- **Files**: syntax-highlighted text previews, with binary file detection and a
  size limit controlled by `posframe-telescope-preview-max-bytes`.
- **Buffers**: a preview of the buffer contents.
- **Variables and functions**: documentation and current values/definitions.
- **Faces**: a visual sample of the face.
- **Goto line**: the target buffer with line numbers and the selected line
  highlighted.

## Customization

All options are available through `M-x customize-group RET posframe-telescope
RET`.

| Variable | Default | Description |
| --- | --- | --- |
| `posframe-telescope-width-ratio` | `0.85` | Fraction of the parent frame width occupied by the picker. |
| `posframe-telescope-height-ratio` | `0.80` | Fraction of the parent frame height occupied by the picker. |
| `posframe-telescope-preview-ratio` | `0.55` | Fraction of the picker width reserved for the preview pane. |
| `posframe-telescope-prompt-position` | `bottom` | Place the input pane at the `bottom` (Telescope default) or `top`. |
| `posframe-telescope-border-width` | `1` | Border width in pixels for each picker posframe. |
| `posframe-telescope-background-color` | `nil` | Background color for the posframes; `nil` uses the `posframe-telescope-background` face. |
| `posframe-telescope-gap` | `8` | Gap in pixels between adjacent picker posframes. |
| `posframe-telescope-max-displayed-candidates` | `200` | Maximum number of candidate lines rendered in the completions pane. |
| `posframe-telescope-preview-max-bytes` | `102400` | Maximum number of bytes loaded into the file preview buffer. |
| `posframe-telescope-preview-debounce` | `0.05` | Delay in seconds before refreshing the preview. |
| `posframe-telescope-search-debounce` | `0.03` | Delay in seconds before re-ranking candidates after input changes; `0` ranks synchronously. |
| `posframe-telescope-use-emulated-cursor` | `t` | Draw an emulated cursor in the input pane; set to `nil` to use the native cursor. |
| `posframe-telescope-ignore-patterns` | `("/\\.git/" "/node_modules/" "/__pycache__/")` | Regexps matching directory paths excluded from file search. |
| `posframe-telescope-ignored-directories` | `(".git" ".hg" ".svn" "node_modules" "__pycache__")` | Directory base names excluded from file search at any depth. |
| `posframe-telescope-include-hidden` | `t` | Include hidden files and directories in file search. |
| `posframe-telescope-use-project-root` | `nil` | When non-nil, `posframe-telescope-find-file` starts its lazy path completion at the project root. |

### Faces

- `posframe-telescope-background`
- `posframe-telescope-prompt`
- `posframe-telescope-border`
- `posframe-telescope-selection`
- `posframe-telescope-match`
- `posframe-telescope-counter`
- `posframe-telescope-cursor`
- `posframe-telescope-preview-highlight`

## Notes on PGTK/Wayland

On Emacs built with PGTK and running under Wayland, hiding a focused child
frame can leave the parent frame without input focus. `posframe-telescope`
therefore deletes its posframe frames when closing the picker and recreates
them on the next invocation, which allows Emacs to transfer focus back to the
parent frame reliably.

## Running tests

The repository includes ERT tests for the non-GUI components. With `posframe`
available on your `load-path`:

```sh
emacs -Q --batch -L . -L /path/to/posframe \
  -l posframe-telescope-test.el \
  -f ert-run-tests-batch-and-exit
```

If `posframe` is installed via `package.el` or `straight.el`, use its directory
as the second `-L` path. All 31 tests should pass.
