"""Build the dashboard's brand assets from the project's own logo files.

## WHICH FILE IS "THE APP LOGO"

`assets/branding/` holds three images, and they are not interchangeable:

  - `icon.png`         512x512  THE APP ICON. `project.godot` sets
                                 `config/icon` to it and every Android
                                 launcher size in `export_presets.cfg` is
                                 cut from it. It is the new vector mark the
                                 project draws in `scripts/ui/newton_mark.gd`:
                                 Newton's portrait in a cog, the spectacles,
                                 the orbital swoosh, the apple and the coral
                                 F arrow - with NO baked text, which is why
                                 it reads at 16 px.

  - `logo.png`         472x472  the wordmark lockup: the same badge with
                                 "NEWTONS Playground - LEARN | EXPLORE |
                                 ACCELERATE" burned into the pixels. It is a
                                 PRINT mark, not an interface icon: below
                                 about 150 px the lettering is a smear.

  - `logo_circle.png`  472x472  the older badge with a heavier rim.

`assets/branding/` is the SOURCE and this script never writes to it. The
dashboard gets derivative copies, because the browser draws the icon at
36 px in the header and the lockup at 128 px on the login screen, and a
472x472 truecolour PNG is 421 KB.

## WHAT IS PRODUCED

  - `logo.png`             256x256  the APP ICON. The header, the login
                                    card, the apple touch icon.
  - `brandmark.png`        256x256  the WORDMARK LOCKUP. The login screen,
                                    where it is large enough to read.
  - `favicon.ico`          16/32/48 the app icon as a multi-size ICO.
  - `favicon-16x16.png`    16x16    the app icon, for a browser that asks
  - `favicon-32x32.png`    32x32    for a PNG rather than an ICO.
  - `favicon.svg`          vector   the app icon wrapped in an SVG, so the
                                    file is TEXT and the Worker's asset build
                                    can inline it.
  - `apple-touch-icon.png` 180x180  the app icon, flattened (iOS paints a
                                    transparent PNG over black).

## ASPECT RATIO AND CROPPING

Every source is square and every output is square, so nothing is stretched.
Nothing is cropped either: the icon's own transparent margin is part of the
mark and is kept exactly as the project drew it.
"""

from __future__ import annotations

import base64
import io
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "assets" / "branding"
TARGET = ROOT / "backend" / "app" / "static" / "dashboard"


def resized(source: Path, size: int) -> Image.Image:
    """The source scaled to `size` x `size`, alpha preserved.

    LANCZOS is used because these are downsamples, which is where the kernel
    matters. The alpha channel is resampled too, so the edge of the circle
    does not pick up a dark fringe.
    """
    with Image.open(source) as raw:
        return raw.convert("RGBA").resize((size, size), Image.LANCZOS)


def quantised(image: Image.Image) -> Image.Image:
    """The image with a 256-colour palette.

    The icon is a drawing with smooth gradients, and a truecolour PNG of it
    at 256 px is 96 KB. A 256-colour palette is 15 KB and, at the size the
    browser actually draws it, indistinguishable. `FASTOCTREE` is the right
    method here because it handles the alpha channel, which `MEDIANCUT` does
    not.
    """
    return image.quantize(colors=256, method=Image.FASTOCTREE)


def saved(image: Image.Image, path: Path, **kwargs) -> None:
    image.save(path, "PNG", optimize=True, **kwargs)
    print("  %-22s %6d bytes" % (path.name, path.stat().st_size))


def main() -> None:
    app_icon = SOURCE / "icon.png"
    lockup = SOURCE / "logo.png"
    for required in (app_icon, lockup):
        if not required.is_file():
            raise SystemExit("missing source asset: %s" % required)

    TARGET.mkdir(parents=True, exist_ok=True)
    print("dashboard brand assets:")

    # The app icon: the header, the login card, everything.
    icon_256 = quantised(resized(app_icon, 256))
    saved(icon_256, TARGET / "logo.png")

    # The wordmark lockup: the login screen only, where it is big enough to
    # read. It is NOT used as an interface icon anywhere.
    saved(quantised(resized(lockup, 256)), TARGET / "brandmark.png")

    # The favicon, at the sizes a browser actually asks for.
    for size in (16, 32):
        saved(quantised(resized(app_icon, size)),
              TARGET / ("favicon-%dx%d.png" % (size, size)))

    icon_256.save(
        TARGET / "favicon.ico",
        format="ICO",
        sizes=[(16, 16), (32, 32), (48, 48)],
    )
    print("  %-22s %6d bytes  (16x16, 32x32, 48x48)"
          % ("favicon.ico", (TARGET / "favicon.ico").stat().st_size))

    # The SVG favicon: the 64 px icon as a data URI inside an SVG, so the
    # file is still TEXT and the Worker's asset build can inline it.
    buffer = io.BytesIO()
    quantised(resized(app_icon, 64)).save(buffer, "PNG", optimize=True)
    encoded = base64.b64encode(buffer.getvalue()).decode("ascii")
    svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"'
        ' width="64" height="64" role="img"'
        ' aria-label="Newton\'s Playground">'
        '<image href="data:image/png;base64,%s" x="0" y="0" width="64"'
        ' height="64"/>'
        "</svg>\n" % encoded
    )
    (TARGET / "favicon.svg").write_text(svg, encoding="utf-8", newline="\n")
    print("  %-22s %6d bytes"
          % ("favicon.svg", (TARGET / "favicon.svg").stat().st_size))

    # The apple touch icon, at 180 px.
    saved(quantised(resized(app_icon, 180)), TARGET / "apple-touch-icon.png")


if __name__ == "__main__":
    main()
