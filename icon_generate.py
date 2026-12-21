#!/usr/bin/env python3
"""Generate zimZip document-icon SVG templates (+ preview PNGs) for new extensions.

Usage:
    python3 icon_generate.py <ext> [<ext> ...] [--force]

Examples:
    python3 icon_generate.py wim esd swm
    python3 icon_generate.py tar.zst          # stem becomes tar_zst

For each extension this writes, next to the template in _Icons/:
    <stem>_left_extension.svg           the icon template (stem = ext with
                                        non-alphanumerics replaced by "_")
    <stem>_left_extension_preview.png   512x512 preview rendered via rsvg-convert

The template is _Icons/tar_zst_left_extension.svg: same purple page, left-edge
extension label, and rim styling as every other zimZip file icon. Labels longer
than 8 characters (including the leading dot) get textLength/lengthAdjust so
the glyphs compress to fit the page edge instead of overflowing.

Existing outputs are skipped unless --force is given.
Requires: rsvg-convert (brew install librsvg)
"""

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
ICONS_DIR = ROOT / "_Icons"
TEMPLATE = ICONS_DIR / "tar_zst_left_extension.svg"

# Template label placeholder (the tar_zst template's own label).
TEMPLATE_LABEL_RE = re.compile(r"(>[.][^<]*</text>)")
# Attribute appended to the <text> element for long labels.
FIT_ATTRS = ' textLength="740" lengthAdjust="spacingAndGlyphs"'
MAX_LABEL_LEN = 8  # labels longer than this (incl. leading dot) get FIT_ATTRS


def stem_for(ext: str) -> str:
    return re.sub(r"[^0-9A-Za-z]+", "_", ext)


def generate(ext: str, force: bool) -> list[Path]:
    src = TEMPLATE.read_text()
    label = f".{ext}"
    if len(label) > MAX_LABEL_LEN:
        # Compress glyphs to fit; insert attrs just before the fill attribute
        # on the same <text> element.
        src = src.replace(
            'letter-spacing="6"\n',
            f'letter-spacing="6"{FIT_ATTRS}\n',
            1,
        )
    src, n = TEMPLATE_LABEL_RE.subn(f">{label}</text>", src, count=1)
    if n != 1:
        sys.exit(f"error: could not find template label in {TEMPLATE}")

    stem = stem_for(ext)
    svg_path = ICONS_DIR / f"{stem}_left_extension.svg"
    png_path = ICONS_DIR / f"{stem}_left_extension_preview.png"
    if svg_path.exists() and not force:
        print(f"skip .{ext}: {svg_path.name} already exists (--force to overwrite)")
        return []

    svg_path.write_text(src)
    subprocess.run(
        ["rsvg-convert", "-w", "512", "-h", "512", str(svg_path), "-o", str(png_path)],
        check=True,
    )
    print(f".{ext} -> {svg_path.name} + {png_path.name}")
    return [svg_path, png_path]


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("extensions", nargs="+", metavar="EXT",
                    help="file extensions, e.g. wim esd tar.zst")
    ap.add_argument("--force", action="store_true",
                    help="overwrite existing SVG/preview files")
    args = ap.parse_args()

    if not TEMPLATE.exists():
        sys.exit(f"error: template not found: {TEMPLATE}")
    written: list[Path] = []
    for ext in args.extensions:
        written.extend(generate(ext.lstrip("."), args.force))
    if written:
        print("\nDone. Next: bash icon_render.sh  (renders PDFs into zimZipApp/Resources)")


if __name__ == "__main__":
    main()