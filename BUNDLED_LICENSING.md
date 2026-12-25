# Bundled Binaries Licensing

honeyBundle ships the command-line tools below inside its app bundle
(`Contents/Resources/Binaries/`). Each binary is pinned by version and
SHA-256 in `honeyBundleKit/Sources/ToolRegistry/ToolRegistry.swift` and
validated by `ToolRegistry.sha256Matches(_:)` before use. The full license
text for each binary is bundled in `Contents/Resources/Binaries/licenses/`
in the shipped app.

The license obligations below are satisfied by:

1. This document (workspace root).
2. The About window's Credits section, which links each project's license
   text and home page.
3. The bundled `licenses/` directory inside the app bundle.

## 7-Zip (`7zz`, `7za`, `7zr`, `7z`) — 26.06

- **License:** LGPL-2.0 (with linker exception). The 7-Zip console
  binaries are statically linked against 7-Zip's own modules (LZMA,
  AES, CRC), and the libraries are Free Software under the GNU LGPL.
- **Obligations:** Free redistribution; modified versions must be made
  available with source changes under LGPL terms. The library code is
  available at https://github.com/ip7z/7zip.
- **SHA-256:** `7zz` `f45be05e8a8dbc25643865d183443a587a49e8b95e3bb796252141c5bb9ace7c`; `7za` `618012a7a852debdffcbbdf40590d368715d4ad4931c3c5ad763086e13fc360f`; `7zr` `60d6f1e893fefb15d7b3448a42faef93ccbd299da800320c1e113aa3a3c6f06e`; `7z` `a8c4e764eb4dda647913901566853af48ee07fd0f2c548040312260e5cf06a06`.

## libarchive (`bsdtar`, `bsdcpio`, `bsdcat`, `bsdunzip`) — 3.8.12

- **License:** BSD-2-Clause (with some files under BSD-3-Clause). The
  bundled `bsdcat`/`bsdunzip` also carry the zlib License for their
  bundled zlib portions.
- **Obligations:** Retain the copyright and permission notice in
  redistributions; no warranty. Source at
  https://github.com/libarchive/libarchive.
- **SHA-256:** `bsdtar` `16093882d9fb2a108b4c3cd073554efcaec066d45b5224019ad105dcb3465986`; `bsdcpio` `fc54f0e3349db0a6a99fae3af8d4e199a3dda12499228dc313d7402900f05c02`; `bsdcat` `443f2f3b708cd07b17a51a85ab57cf5acc9fd51985bd00df90869a2c37fdd030`; `bsdunzip` `820be8a5bb0ea88288e0f64380d1175393d87463253b576bc7d2cf5981f3e64d`.

## XZ Utils (`xz`) — 5.8.5

- **License:** Public domain (the `xz` tool itself); the bundled
  `liblzma` is LGPL-2.1-or-later. The `xz` binary bundles `liblzma` so
  the LGPL-2.1-or-later terms apply to the binary.
- **Obligations:** The public-domain tool may be used freely; modified
  versions of the bundled `liblzma` must be made available with source
  changes under LGPL-2.1-or-later terms. Source at
  https://github.com/tukaani-project/xz.
- **SHA-256:** `1e3a7600b098a0d28c9da91d1cba8e4da88e2ad0df5e7eb8910d30b06503f3be`.

## pigz (`pigz`) — 2.8

- **License:** GPL-2.0-or-later.
- **Obligations:** Source available at
  https://github.com/madler/pigz.
- **SHA-256:** `67fac8b93c9ac92aa6fbe6c2ca9a267ca6216b3054f60acf4621145ff0d0c114`.

## pbzip2 (`pbzip2`) — 1.1.13

- **License:** GPL-2.0-or-later.
- **Obligations:** Source available at https://launchpad.net/pbzip2.
- **SHA-256:** `e173ee443b13c000ffc6aa0970c9ddb325fa920645b5afd1a81c423397df0975`.

## Zstandard (`zstd`) — 1.6.0

- **License:** Zlib License (contributions by Meta Platforms Inc.).
- **Obligations:** Retain the copyright and permission notice in
  redistributions. Source at https://github.com/facebook/zstd.
- **SHA-256:** `2b16ee15cf76fb88265ae526dcdc7bd82b5fd42bb7d2cbad487df45249490f33`.

## Brotli (`brotli`) — 1.2.1

- **License:** MIT License.
- **Obligations:** Retain the copyright and permission notice in
  redistributions. Source at https://github.com/google/brotli.
- **SHA-256:** `e5afce31901281177965bfae7a0c14fb97c3448fe4db75ae646c7a4d98a88032`.

## xorriso (`xorriso`) — 1.5.8.pl02

- **License:** GPL-2.0-or-later.
- **Obligations:** Source available at
  https://www.gnu.org/software/xorriso/.
- **SHA-256:** `329c1bcdfa88d7933fe49b71d476419ded0424155aeb507b6fa328959e458fbd`.

## SquashFS Tools (`mksquashfs`, `unsquashfs`) — 4.7.5

- **License:** GPL-2.0-or-later.
- **Obligations:** Source available at
  https://github.com/plougher/squashfs-tools.
- **SHA-256:** `mksquashfs` `536fd769ccd2db1f7a83d80b165f290ededbd55f5f1bb7010abfaa6c00c3e24d`; `unsquashfs` `c08418f073892b1d6873d263588fd55ce12ebfc84993c573aeb538c6985c3ba3`.

## Apple-provided (not bundled)

The following are macOS system components, credited to Apple
(https://developer.apple.com/): `ditto`, `ar`, `aa`, `pkgutil`, `xar`,
`codesign`, `gzip` (fallback for `pigz`), and `bzip2` (fallback for
`pbzip2`). Apple's licensing terms apply to their use.
