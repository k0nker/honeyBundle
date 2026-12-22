#!/bin/bash
# Renders zimZip icons from the original root-level SVGs (which stay untouched).
#
#   bash icon_render.sh
#
# Companion script: python3 icon_generate.py <ext> ...  creates new
# _Icons/<stem>_left_extension.svg templates for extensions that need icons.
#
# Outputs:
#   zimZipApp/AppIcon.icon/Assets/foreground.png  app icon artwork (Icon Composer .icon bundle)
#   zimZipApp/Resources/*.pdf                     document icons, one per zimZip file type:
#     ZimZipArchiveFile.pdf  generic fallback (zip_original.svg, no extension label) for
#                            zimZip-associated types that have no custom icon
#     ZimZip<Stem>File.pdf   one per _Icons/<stem>_left_extension.svg template
#     ZimZipPkg.pdf          .zimpkg document icon
#
# The app icon is a macOS 26+ Icon Composer .icon bundle: the system renders
# every size and applies dark/mono (Liquid Glass) treatments automatically,
# so no PNG size ladder is needed anymore.
#
# Requires: rsvg-convert (brew install librsvg)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
ICON_BUNDLE="$ROOT/zimZipApp/AppIcon.icon"
ICONS_DIR="$ROOT/_Icons"
RES="$ROOT/zimZipApp/Resources"

mkdir -p "$ICON_BUNDLE/Assets" "$RES"

# --- App icon: rasterized artwork for the Icon Composer bundle ---
# (actool's icon exporter needs PNG assets, not SVG.)
# Trim to the artwork bounds, scale it up so the longer dimension fills
# ~88% of the canvas (small equal padding around the edges, like most
# macOS apps), and re-center on a transparent 1024 canvas.
APP_PNG="$(mktemp /tmp/appicon.XXXXXX.png)"
rsvg-convert -w 1024 -h 1024 "$ROOT/icon_app.svg" -o "$APP_PNG"
magick "$APP_PNG" -trim +repage -resize 901x901 -background none -gravity center \
  -extent 1024x1024 "$ICON_BUNDLE/Assets/foreground.png"
rm -f "$APP_PNG"

# --- Document icons: vector PDFs referenced by CFBundleTypeIconFile ---
# The source SVGs draw the page artwork inside a larger 1024x1024 canvas,
# which leaves visible padding above/below the icon in Finder. Render via a
# derived temp SVG with a square viewBox centered on the artwork bounds,
# scaled so the artwork fills ~97% of the page height (matching Apple's
# GenericDocumentIcon geometry: 384x496 artwork on a 512x512 square page,
# i.e. 75% wide / 97% tall). The originals stay untouched.
render_doc_icon() {
  local svg="$1" out="$2" tmp_png tmp_svg w h x y s vx vy
  tmp_png="$(mktemp /tmp/docicon.XXXXXX.png)"
  tmp_svg="$(mktemp /tmp/docicon.XXXXXX.svg)"
  # Strip drop-shadow filter references from the derived copy: the shadows
  # rasterize into the PDF as faint translucent halos around the artwork.
  # Trim/centering then measure the solid artwork only.
  sed -E 's/ filter="url\(#[^"]*\)"//g' "$svg" > "$tmp_svg"
  rsvg-convert -w 1024 -h 1024 "$tmp_svg" -o "$tmp_png"
  # magick reports "PNG <trimW>x<trimH> <origW>x<origH>+<X>+<Y>"
  local info wh geom
  info="$(magick "$tmp_png" -trim info:)"
  wh="$(echo "$info" | awk '{print $3}')"
  geom="$(echo "$info" | awk '{print $4}')"
  w="${wh%%x*}"
  h="${wh#*x}"
  x="${geom#*+}"; x="${x%%+*}"
  y="${geom##*+}"
  # Trim bounds come from a 1024px raster, but the viewBox we rewrite lives in
  # SVG user units. Templates with a nonzero/offset viewBox (e.g. "184 96 628
  # 832" on a 1024 canvas) scale user units up to fill the raster, so the
  # pixel measurements must be converted back to user space first — otherwise
  # the artwork lands far smaller than intended on the final page.
  # Square viewBox side so the longer artwork dimension is 97% of the page.
  # Only rewrite the root <svg> tag attributes; a plain sed would clobber
  # every element's width/height attributes.
  s_vx_vy="$(python3 - "$tmp_svg" "$w" "$h" "$x" "$y" <<'PYEOF'
import re, sys
path, w, h, x, y = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5])
src = open(path).read()
root = re.search(r'<svg\b[^>]*>', src)
tag = root.group(0)
vb = re.search(r'viewBox="([^"]+)"', tag)
if vb:
    vbx, vby, vbw, vbh = [float(v) for v in re.split(r'[\s,]+', vb.group(1).strip())]
    m_w = re.search(r'\swidth="([\d.]+)"', tag)
    m_h = re.search(r'\sheight="([\d.]+)"', tag)
    canvas_w = float(m_w.group(1)) if m_w else vbw
    canvas_h = float(m_h.group(1)) if m_h else vbh
    # rsvg-convert default preserveAspectRatio is xMidYMid meet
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
def fix(m):
    tag = m.group(0)
    tag = re.sub(r'viewBox="[^"]*"', f'viewBox="{vx} {vy} {s} {s}"', tag)
    tag = re.sub(r'width="[^"]*"', f'width="{s}"', tag)
    tag = re.sub(r'height="[^"]*"', f'height="{s}"', tag)
    return tag
src = re.sub(r'<svg\b[^>]*>', fix, src, count=1)
open(path, 'w').write(src)
print(f"{vx} {vy} {s}")
PYEOF
)"
  vx="${s_vx_vy%% *}"
  rest="${s_vx_vy#* }"
  vy="${rest%% *}"
  s="${rest#* }"
  rsvg-convert -f pdf "$tmp_svg" -o "$out"
  rm -f "$tmp_png" "$tmp_svg"
  echo "  $(basename "$out"): artwork ${w}x${h}+${x}+${y} centered in square ${s}px page"
}

echo "Rendering document icons (square pages, Apple geometry):"

# Generic fallback icon: zimZip-associated types with no custom icon.
render_doc_icon "$ROOT/zip_original.svg" "$RES/ZimZipArchiveFile.pdf"

# One icon per _Icons template. PDF name is ZimZip<Stem>File.pdf with each
# underscore-separated part capitalized ("tar_gz" -> ZimZipTarGzFile).
for svg in "$ICONS_DIR"/*_left_extension.svg; do
  stem="$(basename "$svg" _left_extension.svg)"
  [ "$stem" = "sample_zip" ] && continue   # duplicate of zip_left_extension
  if [ "$stem" = "icon_file_7z" ]; then
    pdf="ZimZip7zFile"                     # historical name, not ZimZipIconFile7zFile
  else
    pdf="ZimZip$(python3 -c 'import sys; print("".join(p.capitalize() for p in sys.argv[1].split("_")))' "$stem")File"
  fi
  render_doc_icon "$svg" "$RES/$pdf.pdf"
done

render_doc_icon "$ROOT/icon_zimpkg.svg" "$RES/ZimZipPkg.pdf"

# Welcome-window hero logo: the bordered squircle artwork from the
# root-level SVG (icon_welcome_logo.svg), shown large on the welcome page.
rsvg-convert -f pdf -o "$RES/ZimZipWelcomeLogo.pdf" "$ROOT/icon_welcome_logo.svg"

echo "Rendered AppIcon.icon bundle + document icon PDFs."