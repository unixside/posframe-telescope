# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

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

[Unreleased]: https://github.com/unixside/posframe-telescope/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/unixside/posframe-telescope/releases/tag/v0.1.0
