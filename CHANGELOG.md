# zimZip Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## [0.1.0-beta.7] - 2026-12-20

### Added
- New Archive builder flow: pick a format and tool, stage adds/removes/renames/folders, set options, then save to build the archive where you choose
- Settings → Behavior → "Strip macOS Specific Files" (default on): removes .DS_Store, AppleDouble ._* sidecars, __MACOSX, .Spotlight-V100, .Trashes and similar junk from archives zimZip builds or saves
- "Add to Archive" Finder quick action: pick an archive type, choose where to save, and the New Archive builder opens with the selected files pre-staged

## [0.1.0-beta.6] - 2026-12-20

### Added
- Archive Options panel to modify the options available to the selected format+binary pair.
- Wiring to supported binaries for archives along with options

### Removed
- The following Apple exclusive containers and archives: .pkg, .dmg, .sparse*, .xar

## [0.1.0-beta.5] - 2026-12-20

### Test
- Testing appcast fix. Push 2.

## [0.1.0-beta.4] - 2026-12-20

### Test
- Testing appcast fix. Push 1.

## [0.1.0-beta.3] - 2026-12-20

### Fixed
- Changed update URL with cache bursting DNS.

## [0.1.0-beta.2] - 2026-12-20

### Fixed
- Bug with appcast update check.

## [0.1.0-beta.1] - 2026-12-20

### Added
- Explore any supported archive in a native window: folder tree sidebar, Finder-style expandable file list, and archive metadata
- Extract dialog with format, destination, and folder-structure options
- Create, edit, and inspect `.zimpkg` package projects, including cloning a package from an existing one
- Finder Quick Action services: Extract here, Extract to..., Explore archive (and Explore Package / Clone Package for packages)
- Welcome screen with separate Archive and Package sections for opening or creating projects
- Settings for double-click behavior (open in zimZip vs. extract) with a preferred extract location and folder-wrapping choice
- Automatic detection of archive tools on the system (7z via Homebrew and built-in macOS binaries), with guidance when 7z is missing
- Build script automation: one script builds, signs, notarizes, installs to /Applications, creates the DMG, signs the Sparkle update, and updates appcast.xml; `--dev` mode for quick local testing
- Drag and drop archive files onto the welcome window to explore them
- Settings → Behavior pane with "Hide Welcome" (keep the welcome window open when an archive opens) and "Show extraction details" (keep the extraction summary window after finishing) toggles
- Settings → Tools: per-format tool selection — every archive format lists the tools that can handle it, the chosen tool drives extraction and listing, and missing tools show Homebrew and MacPorts install commands
- xorriso detection for ISO archives (extraction wiring still pending)
### Changed
- Tools are now searched for in MacPorts locations (`/opt/local/bin`, `/opt/local/sbin`) as well as Homebrew and system paths
- Settings window rearranged: General now holds Theme, Default handler, Manual setup, and Window size; Behavior now holds Hide Welcome, Extraction details, Double-click, Extract to, and Extract folder (formerly "Layout")
- Settings window is wider (650pt) to fit the Tools format/tool/status layout
- Settings window now keeps one fixed width across all panes and glides (instead of snapping) to each pane's height when switching tabs, anchored at the top so the title bar never moves; pane content fades in once the window settles instead of sliding behind the title bar (Safari-style, via macOS 26 `windowResizeAnchor`); pane heights are now driven by content (with a minimum height) instead of fixed per-pane values, and the Tools pane lists tools without an internal scroll area so the title bar no longer flickers while resizing
- Long option descriptions under Hide Welcome, Extraction details, and Default handler are now hover tooltips instead of inline text
### Fixed
### Removed
- Settings → File Types pane (its controls moved into General)
