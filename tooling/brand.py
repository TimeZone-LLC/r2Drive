"""Regenerate the r2Drive icon family with Pillow and NumPy."""

from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageColor, ImageDraw, ImageFilter

root = Path(__file__).resolve().parents[1]
size = 2048
page = (size, size)


def blank():
    return Image.new("L", page)


def shell(radius=412, dy=0):
    t = np.linspace(0, 2 * np.pi, 1400)
    mask = blank()
    x, y = [radius * 2 * np.sign(a) * abs(a) ** 0.39 for a in (np.cos(t), np.sin(t))]
    ImageDraw.Draw(mask).polygon(list(zip(1024 + x, 1024 + dy * 2 + y)), 255)
    return mask


def pill(x, y, w, h):
    mask = blank()
    ImageDraw.Draw(mask).rounded_rectangle(
        (2 * x, 2 * y, 2 * (x + w), 2 * (y + h)), h, 255
    )
    return mask


def cloud():
    mask = pill(236, 369, 552, 204)
    d = ImageDraw.Draw(mask)
    for x, y, r in [(394, 395, 97), (541, 362, 147), (655, 431, 112)]:
        d.ellipse(((x - r) * 2, (y - r) * 2, (x + r) * 2, (y + r) * 2), 255)
    # Round the joins between the three lobes.
    return mask.filter(ImageFilter.GaussianBlur(16)).point(
        lambda v: max(0, min(255, (v - 126) * 70))
    )


def shifted(mask, y):
    return ImageChops.offset(mask, 0, 2 * y)


def paint(mask, *stops, blur=0, opacity=1):
    if blur:
        mask = mask.filter(ImageFilter.GaussianBlur(2 * blur))
    if opacity != 1:
        mask = mask.point(lambda v: v * opacity)
    if len(stops) == 1:
        ink = ImageColor.getrgb("#" + stops[0]) + (255,)
    else:
        pos, colors = zip(*stops)
        rgb = np.array([ImageColor.getrgb("#" + s) for s in colors])
        strip = np.stack(
            [np.interp(np.arange(size) * 0.5, pos, c) for c in rgb.T], axis=1
        ).astype("uint8")
        ink = Image.fromarray(strip[:, None, :]).resize(page)
    canvas.paste(ink, (0, 0, size, size), mask)


def render():
    outer = shell()
    paint(shifted(outer, 18), "1d110b", blur=21, opacity=0.28)
    paint(shifted(outer, 6), "1d110b", blur=5, opacity=0.13)
    paint(outer, (100, "ffbe79"), (310, "ff7125"), (900, "a72c0d"))
    paint(shell(409, -2), (100, "ffefd2"), (500, "ff732b"), (900, "e53b13"))
    face = shell(405, -3)
    paint(face, (100, "ffa63f"), (422, "ff6d23"), (801, "fa4416"), (916, "de2e0b"))
    paint(ImageChops.subtract(face, shifted(face, 12)), "fff2bc", blur=4, opacity=0.39)
    logo = cloud()
    paint(shifted(logo, 32), "8e1603", blur=29, opacity=0.46)
    paint(shifted(logo, 21), "ae300a", blur=4, opacity=0.47)
    paint(shifted(logo, 15), (252, "ffd4a1"), (552, "ffae79"), (589, "f89059"))
    paint(logo, (215, "ffffff"), (421, "fffdf5"), (580, "ffe2c5"))
    paint(ImageChops.subtract(logo, shifted(logo, 10)), "ffffff", blur=2, opacity=0.8)
    paint(ImageChops.subtract(logo, shifted(logo, -8)), "ffc089", blur=3, opacity=0.48)
    # Inset activity strip with a porcelain reflection and green status lamp.
    paint(pill(203, 652, 618, 130), "ff9a52", blur=2)
    paint(pill(203, 646, 618, 130), (645, "902308"), (775, "f24715"))
    paint(pill(209, 653, 606, 116), (652, "130f17"), (729, "33232b"), (775, "170f1d"))
    paint(pill(267, 703, 356, 20), "04060b")
    paint(pill(269, 708, 352, 14), (708, "ffe3bc"), (721, "fff5da"))
    paint(pill(681, 667, 91, 91), "1bd796", blur=21, opacity=0.33)
    paint(pill(692, 677, 70, 70), "0c151f")
    paint(pill(699, 684, 56, 56), (684, "ddffdd"), (704, "7effb3"), (741, "14df98"))
    paint(pill(712, 690, 30, 13), "ffffff", blur=3, opacity=0.72)


if __name__ == "__main__":
    canvas = Image.new("RGBA", page)
    render()
    desktop = root / "apps/desktop"
    icons = desktop / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
    for n in (16, 32, 64, 128, 256, 512, 1024):
        canvas.resize((n, n), Image.Resampling.LANCZOS).save(
            icons / f"app_icon_{n}.png"
        )
    crop = canvas.crop((150, 150, 1898, 1898))
    for file in (desktop / "assets/drive.png", root / "apps/web/web/drive.png"):
        crop.resize((128, 128), Image.Resampling.LANCZOS).save(file)
    for file in (
        desktop / "assets/drive.ico",
        desktop / "windows/runner/resources/app_icon.ico",
    ):
        crop.resize((256, 256), Image.Resampling.LANCZOS).save(
            file, sizes=[(n, n) for n in [16, 24, 32, 48, 64, 128, 256]]
        )
