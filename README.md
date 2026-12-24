<div align="center">

  <img src="docs/screenshots/welcome_composite_preview.png" alt="honeyBundle logo" width="160" />

  <h1>honeyBundle</h1>

  <p>
    <strong>A native macOS archive explorer and package inspector.</strong><br />
    Browse, extract, and create multi-format archives, and inspect macOS
    installer packages — all in one native SwiftUI workspace.
  </p>

  <p>
    <a href="#installation">
      <img src="https://img.shields.io/badge/macOS-26%2B-blue" alt="macOS 26.0+" />
    </a>
    <a href="https://github.com/k0nker/honeybundle/releases">
      <img src="https://img.shields.io/github/v/release/k0nker/honeybundle" alt="Latest release" />
    </a>
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/license-GPL--3.0-green" alt="License: GPL-3.0" />
    </a>
    <a href="#credits">
      <img src="https://img.shields.io/badge/made%20with-Swift-orange" alt="Made with Swift" />
    </a>
  </p>

  <p>
    <a href="#why-honeybundle">Features</a> •
    <a href="#interface-tour">Interface Tour</a> •
    <a href="#settings">Settings</a> •
    <a href="#package-explorer">Packages</a> •
    <a href="#finder-services">Finder Services</a> •
    <a href="#installation">Installation</a>
  </p>

  <br />

  <img src="docs/screenshots/welcome.png" alt="honeyBundle welcome window" width="840" />

</div>

---

> [!NOTE]
> **honeyBundle ships no archive or package binaries.** For reading archives,
> containers, and installer packages, honeyBundle leans on Apple's own system
> tooling (`pkgutil`, `xar`, `ditto`, …) first, and detects third-party tools
> (7-Zip, The Unarchiver, libarchive, …) that **you install independently** —
> nothing external is bundled. See the [Tools](#settings) settings pane to see
> what honeyBundle found on your system.

## Why honeyBundle?

macOS users and MacAdmins juggle a pile of separate tools — an archiver here,
a package inspector there, and a handful of Terminal commands for everything
else. **honeyBundle** brings the everyday archive and installer-package workflows
together in a native SwiftUI + AppKit app that leans on Apple's own toolchain
first.

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>Multi-Format Archive Support</h3>
      <p>Browse, extract, export, and create <code>.7z</code>, <code>.zip</code>, <code>.tar</code> and compressed variants, disk images, and more — with staged edits, drag-and-drop, renames, and deletions before saving.</p>
    </td>
    <td width="50%" valign="top">
      <h3>macOS Package Explorer</h3>
      <p>Open any flat or distribution <code>.pkg</code> read-only: audit the payload and BOM, inspect scripts, requirements, entitlements, signatures, and notarization state.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Apple-First Tooling</h3>
      <p>macOS-native binaries (<code>pkgutil</code>, <code>xar</code>, <code>ditto</code>, <code>codesign</code>, and more) are used whenever they already provide the capability; third-party tools are detected on your system, never bundled.</p>
    </td>
    <td width="50%" valign="top">
      <h3>Finder-Native Workflows</h3>
      <p>Services for extracting per settings, extracting to a chosen folder, creating archives from selected items, and exploring archives and packages right from the Finder context menu.</p>
    </td>
  </tr>
</table>

---

## Interface Tour

> **Designed for macOS:** a System Settings-inspired sidebar, tonal cards, and
> Finder-style file browsers throughout.

<table>
  <tr>
    <td width="50%" align="center" valign="top">
      <h3>Archive Explorer</h3>
      <img src="docs/screenshots/explorer.png" alt="Archive explorer" width="420" />
      <p>A Finder-style window with a folder sidebar and a detailed file table, ready for browsing, extracting, and staged edits.</p>
    </td>
    <td width="50%" align="center" valign="top">
      <h3>Package Explorer — Flat Package</h3>
      <img src="docs/screenshots/pkg-flat.png" alt="Flat package explorer" width="420" />
      <p>General &amp; Metadata for a flat package: identity, storage, and at-a-glance facts. The Distribution &amp; UI pane is hidden — flat packages have no distribution layer.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <h3>Payload &amp; BOM Inspector</h3>
      <img src="docs/screenshots/pkg-flat-payload.png" alt="Payload and BOM" width="420" />
      <p>Every installed file with Name, Kind, Size, Date Modified, and Mode / Owner — plus a details card showing Modified, Version, Requires, and Entitlements for the selection.</p>
    </td>
    <td width="50%" align="center" valign="top">
      <h3>Distribution Package — Product View</h3>
      <img src="docs/screenshots/pkg-dist-general.png" alt="Distribution product view" width="420" />
      <p>The product-level identity card for a distribution: title, organization, components breakdown, and totals.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <h3>Distribution &amp; UI</h3>
      <img src="docs/screenshots/pkg-dist-distribution.png" alt="Distribution and UI pane" width="420" />
      <p>The product's title, description, comments, and requirements summary — presented exactly as the installer would show them.</p>
    </td>
    <td width="50%" align="center" valign="top">
      <h3>Component-Level Inspection</h3>
      <img src="docs/screenshots/pkg-dist-component.png" alt="Component payload view" width="420" />
      <p>Selecting a component switches the window to that component's own document, with an amber badge making the selection explicit.</p>
    </td>
  </tr>
</table>

---

## Settings

| | |
| :--- | :--- |
| <img src="docs/screenshots/settings.png" alt="Archives settings pane" width="420" /> | The Settings window has five panes: **General** (appearance and default-handler controls), **Archives** (double-click, extraction, and window size), **Packages** (signing identity and build defaults), **Tools** (per-format tool selection, install status, and capabilities), and **Updates** (automatic checks and the optional beta channel). |

### Archives pane

The Archives pane controls everything about how honeyBundle handles extraction:

- **Hide Welcome** — skip the welcome window on launch when honeyBundle is the
  default handler for the formats it owns
- **Extraction details** — show the extraction progress sheet with per-file
  details during extraction
- **Double-click** — what happens when you double-click an archive: open it in
  the honeyBundle explorer (default), or extract it straight to the preferred
  location
- **Extract to** — where extractions land: next to the archive itself
  (default), or a specific folder of your choosing, stored as a
  security-scoped bookmark so honeyBundle can always reach it
- **Extract folder** — how contents are laid out inside the destination:
  create a folder named after the archive (default, which prevents file soup),
  or extract as-is directly into the destination
- **Strip macOS Files** — remove `__MACOSX`, `._*` AppleDouble, and `.DS_Store`
  entries when extracting archives created on or for other platforms
- **Window size** — the default size of new archive explorer windows

---

## Package Explorer

honeyBundle opens `.pkg` installers — both flat packages and distribution
packages — in a dedicated Package Explorer window with a sidebar that adapts
to what the package actually contains.

| Category | What honeyBundle reads |
| :--- | :--- |
| **Flat packages** | Payload & BOM, scripts, requirements, entitlements (read from each executable's code signature via `codesign`), signature state, and install receipts |
| **Distribution packages** | Everything above per component, plus the product layer: title, imagery, license, choices, hidden components, and product-wide requirements |
| **`.honeypkg` projects** | Opened in the same window as editable projects; the `Clone Package` Finder service turns any inspected `.pkg` into a new project |

Opened `.pkg` files are always read-only — exploration first, editing comes
through `.honeypkg` projects.

---

## Supported Formats

| Category | Formats & Standards |
| :--- | :--- |
| **Modern containers** | 7-Zip, ZIP, TAR and compressed TAR variants (`.tar.gz`, `.tar.zst`, `.tar.xz`, `.tar.bz2`) |
| **Disk/container formats** | ISO, DMG, XAR, PKG, Apple Archive, WIM, SquashFS, CPIO, RPM, Unix AR/DEB |
| **Legacy read support** | RAR and StuffIt through The Unarchiver |
| **Compression streams** | gzip, bzip2, xz/lzma, zstandard, and Brotli |
| **Read-only fallback** | Proprietary or non-writable formats can still be listed and extracted where a supported binary provides that capability |

Apple disk-image and installer formats remain openable in honeyBundle for
exploration, but honeyBundle does not claim them as its default Finder handler.

---

## Finder Services

honeyBundle adds native Finder services for:

- `Extract Here` — extract into the folder containing the archive
- `Extract per settings` — extract using the saved location and layout
- `Extract to…` — choose a destination folder one time
- `Create Archive` — create a new archive containing the selected items
- `Explore Archive` — open the selected archive in the honeyBundle explorer
- `Explore Package` — inspect a macOS installer package read-only
- `Clone Package` — clone a macOS installer package into a new `.honeypkg` project

---

## Installation

1. Download the latest notarized release from the
   [**Releases page**](https://github.com/k0nker/honeybundle/releases/latest).
2. Drag **honeyBundle.app** into your `/Applications` folder.

### Optional: external tools

honeyBundle works out of the box with the Apple-provided binaries already on your
Mac. For formats that need them (7-Zip, The Unarchiver, libarchive, and
friends), honeyBundle detects tools installed on your system and shows each
format's tool, version, and capability in the **Tools** settings pane. Nothing
external is bundled.

---

## Building from Source

```bash
git clone https://github.com/k0nker/honeybundle.git
cd honeybundle
open honeyBundle.xcodeproj
```

1. Select the **honeyBundle** scheme in Xcode.
2. Update the **Development Team** under *Signing & Capabilities* to your own
   Apple Developer team.
3. Press **⌘R** to build and run.

---

> [!NOTE]
> **Disclaimer.** The creation of honeyBundle was assisted by Qwen4.

## Credits

honeyBundle does not bundle the external command-line tools listed below. They are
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

---

<div align="center">
  <sub>Built with SwiftUI and AppKit for macOS.</sub>
</div>
