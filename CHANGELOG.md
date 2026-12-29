# honeyBundle Changelog

All notable changes to this project will be documented in this file.

H3 Headings in order of appearance must be:
- Added
- Changed
- Deprecated
- Removed
- Fixed
- Security
- Notes

***-beta*** tagged entries get rolled into the next non-beta tagged changed. `[Unreleased]` is kept at the top as the placeholder for the next ***non-beta*** release, capturing the release notes.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## [Unreleased]

### Added
- A separate DMG signing identity: `BuildOptions.applicationIdentity` (persisted in `schema.json`), a DMG identity picker in the Signing & Notarization pane, and Settings → Packages defaults for Installer identity, DMG identity, notary profile, and identifier domain. New `.honeypkg` projects are seeded from those Settings values — installer and DMG identities plus notary profile and identifier domain — so the builder opens with the defaults already filled in instead of starting blank
- Unsaved-changes prompts: a Save / Don't Save / Cancel prompt before Build, Build and Bundle .DMG, and Share as .zip; the same prompt on builder window close; and a save-on-quit pass that walks every dirty `.honeypkg` window in path order before the app terminates

### Changed
- The DMG chain now signs the disk image with `codesign` using the Application identity (falling back to the pkg's Installer identity when no DMG pick is set); picking an Installer identity auto-fills the same-team Application identity, and an unsigned DMG now warns "Pick a Developer ID Application identity for the DMG" instead of failing silently
- Picking a notary profile — typing a name in the Signing pane or storing one via Add Profile — now also turns on "Notarize after signing", so a validated profile is actually used instead of sitting idle while the build gates on both the toggle and the profile
- `security find-identity` is now called without `-p codesigning`: the legacy codesigning OID filter hid Developer ID Installer certificates (they carry the Apple Installer EKU, 1.2.840.113635.100.4.13) even after the pair was installed in the keychain, in both the builder's signing picker and the Settings → Packages pickers
- The Signing & Notarization identity pickers are left-aligned under their headers with the trailing space instead of drifting to the center

### Fixed
- `spctl verify` reporting a signed-but-unnotarized pkg or DMG as failed: the "Unnotarized Developer ID" rejection is now a warning ("Signed, not notarized — Gatekeeper will reject until notarized") and `verified` stays false, reserving failure for real assessment errors
- The `diskutil image` build path failing with "Failed to launch /usr/bin/diskutil": `diskutil` lives in `/usr/sbin`, not `/usr/bin`

## [1.2.0-beta.01]

### Added
- The `.honeypkg` package builder (WP1–WP6): an ordered-tree schema model with flat vs distribution project kinds locked at type-first creation, project clone/create, editor panes for payload, scripts, general, distribution, requirements, build, and signing, and a build pipeline that stages payload and scripts into a temp workspace before invoking `pkgbuild`/`productbuild` with an activity log
- A read-only `PkgViewer` for `.pkg` files split from the `PkgEditor`, which is now `.honeypkg`-only; opening a `.honeypkg` project (create, open, or double-click) lands in the builder window
- A Finder-style payload destination tree: template folders (the `/Library` hierarchy, `/Applications`, `/Users/Shared`) shown greyed when empty, user-defined empty stage-path folders, selection-aware add (files and folders drop into the folder you have selected), and drag-and-drop placement with a diamond-and-line drop indicator
- A payload inspector with editable ownership (preset dropdowns with a Custom… free-text option), a live permission matrix plus a read-only symbolic permissions line (`--dx-r-w-`), and a "Do not modify" flag that leaves an existing destination folder's permissions and ownership untouched at build time
- Staged bundle conversions: making a payload file, script, or helper bundled marks the project dirty and stages the copy, with nothing touching disk until SAVE — then the file is copied into the `.honeypkg` and the mode locks to bundled
- Script builder role pills for `preinstall`, `postinstall`, and other files (helpers), showing each script's location, source mode, and stored path with an Absolute/Relative/Bundle picker and a confirmation dialog for bundling; helper files are chmod +x on their staged copies at build time
- SAVE / Save As for `.honeypkg` projects: dirty tracking with a disabled SAVE button and status bar, `File → Save` (⌘S) and `Save As…` (copies the project to a picked folder and retargets the window), and a Save-time reconcile that moves bundled copies to their schema destination and prunes copies no longer referenced
- Signing and notarization: `security find-identity -v -p codesigning` identity picker with secure-timestamp toggle, a notary profile field validated with `xcrun notarytool history --keychain-profile <name>` (the same profile-by-name model as `build_and_notarize.sh`, with an inline guide for creating a profile by Apple ID or API key), staple state, and a receipts refresh with DMG signing order
- A `hPkg` glyph for `.honeypkg` files in the recent items view
- Distribution XML generation from the schema: title, organization, host architectures, allowed OS versions, and a choice outline (root components as plain `pkg-ref`s, non-root components as numbered choices), so form edits regenerate the distribution instead of only writing raw XML; `productbuild` signs distributions directly instead of a separate `productsign` pass
- A component settings card in the General pane (install location, ownership, compression, minimum macOS version, large payload, component plist) — all fields the builder already consumed but no UI could edit
- Build options persisted in `schema.json` (signing identity, notary profile, notarize, secure timestamp, diskutil-image flag) so a reopened project restores the last picks instead of resetting them
- macOS 27 touches: DMG creation via `diskutil image create from` as an option alongside `hdiutil` (which Apple deprecated), an `spctl --purge` button in the Signing pane, and `BundlePreviousNames`/`BundleIsRelocatable` guidance on the component plist field

### Changed
- Script roles are modern-only: `prerepair`/`postrepair` became `preflight`/`postflight`, then both were dropped — modern pkgs have `preinstall` and `postinstall` only, plus other files
- The payload tree no longer shows SIZE, MODIFIED, Mode/Owner, or Source columns (those live in the file details card), giving the Destination Hierarchy column the space
- The top `Add Folder…` button is now `Stage Path Folder…`, since that is what it stages; the flat-package editor hides the Distribution & UI pane entirely (it only exists for distribution projects)
- The notary profile picker (backed by the defunct `list-keychain-profiles` subcommand) is a name field with Validate; `store-credentials` uses `--password`/`--team-id` for Xcode 27.3
- The Build and Bundle button reads "Build and Bundle .DMG" for the signed `.dmg` it produces
- The DMG chain signs the disk image with `codesign` (the DMG tool, instead of `productsign`) and notarizes/staples/verifies the DMG even when the pkg itself is unsigned
- Receipts are read through `pkgutil --pkg-info-plist` instead of scanning `/var/db/receipts` directly
- Share as .zip keeps helper file names for helpers (matching the stager) instead of collapsing every helper onto the shared `helper` role name
- Settings → Packages lists only installer identities (name contains "Installer") for the default-signing pick, matching the builder's signing pane, instead of every codesigning identity

### Fixed
- The `Stage Path Folder…` popup's name field was created with a zero frame and rendered as an invisible sliver; it now has a usable 420×24 field
- Permission checkboxes could only be toggled from the bottom-left pixel when off; squares now take taps anywhere
- Clicking Bundle on a relative file did nothing, and bundled copies left behind when a file was moved or removed: bundle copies now overwrite cleanly, moves keep the schema's bundled path in lockstep, and Save reconciles the bundle against the schema
- `Reveal in Finder` missed external (absolute/relative) files because the resolved `..` path was passed unstandardized
- `.honeypkg` projects reported "not supported" on double-click instead of opening the builder
- DMG signing order and a missing output placeholder in the build pipeline
- The signing picker offered every codesigning identity, but `productsign` rejected all of them (flat-style products need an installer identity); the picker now lists only installer identities and shows a hint when the keychain has none
- The payload drag indicator laid its diamond and line over folder names; folder and item rows now highlight while dragged over, with the diamond and line along the row's bottom edge
- Password prompts did not focus the entry: the extract dialog's password field and the quick-action password alert now take focus on open (the explorer's password alerts already did)
- The `Stage Path Folder…` alert did not focus its folder-name field on open, so typing went nowhere until the field was clicked

## [1.1.6-beta.01] - 2026-12-27

### Added
- "Keep as symlink" as a fourth symlink decision: the decision sheet, Quick Archive settings, and Quick Create keep the link exactly as it was (target string preserved verbatim) instead of removing it, retaining it as a placeholder, or pulling in its contents. `ArchiveFormat.supportsStoredSymlinks` gates the option to container formats — 7z, wim, zip, the tar family, cpio, aar, iso, and squashfs store links natively — while the six single-entry stream formats (`.gzip`, `.bzip2`, `.xz`, `.zstd`, `.lzma`, `.brotli`) hide it since their writers dereference

### Changed
- The "Retain as standard file" placeholder is now a text file recording where the link pointed ("This was a symbolic link to: <destination>") instead of an empty `<name>_symlink` file, so the destination survives as readable text

## [1.1.5] - 2026-12-27

### Added
- Quick Look preview inside the explore window: a Preview action bar button, a "Preview" context-menu item, and Finder-style Space-key preview for a single selected file. Preview stages just that entry into a fresh temp folder (the same extraction as a double-click open, with a password prompt and retry for encrypted archives) and shows it in `QLPreviewPanel` instead of launching an app; the staging folder is cleaned up when the panel closes. Folders and multi-selections have nothing to preview
- `ArchiveFormat.supportsSingleExport` — single-entry extraction support per format, empirically probed against 7zz (member extraction covers zip, 7z, iso, squashfs, cpio, the disk-image family, and the standalone streams; `.aar` has no 7zz handler and `.brotli` has none either). It gates both the new Extract Single action and the Preview actions, with help text explaining the formats that don't support single-file handling
- An Extract Single action bar button that extracts the selection through the flat single-entry path (parent folders dropped, `name 2.ext` on collisions), replacing the old trailing Export button; the first button is now "Extract All" with the `square.and.arrow.up.on.square` icon, so the action bar reads Extract All → Extract Single → Preview → New Folder → Add

### Changed
- All 16 bundled binary SHA-256 pins now hash the once-signed staged copies in `_NonRepoFiles/Binaries` (Developer ID, hardened runtime, secure timestamp); the build still only signs files that arrive unsigned so a re-sign can't break a pin
- `ToolRegistry.isExecutableFile` checks the `stat` mode bits instead of `access(X_OK)`, which under App Sandbox denies files outside the appex's own bundle path even when `stat` succeeds, so bundled tools in the host app's `Contents/Resources/Binaries` resolve again
- Missing-tool messages no longer assume Homebrew: "Install 7-Zip with: brew install sevenzip" became "Please reinstall honeyBundle from: https://github.com/k0nker/honeyBundle/releases" in `ArchiveListing`, `ArchiveWriter`, the Welcome banner, and the Create Archive empty-state (every tool is bundled now)
- Saving is native: the save prompt splits into a plain Save (writes back to the file that was opened — in place when the format allows it, atomically otherwise) and Save As… (the `NSSavePanel`, which shows its own Replace confirmation), matching what open/save/save-as mean everywhere else on macOS; `ArchiveFormat` now carries a `contentType` UTI per format and a `baseName(forFileName:)` that strips every trailing archive extension, and the Welcome create panels set `allowedContentTypes` before prefilling the name so the panel can't append an extension a second time
- Opening a large archive in the explore window is no longer dominated by the parse: `parseSevenZipDate` reads the fixed-width `Modified` timestamp by offset instead of constructing a `DateFormatter` per entry (~3.3 s → ~0.3 s across 19,637 entries), the listing folds the settings facts (Method, Block, Solid, Encrypted, Dictionary Size, Header Encryption) into that same pass instead of re-splitting the output, `ArchiveLister` skips the per-tool version probes (~1.1 s of subprocess spawns) since it only needs tool presence, and `buildNode` partitions entries by first segment once instead of rescanning the whole listing at every folder (~0.7 s → ~0.2 s)

### Fixed
- `EntryExporter.export` creates the destination directory before extracting: preview and open staging handed it a fresh temp folder that didn't exist yet, and bsdtar's `-C` failed with "could not chdir"
- Quick Actions now prompt for the password up front: "Extract Here" / "Extract per settings" and "Extract to…" arm the password retry, await the encryption scan, and show the password prompt before starting — instead of starting extraction with `autoStart` before the scan landed and only discovering encryption on a failed first run (the `.preparing` phase also broke the old synchronous `.running` guard, so the window never opened)
- The password prompt and the extraction window now stay on top of other windows (floating window level) instead of slipping behind the welcome or explorer window while waiting for input
- Extraction progress no longer starts with a bare spinner: the session lists each archive once into a shared cache (feeding the encryption scan, the disk check, and per-job progress totals instead of re-listing up to three times), shows a distinct "Preparing…" state before the first child starts and a "Moving into place…" state during the staged move, and the elapsed clock starts when the first child actually runs rather than during pre-flight
- Save As no longer doubles the extension: picking an existing `test.tar.bz2` and confirming Replace produced `test.tar.bz2.tar.bz2` because the prefill stripped only the last extension and the result was written through verbatim; the prefill now builds on `baseName(forFileName:)` and every Save As destination is normalized the same way before the writer sees it

### Changed
- The extraction window reports real counts everywhere: `ExtractProgress` now carries `filesTotal` and a phase, so tar, ISO, ditto, and SquashFS extractions show a determinate count-based bar ("N of M files · elapsed") instead of an indeterminate spinner, standalone streams show a `filesTotal: 1` progress, and directory lines from tar/cpio/aa listings are shown as the current item without inflating the done count; `ExtractReport` carries `bytesExtracted` so the result summary reads "Extracted N files (3.2 GB) to …" for streams
- The configuration summary now shows per-archive facts (file count and uncompressed size) once the pre-flight listing lands, instead of filenames alone
- Progress updates are coalesced (50 ms drain) instead of one main-actor hop per output line, and the progress window uses one height (230) for preparing/running/finished/failed with the resize centered on the window instead of sliding up

### Notes
- Preview only makes sense for formats with single-entry extraction — `.aar` and `.brotli` fall back to Extract All, and folders can't be previewed

## [1.1.4] - 2026-12-25

### Added
- Bundled binaries: the app now ships and SHA-256-validates its own toolchain inside `Contents/Resources/Binaries/` — 7-Zip (`7zz`/`7za`/`7zr`/`7z` 26.06), libarchive (`bsdtar`, `bsdcpio`, `bsdcat`, `bsdunzip` 3.8.12), `xz` 5.8.5, `pigz` 2.8, `pbzip2` 1.1.13, `zstd` 1.6.0, `brotli` 1.2.1, `xorriso` 1.5.8.pl02, and `mksquashfs`/`unsquashfs` 4.7.5. `build_and_notarize.sh` stages them before the build and restores `.txt` placeholders afterwards; only Apple-native tools (`ditto`, `ar`, `aa`, `pkgutil`, and `gzip`/`bzip2` fallbacks) remain system components
- `.deb` creation builds a valid three-member `ar` archive — `debian-binary` (`"2.0\n"`), `control.tar.*`, and `data.tar.*` in strict order — with both tar members built by bsdtar as ustar, `--no-mac-metadata`, root-owned (`--uid 0 --gid 0 --uname root --gname root`), `COPYFILE_DISABLE=1` so no AppleDouble files leak in, and assembled with `ar -rc` (no symbol table, which dpkg rejects)
- `.wim` creation through 7-Zip's `a -twim` (Copy/XPRESS/LZX/LZMS by compression level) and `7zz l -slt` inspection of WIM compression, image index, and cluster size
- `BUNDLED_LICENSING.md` at the workspace root records each bundled binary's version, license, obligations, and SHA-256; the About window's Credits list carries the same license info and home-page links
- A single-pass source walk (`SymlinkScanner.scanSingle`) that produces a folder's entries, symlinks, and file count in one `opendir`/`readdir` pass, replacing the separate preview walk and save-time scan; the explore preview and the save-time scan now read the same cached result, keyed on source path, target, and the source root's modification date
- A mutation-amplification cap in explore saves: more than 8 mutating entries (remove, rename, create folder) on an archive larger than 200 MB now switches from sequential 7-Zip edits to a single extract → stage → re-create pass instead of re-opening the archive per edit
- Batched 7-Zip mutation runs in explore saves: consecutive removes collapse into one `7z d` invocation, and add-only saves skip the pre-edit listing snapshot that existed only for rename verification
- `honeyBundle: Quick Create Archive` Finder quick action: compresses the selected items straight away using the defaults from a new Settings → Quick Archive pane (format, destination folder, every option for the chosen format, and an automatic symlink-policy choice that defaults to retain-as-standard-file)
- Symlink handling for archive creates: honeyBundle scans the staged sources before compressing and, for every live symlink found, presents a decision sheet — Remove, Retain as standard file (an empty `<name>_symlink` placeholder), or Pull in as real file or folder contents. Broken links are always skipped since their targets no longer exist
- An orange SYMLINKS DETECTED badge in the archive explore window's action bar whenever staged local items contain symlinks: clicking it lists every link (name, target, broken state) in a scrollable popover, and a Show All button jumps the file viewer to the archive root with each link's ancestor folders expanded; symlink rows read SYMLINK in orange in the Kind column
- A shared progress sheet for archive creates and explore saves: a progress bar with the current file name, done/total counter, elapsed time, and Cancel — with a centered spinner fallback for tools that report no per-file output. Explore's Save now reports progress instead of running silently, and a create or save that finishes with tool warnings says so afterwards

### Changed
- Renamed the app from zimZip to honeyBundle: the repository, bundle identifier (`com.k0nker.honeybundle`), App Group (`group.com.k0nker.honeybundle`, with a one-time migration of existing settings from the old group), UTIs, Quick Action, and Finder service names all follow; the package project extension is now `.honeypkg` and its UTI `com.k0nker.honeybundle.honeypkg`; the brand accent moved from purple to honey gold (`#F59E0B → #D97706`) with the new honeycomb `honey_4` logo as the app icon
- Every format now maps to exactly one bundled tool (`.zip` → ditto or 7zz by the macOS-metadata toggle, `.tar*` → bsdtar, `.gzip` → pigz, `.bzip2` → pbzip2, `.xz`/`.lzma` → xz, `.iso` → xorriso, `.squashfs` → mksquashfs/unsquashfs, `.cpio` → bsdcpio, the rest → 7zz), so the Tool pickers, per-format tool preferences, and all path searching are gone; the Tools settings pane now shows one row per bundled tool — Tool, detected Version, and SHA-256 Hash — dropping the macOS-native tools (`aa`, `ar`, `ditto`, `pkgutil`, `gzip`, `bzip2`) that ship with the system and are not hash-checked
- The Create Archive dialog asks for Format only (the earlier two-picker Format + Tool dialog was folded back into a single format pick), defaulting to Quick Archive's format; when the picked format matches Quick Archive, the explore window's Archive options prefill from Quick Archive's stored options restricted to what the format offers, and changing the pick in the explorer re-applies the same rule
- The create-time progress denominator now reflects what the archive will actually hold: pulled-in directory symlinks count their target's contents, removed and broken links drop out, and Quick Create seeds the progress bar after stamping policies (with a broken-only fast path that keeps the staging path instead of the plain fast path)
- The source-walk scanner descends symlinked directories without counting their files as raw hits (contents are counted by the policy-adjusted denominator) and keeps separate visited sets for link descents, real directories, and links discovered through multiple paths, so a link descent can no longer pre-empt the real walk of the same directory
- Archive Options now only offers values the binaries actually accept, verified against both the macOS-built and Homebrew-built toolchains: 7-Zip Update/Freshen/Synchronize use the `u` command instead of `a -u*` flags (which never refreshed members); the tar format menu uses `gnutar`; WIM algorithms are `none`/`xpress`/`lzx`/`lzms` only and its chunk-size menu stops at 2 MiB; SquashFS compressors are `gzip`/`lzo`/`lz4`/`xz`/`zstd`/`lzma`; cpio formats are `newc`/`odc`/`cpio` with `lzo` compression dropped (no `lzop` on the system); Brotli's window-size slider caps at 24 and `large_window` now emits `--large_window=<value>`; zstd ultra mode pairs with the selected level above 19; xorriso's zisofs emits `level=6` and boot-image `bin_path`/`emul_type` are sent as separate `-boot_image` calls; `ar` uses `-rcS` so non-Mach-O members survive; tar creates no longer emit the duplicate `-n` (beside `--numeric-owner`) or the extract-only `--safe-writes`/`-k`/`--keep-newer-files`
- "Retain macOS File Features" (the macMetadata Archive Option) is on by default for creation: `.zip` builds with ditto get `--rsrc` and bsdtar builds get `--mac-metadata`, and it can be turned off per build; extraction always preserves macOS metadata — `bsdtar` extracts with `--mac-metadata --xattrs` and `-p`, unencrypted `.zip` files extract with `ditto -x -k` (only when the file mode is `.overwrite`, so ask/skip/rename fall to 7zz), and encrypted `.zip` files extract with 7zz over stdin after a `7zz l -slt` `Encrypted = +` probe, since ditto cannot read a password without a tty
- Exporting a single file or folder from the explore window now drops the archive's parent folders: picking `folder1/folder2/file.jpg` and choosing a destination lands `file.jpg` directly in that folder, and exporting `folder1/folder2` lands `folder2` itself there. Names that would collide (multi-export or re-export) get a Finder-style `name 2.ext` suffix instead of overwriting
- The dropped-folder preview in the explore window walks the source off the main actor, so dropping a large folder no longer freezes the window; a placeholder stands in until the scan lands, and a stale cached scan is discarded when the source root's modification date changes
- The extraction precheck that estimates uncompressed size now skips the full listing for archives over 500 MB compressed and relies on the engine surfacing write failures as it runs
- The 7-Zip listing is parsed once per open: `ArchiveListing` carries the raw `7z l -slt` output through to the applied-facts refresh instead of listing a second time
- The "Disable fragment blocks" SquashFS toggle is labelled as what it does (it disables fragment block storage) rather than "Fragment blocks"
- Bundled binaries are validated before they are used: `ToolRegistry.locate` returns `nil` when a pinned binary's SHA-256 doesn't match the catalog, so a tampered or re-signed copy resolves as absent everywhere (`locateAll`, `installedToolIDs`, `hasSevenZip`) instead of being run; the pins hash to the signed staged copies in `_NonRepoFiles/Binaries`, and builds ship them byte-identical
- 7-Zip exit status 1 is now treated as a non-fatal warning instead of a failure — the archive is kept when it verifies, and the warning (e.g. `errno=2` on a symlink) is surfaced after the fact
- 7z creates pass `-xr!` exclusion patterns so macOS metadata (`.DS_Store`, `._*` AppleDouble sidecars, `__MACOSX`, `.Spotlight-V100`, `.Trashes`) never lands in the archive
- `honeyBundle: Create Archive`'s Explore route no longer copies anything up front: the chosen files are staged as pending additions inside the explore window (nothing touches disk until Save), and the file list is served from a cached scan so expanding large folders stays instant
- The README's Supported Formats section is now a table of every extension honeyBundle can extract and create, with the single tool behind each format

### Removed
- Dead Archive Options toggles that had no effect on any emitted flag: "Require strict ACLs" (WIM, superseded by the live `Preserve ACLs` → `--strict-acls`), "Detect sparse files" (SquashFS has no such flag), ditto's "Preserve macOS metadata" and "Preserve symbolic links" (ditto preserves both by design), `wimStrictACL`, and `squashfsSparse`
- `unar`/`lsar`, `wimlib`, and `cabextract` — 7zz 26.06 handles `.rar`, `.cab`, `.wim`, `.rpm`, and the rest of the long tail directly — and the `.sit`, `.sitx`, `.hqx`, and `.bin` formats that only unar read
- The Tool pickers from the Create Archive dialog, the explore Archive options pane, and Quick Archive settings, along with `preferredTools`, `ToolPathManager`, and `ToolSearchPath` (the whole search-path system); the Tools pane drops the search-path editor and reset-to-defaults rows
- The `-mem=` encryption-method flag in 7-Zip commands — 7zz 26.06 rejects it outright, and the method stays implicit in the format
- The `.focusable(false)` workarounds sprinkled across the welcome, settings, and symlink-popover UI — every window now clears the first responder when it comes to the foreground, so AppKit no longer ambushes the user with a focus ring on the first control (Tab still re-enables focus; live text editing stays whitelisted so the caret survives app switches)

### Fixed
- Symlink loops no longer walk forever: the preview scan, the create-time scan, and the staging copy now remember each resolved directory once per run instead of once per link, so a directory reached through several links is descended once and looped links terminate; explore saves stage through `StagingCopy` (honoring the user's symlink policies) for tar rebuilds and 7-Zip adds, not just for the extract path, and a scan with only broken links still stages (with empty policies) so broken links are skipped instead of hitting the archive
- Cancelling a save during the source scan now actually stops the scan; it previously ran to completion in the detached task with no cancellation check
- A pending rename no longer breaks the RAR export's produced-file check, which looked for the display name while extracting the on-disk name
- cpio creates now honor the block-size, `--numeric-owner`, and `-m` (preserve modification times) options they previously ignored
- 7-Zip creates gain the `deflate` method token, which previously fell back to `lzma2`
- The applied-facts refresh no longer re-lists an archive it already listed on open, and `tar` extraction in `ExtractEngine` uses the same `-p`-based arguments as the explore path
- xorriso boot images now build correctly: `-add` consumes the input paths first, followed by `--`, then one `-boot_image` call per `k=v` pair, then `-commit` last (previously the boot blocks were emitted before the inputs and the boot image was never added)
- The cpio format menu offers `cpio` instead of the `pwb`/`bin` dialects that bsdtar rejects (plain files only; symlinks fail), and stale stored `pwb`/`bin` options map to `cpio` on emission
- tar creates no longer emit `-m` (an extract-only flag) or the extract-only `--safe-writes`/`--keep-old-files`/`--keep-newer-files` toggles; brotli no longer emits the input-only `-K` on create; zstd ultra mode no longer emits a duplicate `-<level>` after `--ultra`
- Multi-entry `.zip` creation no longer fails with "Can't archive multiple sources": staged builds archive the staging directory itself (ditto stores a directory's contents at the archive's top level), and direct-input builds stage a parent of symlinks with real copies for directories, since a symlink to a directory would be stored as a symlink entry instead of recursed
- Single-entry `.gz`/`.bz2`/`.xz`/`.zst` creation now has a 7zz path (`a -t…` with `-mx`/`-mmt=` and a bare `-p`) alongside the streaming compressors, and `.lzma` stays on `xz` since `a -tlzma` is not implemented
- A bundled binary whose bytes don't match its catalog pin is no longer used for extraction or creation at all — previously the Tools pane reported "Mismatch" while the app still ran the binary (e.g. unzipping a `.7z`)
- Quick actions missing or stale in Finder after updates: the build script now always runs an unregister pass (`_Scripts/unregister_honeybundle_services.sh`) that clears Launch Services registrations for honeyBundle before the new build registers, so newly added or renamed services appear right away

### Notes
- The option menus were re-verified against a 168-check menu audit run against both the macOS-built and Homebrew-built binary sets (137/136 PASS, 20 FAIL, 16/17 INFO); the remaining failures are exactly the corrected menus above, and the two sets agree everywhere except xattr restoration on plain extraction
- The 90-gap matrix harness now verifies WIM and SquashFS extractions flat (as the tools produce them) and stages `plain` alongside `syms` for the libarchive sections; boot-image tests use native xorriso mode with the boot blocks after `-add`. The suite runs 38 PASS / 7 FAIL / 9 INFO, all remaining failures being genuine binary limits (WIM `--snapshot`, chunk sizes ≥ 4 MiB, hyphenated libarchive zip encryption tokens)
- All 218 tests in `honeyBundleKit` pass, and the app builds clean

## [1.1.4-beta.04] - 2026-12-25

### Changed
- The Tools settings pane no longer shows the resolved path for each tool — a bundled tool that resolves now shows "Installed" instead, and the hash column reports every pinned binary (not just located ones), so a mismatch stays visible as "Mismatch" even when the tool is gated out
- Bundled binaries are validated before they are used: `ToolRegistry.locate` returns `nil` when a pinned binary's SHA-256 doesn't match the catalog, so a tampered or re-signed copy resolves as absent everywhere (`locateAll`, `installedToolIDs`, `hasSevenZip`) instead of being run

### Fixed
- A bundled binary whose bytes don't match its catalog pin is no longer used for extraction or creation at all — previously the Tools pane reported "Mismatch" while the app still ran the binary (e.g. unzipping a `.7z`); the pins hash to the signed staged copies in `_NonRepoFiles/Binaries`, and builds ship them byte-identical

### Notes
- All 219 tests in `honeyBundleKit` pass, and the app builds clean

## [1.1.4-beta.03] - 2026-12-25

### Added
- Bundled binaries: the app now ships and SHA-256-validates its own toolchain inside `Contents/Resources/Binaries/` — 7-Zip (`7zz`/`7za`/`7zr`/`7z` 26.06), libarchive (`bsdtar`, `bsdcpio`, `bsdcat`, `bsdunzip` 3.8.12), `xz` 5.8.5, `pigz` 2.8, `pbzip2` 1.1.13, `zstd` 1.6.0, `brotli` 1.2.1, `xorriso` 1.5.8.pl02, and `mksquashfs`/`unsquashfs` 4.7.5. `build_and_notarize.sh` stages them before the build and restores `.txt` placeholders afterwards; only Apple-native tools (`ditto`, `ar`, `aa`, `pkgutil`, and `gzip`/`bzip2` fallbacks) remain system components
- `.deb` creation builds a valid three-member `ar` archive — `debian-binary` (`"2.0\n"`), `control.tar.*`, and `data.tar.*` in strict order — with both tar members built by bsdtar as ustar, `--no-mac-metadata`, root-owned (`--uid 0 --gid 0 --uname root --gname root`), `COPYFILE_DISABLE=1` so no AppleDouble files leak in, and assembled with `ar -rc` (no symbol table, which dpkg rejects)
- `.wim` creation through 7-Zip's `a -twim` (Copy/XPRESS/LZX/LZMS by compression level) and `7zz l -slt` inspection of WIM compression, image index, and cluster size
- `BUNDLED_LICENSING.md` at the workspace root records each bundled binary's version, license, obligations, and SHA-256; the About window's Credits list carries the same license info and home-page links
- `SymlinkScanner.scanSingleCounting` counts the walks of a single scan atomically, so the single-pass acceptance check is race-free under parallel test runs
- The Create Archive dialog now asks for Format and Tool as two separate pickers instead of a single dropdown: the Tool picker shows the resolved binary, its probed version, and its provenance (Homebrew, MacPorts, or Apple) with the full path, so the macOS-built and Homebrew-built `bsdtar`/`bsdcpio` are distinguishable at a glance
- `ToolProvenance` detection in the tool registry: `InstalledTool` exposes the resolved `binaryName`, a `provenance` classified from the install path (`/opt/homebrew` and `/usr/local` → Homebrew, `/opt/local` → MacPorts, `/usr/bin` etc. → Apple), and a parsed `shortVersion` from the `--version` probe
- `ExtractRequest` carries `keepOldFiles`, `keepNewerFiles`, and `safeWrites` through to the tar extraction arguments, emitting `--keep-old-files`, `--keep-newer-files`, and `--safe-writes` on extraction only
- "Retain macOS File Features" (the macMetadata Archive Option) is on by default for creation: `.zip` builds with ditto get `--rsrc` and bsdtar builds get `--mac-metadata`, and it can be turned off per build
- Extraction always preserves macOS metadata: `bsdtar` extracts with `--mac-metadata --xattrs`, unencrypted `.zip` files extract with `ditto -x -k` (and only when the file mode is `.overwrite`, so ask/skip/rename fall to 7zz), and encrypted `.zip` files extract with 7zz over stdin

### Changed
- The Create Archive dialog's format list now includes the tar variants — the gate checked for a tool id (`tar`) that no descriptor uses (`libarchive`), so `.tar`, `.tar.gz`, `.tar.bz2`, `.tar.xz`, and `.tar.zst` never appeared; the provider-component check maps `bsdtar`/`tar` to the `libarchive` descriptor
- Create Archive defaults to Quick Archive's format and tool, and when the picked format+tool pair matches Quick Archive exactly, the explore window's Archive options are prefilled from Quick Archive's stored options (restricted to what the pair offers) instead of tool defaults; changing either pick in the explorer re-applies the same rule
- The create-time progress denominator now reflects what the archive will actually hold: pulled-in directory symlinks count their target's contents, removed and broken links drop out, and Quick Create seeds the progress bar after stamping policies (with a broken-only fast path that keeps the staging path instead of the plain fast path)
- The source-walk scanner descends symlinked directories without counting their files as raw hits (contents are counted by the policy-adjusted denominator) and keeps separate visited sets for link descents, real directories, and links discovered through multiple paths, so a link descent can no longer pre-empt the real walk of the same directory
- Every format now maps to exactly one bundled tool (`.zip` → ditto or 7zz by the macMetadata toggle, `.tar*` → bsdtar, `.gzip` → pigz, `.bzip2` → pbzip2, `.xz`/`.lzma` → xz, `.iso` → xorriso, `.squashfs` → mksquashfs/unsquashfs, `.cpio` → bsdcpio, the rest → 7zz), so the Tool pickers, per-format tool preferences, and all path searching are gone; the Tools settings pane now shows only the expected version of each bundled binary
- `.zip` creation uses ditto when "Retain macOS File Features" is on (default), appending `--rsrc` so AppleDouble forks are synthesized, and 7zz otherwise; extraction probes with `7zz l -slt` for `Encrypted = +` and routes encrypted `.zip` files to 7zz (stdin password) instead of ditto, which cannot read a password without a tty
- Tar creation treats macMetadata as default-on with an explicit opt-out (`--mac-metadata` unless turned off) and tar extraction always passes `--mac-metadata --xattrs`; `.squashfs` extraction uses `unsquashfs -d` and `.cpio` extraction feeds the archive on stdin to `bsdcpio -i -d -v` with the destination as cwd
- Quick Archive prefill is format-only now: when the picked format matches Quick Archive's format, the explore window's Archive options prefill from Quick Archive's stored options

### Removed
- The remaining dead Archive Options toggles: `wimStrictACL` (WIM) and `squashfsSparse` (SquashFS), which had no effect on any emitted flag, along with their enum cases, model fields, and bindings
- `unar`/`lsar`, `wimlib`, and `cabextract` — 7zz 26.06 handles `.rar`, `.cab`, `.wim`, `.rpm`, and the rest of the long tail directly — and the `.sit`, `.sitx`, `.hqx`, and `.bin` formats that only unar read
- The Tool pickers from the Create Archive dialog, the explore Archive options pane, and Quick Archive settings, along with `preferredTools`, `ToolPathManager`, and `ToolSearchPath` (the whole search-path system); the Tools pane drops the search-path editor and reset-to-defaults rows

### Fixed
- Reopening a `.tar.bz2` (or `.tar.gz`, `.tar.xz`, `.tar.zst`) archive, adding files, and saving with "replace original" no longer produces an archive containing a nested `test.tar` blob alongside the new files: rebuilds now extract compressed tar variants with `bsdtar xf` instead of 7-Zip, which sees only the decompressed stream as a single blob, and a 7-Zip tool pick for a tar variant delegates creation to bsdtar so the rebuild still succeeds
- xorriso boot images now build correctly: `-add` consumes the input paths first, followed by `--`, then one `-boot_image` call per `k=v` pair, then `-commit` last (previously the boot blocks were emitted before the inputs and the boot image was never added)
- The cpio format menu offers `cpio` instead of the `pwb`/`bin` dialects that bsdtar rejects (plain files only; symlinks fail), and stale stored `pwb`/`bin` options map to `cpio` on emission
- tar creates no longer emit `-m` (an extract-only flag) or the extract-only `--safe-writes`/`--keep-old-files`/`--keep-newer-files` toggles; brotli no longer emits the input-only `-K` on create; zstd ultra mode no longer emits a duplicate `-<level>` after `--ultra`
- Multi-entry `.zip` creation no longer fails with "Can't archive multiple sources": staged builds archive the staging directory itself (ditto stores a directory's contents at the archive's top level), and direct-input builds stage a parent of symlinks with real copies for directories, since a symlink to a directory would be stored as a symlink entry instead of recursed
- Single-entry `.gz`/`.bz2`/`.xz`/`.zst` creation now has a 7zz path (`a -t…` with `-mx`/`-mmt=` and a bare `-p`) alongside the streaming compressors, and `.lzma` stays on `xz` since `a -tlzma` is not implemented

### Notes
- The 90-gap matrix harness now verifies WIM and SquashFS extractions flat (as the tools produce them) and stages `plain` alongside `syms` for the libarchive sections; boot-image tests use native xorriso mode with the boot blocks after `-add`. The suite runs 38 PASS / 7 FAIL / 9 INFO, all remaining failures being genuine binary limits (WIM `--snapshot`, chunk sizes ≥ 4 MiB, hyphenated libarchive zip encryption tokens)
- All 218 tests in `honeyBundleKit` pass, and the app builds clean

## [1.1.4-beta.02] - 2026-12-23

### Added
- A single-pass source walk (`SymlinkScanner.scanSingle`) that produces a folder's entries, symlinks, and file count in one `opendir`/`readdir` pass, replacing the separate preview walk and save-time scan; the explore preview and the save-time scan now read the same cached result, keyed on source path, target, and the source root's modification date
- A mutation-amplification cap in explore saves: more than 8 mutating entries (remove, rename, create folder) on an archive larger than 200 MB now switches from sequential 7-Zip edits to a single extract → stage → re-create pass instead of re-opening the archive per edit
- Batched 7-Zip mutation runs in explore saves: consecutive removes collapse into one `7z d` invocation, and add-only saves skip the pre-edit listing snapshot that existed only for rename verification

### Changed
- Renamed the app from zimZip to honeyBundle: the repository, bundle identifier (`com.k0nker.honeybundle`), App Group (`group.com.k0nker.honeybundle`, with a one-time migration of existing settings from the old group), UTIs, Quick Action, and Finder service names all follow; the package project extension is now `.honeypkg` and its UTI `com.k0nker.honeybundle.honeypkg`; the brand accent moved from purple to honey gold (`#F59E0B → #D97706`) with the new honeycomb `honey_4` logo as the app icon
- Exporting a single file or folder from the explore window now drops the archive's parent folders: picking `folder1/folder2/file.jpg` and choosing a destination lands `file.jpg` directly in that folder, and exporting `folder1/folder2` lands `folder2` itself there. Names that would collide (multi-export or re-export) get a Finder-style `name 2.ext` suffix instead of overwriting
- The dropped-folder preview in the explore window walks the source off the main actor, so dropping a large folder no longer freezes the window; a placeholder stands in until the scan lands, and a stale cached scan is discarded when the source root's modification date changes
- The extraction precheck that estimates uncompressed size now skips the full listing for archives over 500 MB compressed and relies on the engine surfacing write failures as it runs
- Archive Options now only offers values the binaries actually accept, verified against both the macOS-built and Homebrew-built toolchains: 7-Zip Update/Freshen/Synchronize use the `u` command instead of `a -u*` flags (which never refreshed members); the tar format menu uses `gnutar`; WIM algorithms are `none`/`xpress`/`lzx`/`lzms` only and its chunk-size menu stops at 2 MiB; SquashFS compressors are `gzip`/`lzo`/`lz4`/`xz`/`zstd`/`lzma`; cpio formats are `newc`/`odc`/`cpio` with `lzo` compression dropped (no `lzop` on the system); Brotli's window-size slider caps at 24 and `large_window` now emits `--large_window=<value>`; zstd ultra mode pairs with the selected level above 19; xorriso's zisofs emits `level=6` and boot-image `bin_path`/`emul_type` are sent as separate `-boot_image` calls; `ar` uses `-rcS` so non-Mach-O members survive; tar creates no longer emit the duplicate `-n` (beside `--numeric-owner`) or the extract-only `--safe-writes`/`-k`/`--keep-newer-files`
- Creating archives defaults `--xattrs` on, and tar extraction always passes `-p`, so permissions, ACLs, owner, file flags, and xattrs survive extraction with either the macOS or the Homebrew bsdtar build
- The 7-Zip listing is parsed once per open: `ArchiveListing` carries the raw `7z l -slt` output through to the applied-facts refresh instead of listing a second time
- The "Disable fragment blocks" SquashFS toggle is labelled as what it does (it disables fragment block storage) rather than "Fragment blocks"

### Removed
- Dead Archive Options toggles that had no effect on any emitted flag: "Require strict ACLs" (WIM, superseded by the live `Preserve ACLs` → `--strict-acls`), "Detect sparse files" (SquashFS has no such flag), and ditto's "Preserve macOS metadata" and "Preserve symbolic links" (ditto preserves both by design)
- The `-mem=` encryption-method flag in 7-Zip commands — 7zz 26.06 rejects it outright, and the method stays implicit in the format

### Fixed
- Symlink loops no longer walk forever: the preview scan, the create-time scan, and the staging copy now remember each resolved directory once per run instead of once per link, so a directory reached through several links is descended once and looped links terminate
- Explore saves stage through `StagingCopy` (honoring the user's symlink policies) for tar rebuilds and 7-Zip adds, not just for the extract path, and a scan with only broken links still stages (with empty policies) so broken links are skipped instead of hitting the archive
- Cancelling a save during the source scan now actually stops the scan; it previously ran to completion in the detached task with no cancellation check
- A pending rename no longer breaks the RAR export's produced-file check, which looked for the display name while extracting the on-disk name
- cpio creates now honor the block-size, `--numeric-owner`, and `-m` (preserve modification times) options they previously ignored
- 7-Zip creates gain the `deflate` method token, which previously fell back to `lzma2`
- The applied-facts refresh no longer re-lists an archive it already listed on open, and `tar` extraction in `ExtractEngine` uses the same `-p`-based arguments as the explore path

### Notes
- The option menus were re-verified against a 168-check menu audit run against both the macOS-built and Homebrew-built binary sets (137/136 PASS, 20 FAIL, 16/17 INFO); the remaining failures are exactly the corrected menus above, and the two sets agree everywhere except xattr restoration on plain extraction
- `swift test` passes all 203 tests, and the app builds clean

## [1.1.4-beta.01] - 2026-12-23

### Added
- `honeyBundle: Quick Create Archive` Finder quick action: compresses the selected items straight away using the defaults from a new Settings → Quick Archive pane (format, tool, destination folder, every option for the chosen format×tool pair, and an automatic symlink-policy choice that defaults to retain-as-standard-file)
- Symlink handling for archive creates: honeyBundle scans the staged sources before compressing and, for every live symlink found, presents a decision sheet — Remove, Retain as standard file (an empty `<name>_symlink` placeholder), or Pull in as real file or folder contents. Broken links are always skipped since their targets no longer exist
- An orange SYMLINKS DETECTED badge in the archive explore window's action bar whenever staged local items contain symlinks: clicking it lists every link (name, target, broken state) in a scrollable popover, and a Show All button jumps the file viewer to the archive root with each link's ancestor folders expanded; symlink rows read SYMLINK in orange in the Kind column
- A shared progress sheet for archive creates and explore saves: a progress bar with the current file name, done/total counter, elapsed time, and Cancel — with a centered spinner fallback for tools that report no per-file output. Explore's Save now reports progress instead of running silently, and a create or save that finishes with tool warnings says so afterwards

### Changed
- `honeyBundle: Create Archive`'s Explore route no longer copies anything up front: the chosen files are staged as pending additions inside the explore window (nothing touches disk until Save), and the file list is served from a cached scan so expanding large folders stays instant
- 7-Zip exit status 1 is now treated as a non-fatal warning instead of a failure — the archive is kept when it verifies, and the warning (e.g. `errno=2` on a symlink) is surfaced after the fact
- 7z creates pass `-xr!` exclusion patterns so macOS metadata (`.DS_Store`, `._*` AppleDouble sidecars, `__MACOSX`, `.Spotlight-V100`, `.Trashes`) never lands in the archive

### Fixed
- Windows no longer ambush the user with keyboard focus: AppKit auto-promoted the first focusable control the moment any window (or sheet or popover) became key, drawing the accent-colored focus ring with no user action. Every window now clears the first responder when it comes to the foreground — Tab still re-enables focus — while live text editing is whitelisted so the caret survives app switches. The `.focusable(false)` workarounds sprinkled across the welcome, settings, and symlink-popover UI are removed as a result
- Quick actions missing or stale in Finder after updates: the build script now always runs an unregister pass (`_Scripts/unregister_honeybundle_services.sh`) that clears Launch Services registrations for honeyBundle before the new build registers, so newly added or renamed services appear right away

## [1.1.3] - 2026-12-22

### Added
- Distribution packages get a product-level General & Metadata pane: an identity card (title, organization, format, minimum macOS, architectures, customization, authorization), a components breakdown listing each component's identifier, version, and authorization — with an orange HIDDEN badge on components the distribution hides from the customize panel — plus product-wide totals and per-component files/install-size/scripts stats
- Every pane in the package explorer gets a Status & Notices card: signature and notarization state (green when signed and stapled, orange when not), distribution-declared facts, hidden components, script and requirement notices — component-scoped panes show only their component's facts
- A Provenance & History card on General & Metadata: where the file came from and how it got there (downloaded-by and quarantine date), install receipts for the package's identifiers, creation and modification dates
- An Entitlements pane (sidebar row appears only when something in the package requests entitlements): distribution-level shows a per-component breakdown, component-level shows that component's own, and flat packages list every entitled executable with each requested entitlement key — read from each executable's code signature via codesign
- Executables that request entitlements are flagged with an orange key glyph in the Payload & BOM tree, with a native hover tooltip
- A Packages settings tab (after Archives) with the default package window size, a default signing certificate picker populated from the keychain, and a default identifier domain — build-time preferences for future package work
- Every settings pane gets a "Reset to Defaults" button pinned to the bottom-right corner that resets the options surfaced in that pane
- The Tools pane gains a Version column showing each chosen tool's version (the tool's full version line rides along in a hover tooltip), gathered fresh on every re-scan
- Version probes for The Unarchiver, CABextract, and Brotli, and the probe now scans probe output for the line that actually carries a version number — tools that print a copyright line before the version (Info-ZIP zip) resolve correctly, and usage text from tools without a version flag is never mistaken for one
- Hover tooltips carry the full text when the package explorer's identity-card name or a Tools-pane binary path is truncated
- The welcome window's recent-items filter gains a .pkg pill — the row reads All / Archive / honeyPkg / .pkg, so .pkg recents no longer hide under "All"
- The Payload inspector gains a Details section: Modified date, bundle version and build, the minimum macOS version the item or its enclosing bundle requires (from the bundle's plist, falling back to vtool for bare executables), and the entitlement keys the file requests — long values reveal their full text on hover
- Payload tree rows gain Kind, Size, and Date Modified columns beside Mode/Owner, and a Finder-style path bar at the bottom of the hierarchy card shows the current selection

### Changed
- Opening a distribution .pkg now lands on the product-level General & Metadata pane instead of Distribution & UI (reverses the 1.1.1 default — General & Metadata is now the first pane for both flat and distribution packages)
- Flat packages' General & Metadata gains the same Status & Notices and Provenance & History cards as distributions
- Builds now strip the x86_64 slices from Sparkle.framework's binaries (the app is Apple silicon-only), which silences macOS 28's "includes a component that will not open" notice about ending Rosetta support
- The Behavior settings tab is now Archives, and the archive window size setting moved from General into it
- The settings window is redone to match the app's unified design: titlebar-less left sidebar navigation with a brand card, frosted sidebar, and a per-pane header with a faint accent rule; ⌘, still opens it
- Explore and package windows both open at 1200×800 by default (adjustable in Settings); already-remembered window sizes still win until you reset them
- The package explorer's sidebar search field placeholder is a plain "Search…" — it used to name the pane you were on, which read as a restriction rather than a hint
- Light mode gets a faint purple gradient on the welcome window background, matching dark mode's tinted look
- Welcome, archive explore, and package explore windows now share one window backdrop — canvas gradient, light-mode purple wash, and the purple corner glow — so they read as one family
- Sidebars (welcome, archive explore, package explore) are frosted glass: the palette tint now sits over a translucent material, letting the window backdrop blur through
- The welcome window is wider: the extra room goes entirely to the recent-items column, giving the row of filter pills and the recents list more space
- The recent-items "Clear" button now asks for confirmation before clearing the recent items list; the files themselves are never touched
- Payload tree folders start collapsed — only the top-level `/` opens by default (filtered views still expand to show their matches)
- Read-only values in the Payload inspector render as plain grey fixed-width text with hover tooltips instead of field wells; wells stay reserved for editable fields when builder mode lands
- The app icon's cube neon strokes are thicker so the cube's vertices stay legible at small Dock sizes; the .honeypkg document icon and welcome logo regenerate from the same artwork

### Fixed
- The settings window no longer pops back up on relaunch when it was open at quit
- The Packages pane's signing-certificate picker no longer stretches past the settings window when a long certificate name is selected; the open menu still shows full names
- A component's General & Metadata pane no longer shows distribution-wide signing, notices, or receipt data — totals, notices, and receipts are scoped to the selected component
- Mach-O slice detection no longer confuses endianness: thin Apple Silicon binaries were misread as "Other" because the swapped-magic branches were reversed, so architecture lists (and anything keyed off them) resolve correctly again
- The Distribution & UI sidebar row no longer appears for flat packages, which have no distribution layer to describe; it remains available for `.honeypkg` projects

## [1.1.2] - 2026-12-22

### Added
- The package explorer's pane header now shows an eyebrow line with the package's file name above the pane title, styled to match the subtitle text

### Changed
- Window frame autosave is gone: explore and package windows no longer persist or restore their frames across launches (and windows are no longer state-restorable), which kept resurrecting frames collapsed mid-attach of the SwiftUI hosting controller
- The file-count badge in the package sidebar appears only once per component: distribution packages badge the component name in the group header (the duplicate badge on its payload row is removed), flat packages keep the badge on the Payload row

### Fixed
- Long signer names in the Signing pane's "Signed By" row no longer truncate — the label keeps its intrinsic width and the name fills the remaining space and wraps
- A fresh install's default tool search path is now the full built-in default list (Homebrew, MacPorts, and system locations) instead of only the directories where tools happened to be found at first launch — "Reset to defaults" and first-run defaults now match
- The "7z not found" banner on the Welcome window now clears on rescan when 7z is detected, instead of sticking from an earlier scan (Thanks Jonathan!)

## [1.1.1] - 2026-12-22

### Fixed
- The Live Installer simulation no longer blows up small background artwork: `tofit` now scales down only images larger than the window and `proportional` covers without ever enlarging — both anchor per `alignment`, matching Installer.app with corner-artwork backgrounds (e.g. BoxDrive, Microsoft Remote Help)
- Welcome, License, Read Me, and Acknowledgements pages that live exclusively inside localized `Resources/<locale>.lproj/` bundles are now resolved against the user's preferred languages (exact locale → base language → region variant → any), so Microsoft-style installers show their real pages in the simulation
- Exploring a .pkg now opens on the top pane of its sidebar: distribution (product) packages land on Distribution & UI, flat packages on General & Metadata; .honeypkg project editing still opens on General & Metadata
- The Welcome window stays open when opening other archives or packages if "Show welcome at startup" is enabled — the exception is a cold double-click that auto-extracts, where the extraction session takes over
- Extraction with "Create a folder named after the archive" no longer produces a folder ending in `.app`: the extension is trimmed from the folder name (`Foo.app.tar.bz2` → `Foo`) so the result doesn't masquerade as an app bundle
- Right-clicking a .pkg no longer offers the archive quick actions: the `public.archive`/`public.data` catch-alls were removed from the Extract and Explore service type lists (a .pkg conforms to both, which re-admitted it), and the Quick Action activation rule now excludes installer packages; only Create Archive, Explore Package, and Clone Package remain
- The "Inspect Package" service is renamed to "honeyBundle: Explore Package" to match the in-app wording

## [1.1.0] - 2026-12-22

### Added
- The archive explore window gets a full UI overhaul matching the package window design: a sidebar with a search pill, an archive identity card, and archive options embedded inline — no floating shelf, no pane switching
- Breadcrumb path bar under the action bar for drill-down navigation: archive name › folder › folder, with a live match count while searching
- Double-clicking a folder now navigates into it; the disclosure chevron still expands inline as before
- The package window gets a full UI overhaul with sidebar navigation across panes: General, Payload, Scripts, Requirements, Distribution, Signing, and Build
- The Welcome window gets a full redesign: squircle-logo hero with a version pill, ARCHIVES and PACKAGES action cards with tonal icon wells, and a footer launch checkbox
- Recent Items column on the Welcome window: filter chips (All / honeyPkg / Archives), persisted open history that reopens items in their kind's window, and a drop target for archives, .pkg files, and folders
- Dropping an archive or .pkg file onto the Welcome window now opens it directly
- Keyboard shortcuts for the main actions: ⌘1 Open Archive, ⌘2 New Archive, ⌘3 Open Package Project, ⌘4 New Package Project, ⌘5 Explore Package, ⌘6 Clone Package
- The Live Installer simulation now draws the Distribution's background image across the whole installer window — the way Installer.app does — honoring its `scaling` (`tofit`, `proportional`, or `none`) and `alignment` attributes, and using the `<background-darkAqua>` image in the dark preview

### Fixed
- Dropping a .pkg on the Welcome window now opens it in the package explorer only — it no longer also tries to open in the archive explorer

### Changed
- Explore actions (Extract, New Folder, Add, Export, Save, Reload) move from the titlebar toolbar to an action bar above the file list, styled as bubble button groups
- Sidebar search narrows the file pane to flat matches across the whole archive, replacing the folder listing
- Inline archive-option controls are right-aligned: labels flush-left, dropdowns, steppers, toggles, and text fields flush-right
- App Icons updated
- Welcome, explore, and package windows all float their traffic lights over a hidden titlebar; sidebars gained top clearance for the lights
- Explore and package window content runs to the true top edge: the sidebar and its divider reach the top of the window, and pane content shifts up into the taller drag region

### Removed
- The floating Archive Options shelf, the options-shelf toolbar button, the toggle-sidebar toolbar button, and the folder-tree sidebar in the explore window
- Settings → General "Show Archive Options" — archive options now always live in the explore sidebar
- Archive quick actions (Extract Here, Extract per Settings, Extract To, Explore Archive) no longer apply to .pkg, .honeypkg, and package-project files — Inspect Package and Clone Package remain for packages


## [1.1.0-beta.01] - 2026-12-22

### Added
- The package window gets a full UI overhaul with sidebar navigation across panes: General, Payload, Scripts, Requirements, Distribution, Signing, and Build
- Scripts pane: lifecycle tabs in canonical install order (preinstall before postinstall) plus an **Other Files** tab for anything else in Scripts/ — a file browser in Explore mode, and add/remove in edit mode
- Distribution pane: component choices with required/optional styling, drag-to-reorder install order (edit mode), and a raw XML disclosure
- **Live Installer.app simulation** now renders the package's real installer pages — background, Welcome, Read Me, License, and Acknowledgements — resolved from the product's Resources, with prev/next paging arrows and working Go Back/Continue buttons; packages without custom pages keep the built-in welcome appearance
- Signing pane shows certificate details for signed packages: signer name, team identifier, leaf expiry, and the issuing certificate chain
- The sidebar footer reports the compact signing type (e.g. "Developer ID") with the full pkgutil sentence available as a hover tooltip

### Changed
- PackageKit parses the `pkgutil --check-signature` certificate chain (signer, team id, expiry, authorities) and indexes the product's Resources so distribution-referenced pages can be resolved
- Package window colors and controls are tokenized for light and dark appearance: build banner, check/volume badges, filter pills, zebra striping, redesigned choice checkboxes, and a calmer payload stripe
- App Icons updated

### Removed
- Placeholder pane content in the package window; every destination now renders a real pane


## [1.0.0] - 2026-12-21

### Notes
- First release outside of beta. Main functions for archives/containers are built. PKG system not yet started.

## [0.1.0-beta.12] - 2026-12-21

### Fixed
- Version build number error.

## [0.1.0-beta.11] - 2026-12-21

### Added
- Settings → Tools now marks premier format choices with an asterisk and includes a Reset to defaults button that selects the first detected premier tool or the next available fallback
- libarchive 3.8.11 support is now a first-class alternative tool across archive tools and format options, including package-manager discovery for `bsdtar`, `bsdcpio`, and `bsdcat`
- Archive Options now read back settings where possible when an archive is opened, including 7z compression, dictionary and solid state, ISO volume and filesystem features, WIM compression, and SquashFS block/compression settings
- Settings → General now includes **Show Archive Options** (off by default); when enabled, Explore opens the Archive Options shelf automatically
- Double-clicking a file in the Explore list now extracts just that entry into a temporary folder and opens it with its default macOS app — including nested archives; double-clicking a folder expands it inline

### Changed
- **Modify Original** is shown when changes can be applied directly by the selected native tool. **Replace Original** is shown when rebuilding is required and honeyBundle will atomically replace the original. **Save As** remains available in both cases
- Archive Options opens as an external attached shelf to the right of the Explore window instead of covering the file list
- RPM handling now uses libarchive as the premier reader; `rpm2cpio` is no longer used
- libarchive writer and reader options now cover verified TAR, CPIO, ZIP, 7z, CPIO compression, ISO-safe boundaries, WIM, SquashFS, Apple Archive, and compression-stream controls
- The tool search path is now fully manageable from Settings → Tools → `Search paths…`: a single ordered list of directories that honeyBundle searches for tool binaries (first match wins) and hands to spawned archive tools as their `PATH`, so tools like Apple tar can find Homebrew's `zstd` no matter where it lives
- The new Search paths sheet presents the list in a native bordered table with a classic footer of flat + / − / ↑ / ↓ controls: **+** prompts for the new path in a dialog and adds it to the top of the list, **−** removes the selection, **↑/↓** reorder it, and **Reset to defaults** (top-right) re-derives the list from a fresh discovery scan; missing directories are flagged in place with a warning marker
- Previously added custom paths are migrated into the list automatically on first launch

### Fixed
- `.tzst, .tar.zst` archives are now correctly routing the compression portion to ZSTD or 7zz, whichever is selected.
- File icons were rendering at a reduced size.
- File names with dots before the archive extension (version numbers, dates, app bundles like `appName_macos-arm64.app.tar.bz2`) are now detected as compound tar variants instead of bare compression streams; previously they showed a single unexpanded `.tar` entry and extraction only stripped the outer compression layer

## [0.1.0-beta.10] - 2026-12-21

### Changed
- Quick launches (double-click extraction, "Extract Here" quick action) now decide whether to auto-quit when the job starts instead of when it finishes: a job that launched honeyBundle closes the app when done no matter how long a password prompt or extraction took, as long as no windows of the user's own are open (the welcome window and the job's own extraction window don't count)

### Fixed
- Double-clicking (or quick-action extracting) a password-protected archive now prompts for the password before extracting instead of silently opening the app; a wrong password prompts again instead of leaving honeyBundle sitting in the foreground. Also fixed a cold-launch race where honeyBundle quit a moment after opening — before the prompt or extraction could run — because the welcome window it just closed was its only window
- Saving changes to an encrypted 7z archive no longer fails with "Break signaled": the archive's password is now passed to 7-Zip when unpacking for a rebuild or editing in place, and a rebuilt archive encrypted with a new password is verified with that password
- Opening an archive whose file contents are encrypted (not just its headers) now asks for the password up front, so extraction and saving work on the first try instead of failing later with no password on file
- Saving over an encrypted archive after changing its password no longer fails on the next save with "Data Error in encrypted file. Wrong password?": the archive's remembered password is updated after a rebuild-save, and a save that fails on a wrong password now prompts to try another one instead of failing outright

## [0.1.0-beta.9] - 2026-12-21

### Changed
- Extraction is now staged: archives extract to a private temporary folder first and are moved into place only after a clean extraction, so cancelling (or a failed extraction) leaves the destination completely untouched. Overwrite/Skip/Rename/Ask choices are applied at the move step, and "Ask" now reliably presents Replace / Keep Existing / Cancel instead of failing silently
- Automatic update checks follow the standard daily schedule: honeyBundle checks on launch when more than 24 hours have passed since the last check (manual or automatic), and at most once per day while running
- Finder-initiated extractions (double-click, quick actions) no longer interrupt with a Replace/Keep-Both question when "create a folder named after the archive" collides with an existing folder — the new folder is numbered automatically (`name_2`, `name_3`, …) until the name is free
- After a successful extraction, Finder now reveals the new folder highlighted in its parent (the `open -R` behavior) instead of opening the folder itself

### Added
- Container formats join the unified Archive flow — ISO, Apple Archive (.aar), WIM, SquashFS, CPIO, and AR/deb archives can now be created from the welcome window and the "honeyBundle: Create Archive" quick action, listed, and explored like any other archive
  - ISO is xorriso's exclusive domain: creating, listing, extracting, and editing .iso archives all go through xorriso (volume ID and Joliet options in the options panel), with 7-Zip only as a fallback reader when xorriso is not installed; WIM is created with wimlib; SquashFS with mksquashfs (compression and block-size options); CPIO with bsdtar (header-format dialects); AR/deb members with `ar`; .aar with Apple's `aa` (algorithm and thread options)
  - .aar exploration and extraction use Apple's `aa` tool directly, since 7-Zip cannot read the format
- CAB containers remain read-only for now: the installed 7-Zip build cannot write CAB files
- Pre-flight disk-space check before extraction: honeyBundle estimates the uncompressed size per destination volume and warns (Cancel or Continue) when the extraction would leave less than 5 GB free, using the purgeable-aware capacity figure macOS uses

## [0.1.0-beta.8] - 2026-12-21

### Changes
- New Archive Builder view updated to ask for type of archive to created.
- Archives that support passwords are now checked to see if they are encrypted and require a password to explore/extract any files.
- "Add to Archive" Finder quick action renamed to "honeyBundle: Create Archive"; it now opens the same create-new-archive sheet as the welcome window (with the selected items listed and pre-staged) instead of a separate picker window

## [0.1.0-beta.7] - 2026-12-20

### Added
- New Archive builder flow: pick a format and tool, stage adds/removes/renames/folders, set options, then save to build the archive where you choose
- Settings → Behavior → "Strip macOS Specific Files" (default on): removes .DS_Store, AppleDouble ._* sidecars, __MACOSX, .Spotlight-V100, .Trashes and similar junk from archives honeyBundle builds or saves
- "honeyBundle: Create Archive" Finder quick action: pick an archive type, choose where to save, and the New Archive builder opens with the selected files pre-staged

### Fixed
- Extracting password-protected 7z archives: encrypted archives (including header-encrypted ones) now reliably show the password field, and a missing or wrong password returns to the form with a hint instead of failing outright

### Added
- Exporting entries from an encrypted archive prompts for the password (and remembers it for the session) instead of failing
- Opening an encrypted archive (e.g. header-encrypted 7z) in Explore prompts for the password up front; a wrong password asks again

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
- Create, edit, and inspect `.honeypkg` package projects, including cloning a package from an existing one
- Finder Quick Action services: Extract here, Extract to..., Explore archive (and Explore Package / Clone Package for packages)
- Welcome screen with separate Archive and Package sections for opening or creating projects
- Settings for double-click behavior (open in honeyBundle vs. extract) with a preferred extract location and folder-wrapping choice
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
