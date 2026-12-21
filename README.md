# zimZip

A native macOS archive explorer and editor for 7-Zip archives, ZIP/TAR
containers, disk images, packages, and modern compression formats.

## Welcome

![zimZip welcome screen](docs/screenshots/welcome.png)

The welcome window is the starting point for opening or creating archives and
package projects. It supports:

- Opening an archive from the file picker or by dropping files onto the window
- Creating a new archive from an installed, supported writer
- Opening, creating, inspecting, and cloning `.zimpkg` package projects
- Recent Finder and macOS workflows through Finder services and Open With

## Archive Explorer

![zimZip archive explorer](docs/screenshots/explorer-test.png)

The archive explorer is a Finder-style window with a folder sidebar and a
detailed file table. It supports browsing, extracting, exporting, staged
edits, drag-and-drop additions, renames, moves, folder creation, and deletion
before saving the archive.

The main format and tool policy is:

- **Modern containers:** 7-Zip, ZIP, TAR and compressed TAR variants
- **Disk/container formats:** ISO, DMG, XAR, PKG, Apple Archive, WIM, SquashFS,
  CPIO, RPM, Unix AR/DEB
- **Legacy Mac/Windows read support:** RAR and StuffIt through The Unarchiver
- **Compression streams:** gzip, bzip2, xz/lzma, zstandard, and Brotli
- **Apple-first behavior:** macOS-native tools are used when they already
  provide the needed functionality
- **Read-only fallback:** proprietary or non-writable formats can still be
  listed and extracted where a supported binary provides that capability

Apple disk-image and installer formats remain openable in zimZip for
exploration, but zimZip does not claim them as its default Finder handler.

## Settings

The Settings window includes:

- **General:** appearance, default-handler controls, and explore-window size
- **Behavior:** welcome-window, extraction-details, and extraction preferences
- **Tools:** 12-format pages, tool selection, install status, and capability
- **Updates:** automatic checks and optional beta update channel

## Finder Services

zimZip adds native Finder services for:

- `Extract to…` — choose a destination folder one time
- `Extract per settings` — use the saved extraction location and layout
- `Extract Here` — use the settings-driven destination workflow
- `Explore Archive`
- Package-related exploration and cloning actions

## Credits

zimZip does not bundle the external command-line tools listed below. They are
detected on the user's system and invoked with the permissions and installation
method the user chose. We are grateful to their maintainers and contributors.

| Project | Source |
|---|---|
| 7-Zip | https://github.com/ip7z/7zip |
| The Unarchiver (`unar`/`lsar`) | https://github.com/MacPaw/unarchiver |
| libarchive / bsdtar | https://github.com/libarchive/libarchive |
| Info-ZIP | https://infozip.sourceforge.net/ |
| GNU tar | https://www.gnu.org/software/tar/ |
| GNU gzip | https://www.gnu.org/software/gzip/ |
| bzip2 | https://sourceware.org/bzip2/ |
| XZ Utils | https://github.com/tukaani-project/xz |
| Zstandard | https://github.com/facebook/zstd |
| Brotli | https://github.com/google/brotli |
| pigz | https://github.com/madler/pigz |
| pbzip2 | https://launchpad.net/pbzip2 |
| xorriso | https://www.gnu.org/software/xorriso/ |
| wimlib | https://github.com/ericap/wimlib |
| SquashFS | https://github.com/plougher/squashfs-tools |
| cabextract | https://www.cabextract.org.uk/ |
| rpm2cpio / RPM | https://github.com/rpm-software-management/rpm |
| CPIO | https://www.gnu.org/software/cpio/ |
| GNU AR | https://www.gnu.org/software/binutils/ |
| Sparkle | https://github.com/sparkle-project/Sparkle |

Apple-provided tools such as `diskutil`, `hdiutil`, `ditto`, `tar`, `cpio`,
`ar`, `xar`, `pkgutil`, and `aa` remain system components and are credited to
Apple:
https://developer.apple.com/
