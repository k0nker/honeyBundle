#!/usr/bin/env python3
"""honeyBundle icon pipeline: renders app assets from the base SVGs in _Icons/.

Usage:
    python3 _Icons/generate_icons.py [flags]

Flags:
    --app-icon      Copy icon_app.svg into honeyBundleApp/AppIcon.icon/Assets/
                    (the Icon Composer bundle consumes the SVG directly).
    --honeypkg        Composite icon_honeypkg_base.svg + icon_app.svg and render
                    honeyBundleApp/Resources/HoneyBundlePkg.pdf.
    --welcome       Composite icon_welcome_base.svg + icon_app.svg and render
                    honeyBundleApp/Resources/HoneyBundleWelcomeLogo.pdf.
    --docs          Render every document-icon PDF into honeyBundleApp/Resources/
                    (archive base + one per _Icons/Images template).
    --generate EXT [EXT ...]
                    Author new document-icon templates (+ preview PNGs) in
                    _Icons/Images/ from the tar_zst template. Use with --force
                    to overwrite existing templates.
    --all           Everything above except --generate (default when no
                    flags are given).
    --test          Dry run: do all icon + preview generation but land the
                    SVGs and PNGs in _Icons/Images/Test/ (wiped fresh each
                    run). Nothing is pushed to the app. Preview each icon
                    before deploying.

Composites and previews are written to _Icons/Images/ first so they can be
inspected, then the finals are pushed into the app's assets.

Requires: rsvg-convert (brew install librsvg), magick (brew install
imagemagick).
"""

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ICONS_DIR = Path(__file__).resolve().parent          # _Icons/
IMAGES_DIR = ICONS_DIR / "Images"
ROOT = ICONS_DIR.parent                              # repo root
RES = ROOT / "honeyBundleApp" / "Resources"
APP_ICON_BUNDLE_ASSETS = ROOT / "honeyBundleApp" / "AppIcon.icon" / "Assets"

APP_ICON_SVG = ICONS_DIR / "icon_app.svg"
ARCHIVE_BASE_SVG = ICONS_DIR / "icon_archive_base.svg"
HONEYPKG_BASE_SVG = ICONS_DIR / "icon_honeypkg_base.svg"
WELCOME_BASE_SVG = ICONS_DIR / "icon_welcome_base.svg"
TEMPLATE = IMAGES_DIR / "tar_zst_left_extension.svg"

# --- Nesting geometry for the app icon ------------------------------------
# The app icon is nested into a base as an inner <svg> viewport, which scales
# it natively (fully vector). All base files carry unique id prefixes (app-,
# hpkg-, welc-, arch-) so nesting never collides.

# .honeypkg: cube centered at (498, 540) in the base's user space, scaled so
# its 512-unit canvas becomes 675.84 units (matches the historic composite).
HONEYPKG_CUBE_CENTER = (498.0, 585.0)
HONEYPKG_CUBE_SCALE = 1.10

# Welcome window: the squircle spans 28..484 of the 512 canvas; scale the app
# icon to ~70% so the cube sits comfortably inside the border.
WELCOME_APP_SCALE = 0.70


def run(cmd: list[str]) -> str:
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        sys.exit(f"error: {' '.join(cmd)}\n{proc.stderr.strip()}")
    return proc.stdout


# --- Compositing -----------------------------------------------------------

def app_icon_inner_svg() -> str:
    """Return icon_app.svg's contents as a nested <svg> body fragment."""
    src = APP_ICON_SVG.read_text()
    root = re.search(r"<svg\b[^>]*>", src)
    if not root:
        sys.exit(f"error: no root <svg> in {APP_ICON_SVG}")
    vb = re.search(r'viewBox="([^"]+)"', root.group(0))
    if not vb:
        sys.exit(f"error: no viewBox on {APP_ICON_SVG}")
    body = src[root.end():src.rfind("</svg>")]
    return vb.group(1), body


def compose(base_svg: Path, x: float, y: float, size: float, out: Path) -> None:
    """Nest the app icon into base_svg's user space and write the composite."""
    base = base_svg.read_text()
    vb, body = app_icon_inner_svg()
    nested = (
        f'\n  <!-- App icon nested from icon_app.svg (generated; do not edit) -->\n'
        f'  <svg x="{x:g}" y="{y:g}" width="{size:g}" height="{size:g}"'
        f' viewBox="{vb}">{body}\n  </svg>\n'
    )
    idx = base.rfind("</svg>")
    out.write_text(base[:idx] + nested + base[idx:])


def render_preview(svg: Path, png: Path, size: int = 512) -> None:
    run(["rsvg-convert", "-w", str(size), "-h", str(size), str(svg), "-o", str(png)])


# --- Document icon rendering ------------------------------------------------

def render_doc_icon(svg: Path, out: Path) -> None:
    """Render a document icon as a PDF on a square page, Apple geometry.

    The source SVGs draw the page artwork inside a larger canvas, which would
    leave visible padding in Finder. A derived temp SVG gets a square viewBox
    centered on the artwork bounds, scaled so the artwork fills ~97% of the
    page height (Apple's GenericDocumentIcon geometry). Drop-shadow filters
    are stripped from the derived copy first: they rasterize into faint
    translucent halos around the artwork.
    """
    with tempfile.TemporaryDirectory() as tmp:
        tmp_svg = Path(tmp) / "doc.svg"
        tmp_png = Path(tmp) / "doc.png"
        tmp_svg.write_text(re.sub(r' filter="url\(#[^"]*\)"', "", svg.read_text()))
        run(["rsvg-convert", "-w", "1024", "-h", "1024", str(tmp_svg), "-o", str(tmp_png)])

        # magick reports "PNG <trimW>x<trimH> <origW>x<origH>+<X>+<Y>"
        info = run(["magick", str(tmp_png), "-trim", "info:"]).split()
        w, h = (int(v) for v in info[2].split("x"))
        # Geometry is "<W>x<H><+X><+Y>".
        m = re.search(r"^[0-9]+x[0-9]+([+-][0-9]+)([+-][0-9]+)$", info[3])
        x, y = int(m.group(1)), int(m.group(2))

        # Trim bounds come from a 1024px raster; convert back to SVG user
        # units (templates may have an offset viewBox that xMidYMid-meets
        # into the canvas) before rewriting the root tag.
        src = tmp_svg.read_text()
        root = re.search(r"<svg\b[^>]*>", src)
        tag = root.group(0)
        vb = re.search(r'viewBox="([^"]+)"', tag)
        if vb:
            vbx, vby, vbw, vbh = (float(v) for v in re.split(r"[\s,]+", vb.group(1).strip()))
            mw = re.search(r"\swidth=\"([\d.]+)\"", tag)
            mh = re.search(r"\sheight=\"([\d.]+)\"", tag)
            canvas_w = float(mw.group(1)) if mw else vbw
            canvas_h = float(mh.group(1)) if mh else vbh
            scale = min(canvas_w / vbw, canvas_h / vbh)
            off_x = (canvas_w - vbw * scale) / 2
            off_y = (canvas_h - vbh * scale) / 2
            ux = vbx + (x - off_x) / scale
            uy = vby + (y - off_y) / scale
            uw = w / scale
            uh = h / scale
        else:
            ux, uy, uw, uh = float(x), float(y), float(w), float(h)
        s = int(max(uw, uh) / 0.969)
        vx = int(ux + uw / 2 - s / 2)
        vy = int(uy + uh / 2 - s / 2)

        def fix(m: re.Match) -> str:
            t = m.group(0)
            t = re.sub(r'viewBox="[^"]*"', f'viewBox="{vx} {vy} {s} {s}"', t)
            t = re.sub(r'width="[^"]*"', f'width="{s}"', t)
            t = re.sub(r'height="[^"]*"', f'height="{s}"', t)
            return t

        tmp_svg.write_text(re.sub(r"<svg\b[^>]*>", fix, src, count=1))
        run(["rsvg-convert", "-f", "pdf", str(tmp_svg), "-o", str(out)])
        print(f"  {out.name}: artwork {w}x{h}+{x}+{y} centered in square {s}px page")


def doc_pdf_name(stem: str) -> str:
    if stem == "icon_file_7z":
        return "HoneyBundle7zFile"  # historical name, not HoneyBundleIconFile7zFile
    return "HoneyBundle" + "".join(p.capitalize() for p in stem.split("_")) + "File"


# --- Test run (--test) ---------------------------------------------------------

TEST_DIR = IMAGES_DIR / "Test"


def job_test() -> None:
    """Generate every icon into _Icons/Images/Test/ without touching app assets."""
    if TEST_DIR.exists():
        shutil.rmtree(TEST_DIR)
    TEST_DIR.mkdir(parents=True)

    # Composites.
    size = 512 * HONEYPKG_CUBE_SCALE
    cx, cy = HONEYPKG_CUBE_CENTER
    honeypkg_svg = TEST_DIR / "honeypkg_composite.svg"
    compose(HONEYPKG_BASE_SVG, cx - size / 2, cy - size / 2, size, honeypkg_svg)
    render_preview(honeypkg_svg, TEST_DIR / "honeypkg_composite_preview.png")

    size = 512 * WELCOME_APP_SCALE
    off = (512 - size) / 2
    welcome_svg = TEST_DIR / "welcome_composite.svg"
    compose(WELCOME_BASE_SVG, off, off, size, welcome_svg)
    render_preview(welcome_svg, TEST_DIR / "welcome_composite_preview.png")

    # One preview PNG per document icon, named after the PDF it would deploy.
    render_preview(ARCHIVE_BASE_SVG, TEST_DIR / "HoneyBundleArchiveFile_preview.png")
    for svg in sorted(IMAGES_DIR.glob("*_left_extension.svg")):
        stem = svg.name[: -len("_left_extension.svg")]
        if stem == "sample_zip":
            continue  # duplicate of zip_left_extension
        render_preview(svg, TEST_DIR / f"{doc_pdf_name(stem)}_preview.png")

    print(f"Test run complete: {len(list(TEST_DIR.iterdir()))} files in {TEST_DIR.relative_to(ROOT)}")


# --- Individual jobs ---------------------------------------------------------

def job_app_icon() -> None:
    APP_ICON_BUNDLE_ASSETS.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(APP_ICON_SVG, APP_ICON_BUNDLE_ASSETS / "icon_app.svg")
    print("App icon: copied icon_app.svg into AppIcon.icon/Assets/")


def job_honeypkg() -> None:
    composite = IMAGES_DIR / "honeypkg_composite.svg"
    size = 512 * HONEYPKG_CUBE_SCALE
    cx, cy = HONEYPKG_CUBE_CENTER
    compose(HONEYPKG_BASE_SVG, cx - size / 2, cy - size / 2, size, composite)
    render_preview(composite, IMAGES_DIR / "honeypkg_composite_preview.png")
    render_doc_icon(composite, RES / "HoneyBundlePkg.pdf")
    print(".honeypkg icon: composited + rendered")


def job_welcome() -> None:
    composite = IMAGES_DIR / "welcome_composite.svg"
    size = 512 * WELCOME_APP_SCALE
    off = (512 - size) / 2
    compose(WELCOME_BASE_SVG, off, off, size, composite)
    render_preview(composite, IMAGES_DIR / "welcome_composite_preview.png")
    run(["rsvg-convert", "-f", "pdf", "-w", "1024", "-h", "1024",
         str(composite), "-o", str(RES / "HoneyBundleWelcomeLogo.pdf")])
    print("Welcome logo: composited + rendered")


def job_docs() -> None:
    RES.mkdir(parents=True, exist_ok=True)
    print("Rendering document icons (square pages, Apple geometry):")
    render_doc_icon(ARCHIVE_BASE_SVG, RES / "HoneyBundleArchiveFile.pdf")
    for svg in sorted(IMAGES_DIR.glob("*_left_extension.svg")):
        stem = svg.name[: -len("_left_extension.svg")]
        if stem == "sample_zip":
            continue  # duplicate of zip_left_extension
        render_doc_icon(svg, RES / f"{doc_pdf_name(stem)}.pdf")


# --- Template authoring (--generate) -----------------------------------------

TEMPLATE_LABEL_RE = re.compile(r"(>[.][^<]*</text>)")
FIT_ATTRS = ' textLength="740" lengthAdjust="spacingAndGlyphs"'
MAX_LABEL_LEN = 8  # labels longer than this (incl. leading dot) get FIT_ATTRS


def stem_for(ext: str) -> str:
    return re.sub(r"[^0-9A-Za-z]+", "_", ext)


def job_generate(exts: list[str], force: bool) -> None:
    if not TEMPLATE.exists():
        sys.exit(f"error: template not found: {TEMPLATE}")
    written: list[Path] = []
    for ext in exts:
        ext = ext.lstrip(".")
        src = TEMPLATE.read_text()
        # Re-prefix the template's ids so each generated file is unique.
        src = src.replace("ic-tar_zst-", f"ic-{stem_for(ext)}-")
        label = f".{ext}"
        if len(label) > MAX_LABEL_LEN:
            src = src.replace('letter-spacing="6"\n',
                              f'letter-spacing="6"{FIT_ATTRS}\n', 1)
        src, n = TEMPLATE_LABEL_RE.subn(f">{label}</text>", src, count=1)
        if n != 1:
            sys.exit(f"error: could not find template label in {TEMPLATE}")
        stem = stem_for(ext)
        svg_path = IMAGES_DIR / f"{stem}_left_extension.svg"
        png_path = IMAGES_DIR / f"{stem}_left_extension_preview.png"
        if svg_path.exists() and not force:
            print(f"skip .{ext}: {svg_path.name} already exists (--force to overwrite)")
            continue
        svg_path.write_text(src)
        render_preview(svg_path, png_path)
        print(f".{ext} -> {svg_path.name} + {png_path.name}")
        written.append(svg_path)
    if written:
        print("\nDone. New templates are picked up by the next docs render.")


# --- Main ---------------------------------------------------------------------

def main() -> None:
    ap = argparse.ArgumentParser(
        description=__doc__.splitlines()[0],
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    ap.add_argument("--app-icon", action="store_true",
                    help="copy icon_app.svg into the AppIcon.icon bundle")
    ap.add_argument("--honeypkg", action="store_true",
                    help="render the .honeypkg document icon")
    ap.add_argument("--welcome", action="store_true",
                    help="render the welcome-window logo")
    ap.add_argument("--docs", action="store_true",
                    help="render all document-icon PDFs")
    ap.add_argument("--generate", nargs="+", metavar="EXT",
                    help="author new document-icon templates for these extensions")
    ap.add_argument("--force", action="store_true",
                    help="with --generate: overwrite existing templates")
    ap.add_argument("--all", action="store_true",
                    help="run every job except --generate (the default)")
    ap.add_argument("--test", action="store_true",
                    help="dry run: generate everything into _Icons/Images/Test/ "
                         "without pushing anything to the app")
    args = ap.parse_args()

    if args.test:
        job_test()
        return

    if not any([args.app_icon, args.honeypkg, args.welcome, args.docs,
                args.generate, args.all]):
        args.all = True

    if args.all or args.app_icon:
        job_app_icon()
    if args.all or args.docs:
        job_docs()
    if args.all or args.honeypkg:
        job_honeypkg()
    if args.all or args.welcome:
        job_welcome()
    if args.generate:
        job_generate(args.generate, args.force)


if __name__ == "__main__":
    main()