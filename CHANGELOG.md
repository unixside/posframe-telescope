# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `posframe-telescope-find-file` accepts a non-existent file path and opens
  it as a new file, matching Emacs's `find-file` behavior.
- Emulated input cursor with consistent blinking and a customizable
  `posframe-telescope-cursor` face, controlled by
  `posframe-telescope-use-emulated-cursor`.

## [0.2.0] - 2026-12-24

### Added

- Hidden files and directories are included in file search by default, with
  `posframe-telescope-include-hidden` to opt out.
- `posframe-telescope-ignored-directories` for excluding directories by base
  name at any depth.
- `posframe-telescope-find-file-recursively` for recursive project-wide file
  search.

### Changed

- `posframe-telescope-find-file` now completes paths lazily like Emacs's
  `find-file`, listing only the directory selected by the query path instead
  of recursively scanning the entire tree.
- File discovery now traverses each directory once instead of scanning the
  tree separately for files and subdirectories.
- Candidate ranking precomputes lowercase paths and query tokens, defers
  highlight-position calculation to visible rows, and batches rapid input
  changes with `posframe-telescope-search-debounce`.

### Fixed

- Unreadable directories no longer abort candidate discovery for the rest of
  the tree.

## [0.1.0] - 2026-12-24

### Added

- Telescope-inspired floating picker with input, completions, and preview panes
  built on `posframe`.
- Interactive commands for finding files, recent files, buffers, variables,
  functions, faces, and line numbers.
- `posframe-telescope-mode` to remap corresponding standard Emacs commands.
- Fuzzy candidate matching, match highlighting, live previews, and optional
  project-root search.
- Automatic resizing and repositioning of active panes when the parent frame
  changes size.
- Two-pane `goto-line` picker with line-numbered previews and exact numeric
  line matching.

### Fixed

- Restore input focus to the parent frame after closing posframes on
  PGTK/Wayland.

[Unreleased]: https://github.com/unixside/posframe-telescope/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/unixside/posframe-telescope/releases/tag/v0.2.0
[0.1.0]: https://github.com/unixside/posframe-telescope/releases/tag/v0.1.0
