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
> **honeyBundle bundles its archive and package binaries.** Third-party tools
> (7-Zip, libarchive, xorriso, squashfs-tools, pigz, pbzip2, xz, zstd,
> brotli) ship inside the app and are SHA-256 validated against pinned
> expected versions; Apple-provided tools (`ditto`, `pkgutil`, `ar`, `aa`,
> plus `gzip`/`bzip2` fallbacks) fill the remaining roles. The [Tools](#settings)
> settings pane shows each format's single tool, expected version, and hash
> validation.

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
      <p>macOS-native binaries (<code>pkgutil</code>, <code>xar</code>, <code>ditto</code>, <code>codesign</code>, and more) are used whenever they already provide the capability; third-party tools are bundled inside the app and validated by SHA-256.</p>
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

Every format maps to exactly one bundled tool (with macOS-native
`aa`, `ar`, `ditto`, `pkgutil`, `gzip`, and `bzip2` as the system
components). The table below lists every extension honeyBundle can
extract and create.

| Extension(s) | Format | Extract | Create | Tool |
| :--- | :--- | :---: | :---: | :--- |
| `.7z` | 7-Zip | ✅ | ✅ | `7zz` |
| `.cb7`, `.cbt`, `.cbz`, `.smzip`, `.ppmd`, `.imf`, `.chm`, `.chi`, `.chq`, `.chw`, `.hxs`, `.hxi`, `.hxr`, `.hxq`, `.hxw`, `.lit`, `.swf`, `.fla`, `.air`, `.xpi`, `.maff`, `.pcv`, `.crx`, `.pak`, `.pk3`, `.pk4`, `.iwd`, `.u3p`, `.xar`, `.kmz`, `.mslz`, `.bsz`, `.rmskin`, `.wal`, `.wsz`, `.wmz`, `.xip`, `.mub`, `.dmg`, `.pet`, `.pup`, `.slp`, `.ipa`, `.ipsw`, `.jar`, `.ear`, `.sar`, `.war`, `.xzm`, `.mlc`, `.mui`, `.appx`, `.appxbundle`, `.appv`, `.smpk`, `.nupkg`, `.dwfx`, `.familyx`, `.fdix`, `.semblio`, `.vsix`, `.cspkg`, `.scdoc`, `.xps`, `.oxps`, `.jtx`, `.cddx`, `.3mf`, `.vsdx`, `.mmzx`, `.aasx`, `.slx`, `.msix`, `.ipk`, `.whl`, `.gem`, `.apk`, `.xapk`, `.apkm`, `.apks`, `.aab`, `.mcaddon`, `.mcmeta`, `.mcpack`, `.mcproject`, `.mcstructure`, `.mctemplate`, `.mcworld`, `.zim`, `.udf`, `.hfs`, `.hfsx`, `.apm`, `.ima`, `.imz`, `.mdf`, `.gpt`, `.qcow2c`, `.ova`, `.mbr`, `.fat`, `.ntfs`, `.sfs`, `.image`, `.cramfs`, `.ext`, `.ext2`, `.ext3`, `.ext4`, `.scap`, `.uefif`, `.dll`, `.sys`, `.sxc`, `.sxd`, `.sxi`, `.sxw`, `.stc`, `.std`, `.sti`, `.stw`, `.sxg`, `.sxm`, `.ods`, `.ots`, `.odm`, `.oth`, `.oxt`, `.odb`, `.odf`, `.odg`, `.otg`, `.odp`, `.otp`, `.odt`, `.ott`, `.gnm`, `.pmdx`, `.pmvx`, `.tmdx`, `.prdx`, `.doc`, `.dot`, `.xls`, `.xlt`, `.ppt`, `.pps`, `.pot`, `.docx`, `.dotx`, `.xlsx`, `.xltx`, `.pptx`, `.mpp`, `.iwa`, `.numbers`, `.pages`, `.key`, `.flv`, `.epub`, `.man` | 7-Zip container aliases | ✅ | ❌ | `7zz` |
| `.zip` | ZIP | ✅ | ✅ | `7zz` (`ditto` preserves macOS metadata) |
| `.tar` | tar | ✅ | ✅ | `bsdtar` |
| `.tar.gz`, `.tgz` | tar + gzip | ✅ | ✅ | `bsdtar` |
| `.tar.bz2`, `.tbz`, `.tbz2` | tar + bzip2 | ✅ | ✅ | `bsdtar` |
| `.tar.xz`, `.txz` | tar + xz | ✅ | ✅ | `bsdtar` |
| `.tar.zst`, `.tzst` | tar + zstd | ✅ | ✅ | `bsdtar` |
| `.cab` | CAB | ✅ | ❌ | `7zz` |
| `.iso` | ISO | ✅ | ✅ | `xorriso` |
| `.img`, `.raw` | disk image | ✅ | ❌ | `7zz` |
| `.rar` | RAR | ✅ | ❌ | `7zz` |
| `.gz` | gzip stream | ✅ | ✅ | `pigz` (Apple `gzip` fallback) |
| `.bz2` | bzip2 stream | ✅ | ✅ | `pbzip2` (Apple `bzip2` fallback) |
| `.xz` | xz stream | ✅ | ✅ | `xz` |
| `.zst` | zstandard stream | ✅ | ✅ | `zstd` |
| `.lzma` | LZMA stream | ✅ | ✅ | `xz` |
| `.br` | Brotli stream | ✅ | ✅ | `brotli` |
| `.pkg` | macOS installer package | ✅ | ❌ | `7zz` (`pkgutil` for expand/flatten) |
| `.aar` | Apple Archive | ✅ | ✅ | `aa` |
| `.wim`, `.swm`, `.esd` | WIM | ✅ | ✅ | `7zz` |
| `.squashfs`, `.sqfs`, `.snap`, `.appimage` | SquashFS | ✅ | ✅ | `unsquashfs` / `mksquashfs` |
| `.cpio` | CPIO | ✅ | ✅ | `bsdcpio` |
| `.rpm` | RPM | ✅ | ❌ | `7zz` |
| `.ar`, `.a`, `.deb`, `.lib` | Unix ar / DEB | ✅ | ✅ | `ar` (`7zz` for extraction) |
| `.vhd`, `.vhdx`, `.qcow`, `.qcow2`, `.vmdk`, `.vdi` | virtual disks | ✅ | ❌ | `7zz` |
| `.msi`, `.msp`, `.nsis`, `.exe` | installers | ✅ | ❌ | `7zz` |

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

honeyBundle bundles the binaries it needs (7-Zip, libarchive, xorriso,
squashfs tools, pigz, pbzip2, xz, zstd, brotli) inside the app and validates
each against a pinned SHA-256. Apple-provided `ditto`, `pkgutil`, `gzip`,
and `bzip2` fill the rest. The **Tools** settings pane shows one row per
bundled tool with its detected version and hash validation.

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

honeyBundle bundles the command-line tools below inside the app and validates
each against a pinned SHA-256. We are grateful to their maintainers and
contributors. See [BUNDLED_LICENSING.md](BUNDLED_LICENSING.md) for each
binary's license text and obligations.

| Project | Binaries | License | Source |
|---|---|---|---|
| 7-Zip | `7zz` | LGPL-2.0 | https://github.com/ip7z/7zip |
| libarchive | `bsdtar`, `bsdcpio`, `bsdcat`, `bsdunzip` | BSD-2-Clause | https://github.com/libarchive/libarchive |
| XZ Utils | `xz` | Public domain | https://github.com/tukaani-project/xz |
| pigz | `pigz` | GPL-2.0-or-later | https://github.com/madler/pigz |
| pbzip2 | `pbzip2` | GPL-2.0-or-later | https://launchpad.net/pbzip2 |
| Zstandard | `zstd` | Zlib | https://github.com/facebook/zstd |
| Brotli | `brotli` | MIT | https://github.com/google/brotli |
| xorriso | `xorriso` | GPL-2.0-or-later | https://www.gnu.org/software/xorriso/ |
| SquashFS Tools | `mksquashfs`, `unsquashfs` | GPL-2.0-or-later | https://github.com/plougher/squashfs-tools |

Apple-provided tools such as `ditto`, `ar`, `aa`, `pkgutil`, `xar`, and the
`gzip`/`bzip2` fallbacks remain system components and are credited to
Apple:
https://developer.apple.com/

---

<div align="center">
  <sub>Built with SwiftUI and AppKit for macOS.</sub>
</div>
