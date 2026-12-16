import random
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

root = Path(__file__).resolve().parents[2] / "dist/apple"
raw = root / "raw"
dest = root / "screenshots"
dest.mkdir(exist_ok=True)
W, H = 2880, 1800
ink = "#142639"
white = "#fff5de"
copper = "#ab371f"


def sans(sz, wt=0):
    return ImageFont.truetype("/System/Library/Fonts/Avenir Next.ttc", sz, index=wt)


def italic(sz):
    return ImageFont.truetype(
        "/System/Library/Fonts/Supplemental/Georgia Italic.ttf", sz
    )


def rgb(col):
    return np.array(list(bytes.fromhex(col[1:])))


def scene(scheme, sun, seed):
    global page, d
    a, b, c, *ridges = scheme.split()
    col = [rgb(a), rgb(b)]
    ar = np.linspace(*col, H).astype("uint8")
    page = Image.fromarray(ar[:, None, :]).resize((W, H))
    d = ImageDraw.Draw(page)
    rng = np.random.default_rng(seed)
    rand = random.Random(seed)
    x, y, r = sun
    d.ellipse((x - r, y - r, x + r, y + r), fill=c)
    for i in range(21):
        left = rand.randrange(-500, W)
        y = rand.randrange(850 if seed in (22, 45) else 500, 1200)
        length = rand.randrange(300, 1030)
        d.polygon(
            [
                (left, y),
                (left + length * 0.3, y - rand.randrange(2, 18)),
                (left + length, y),
                (left + length * 0.5, y + rand.randrange(3, 17)),
            ],
            fill=b,
        )
    for k, color in enumerate(ridges):
        xx = np.arange(W)
        wave = sum(
            np.interp(xx, np.linspace(0, W, 2**i), rng.uniform(-1, 1, 2**i))
            * 99
            * 0.61 ** (i - 3)
            for i in range(3, 11)
        )
        yy = (
            (1060 if seed in (22, 45) else 814)
            + 165 * k
            + np.minimum(xx, W - xx) * 0.41
            + wave
        )
        d.polygon([(0, H), *zip(xx.tolist(), yy.tolist()), (W, H)], fill=color)
        if k > 1:
            for i in range(0, W, 7):
                h = rand.randint(22, 95)
                if (
                    k == len(ridges) - 1
                    and min(i, W - i) < 240
                    and rand.random() < 0.06
                ):
                    h = rand.randint(290, 605)
                x, y = i, yy[i] + 12
                for j in range(6):
                    t = (j + 1) / 6
                    r = h * (0.025 + 0.114 * t) * rand.uniform(0.84, 1.12)
                    p = y - h + h * 0.135 * j
                    d.polygon(
                        [
                            (x, p),
                            (x - r, p + h * 0.33),
                            (x, p + h * 0.28),
                            (x + r, p + h * 0.32),
                        ],
                        fill=color,
                    )
    ar = np.asarray(page).astype("int16") + rng.normal(0, 4.8, (H, W, 1))
    page = Image.fromarray(np.clip(ar, 0, 255).astype("uint8"))
    d = ImageDraw.Draw(page)


def birds(x, y, col, scale=1):
    for a, b, f in [(0, 0, 1), (122, -72, 0.62), (-95, -77, 0.46)]:
        d.polygon(
            [
                (x + (u * f + a) * scale, y + (v * f + b) * scale)
                for u, v in [
                    (-92, -29),
                    (-47, -24),
                    (-4, -8),
                    (24, -31),
                    (56, -42),
                    (90, -46),
                    (45, -28),
                    (20, -7),
                    (2, 13),
                    (-45, -14),
                ]
            ],
            fill=col,
        )


def line(x, y, a, b, size, color=ink, accent=copper, center=False):
    f = sans(size)
    g = italic(round(size * 1.10))
    width = f.getlength(a) + g.getlength(b)
    if center:
        x -= width / 2
    assert x + width < W - 36 and x > 30, (x, width, a, b)
    d.text((x, y), a, font=f, fill=color, anchor="ls")
    d.text((x + f.getlength(a), y), b, font=g, fill=accent, anchor="ls")


def body(x, y, txt, col=ink, size=57, center=False):
    for i, t in enumerate(txt.split("|")):
        d.text(
            (x, y + i * int(size * 1.34)),
            t,
            font=sans(size, 5),
            fill=col,
            anchor="ms" if center else "ls",
        )


def panel(name, x, y, w, box=None, radius=29):
    img = Image.open(raw / (name + ".png")).convert("RGB")
    if box:
        img = img.crop(box)
    h = round(w * img.height / img.width)
    img = img.resize((w, h), Image.Resampling.LANCZOS)
    mask = Image.new("L", (w, h))
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, w - 1, h - 1), radius, fill=255)
    shadow = Image.new("L", (W, H))
    shadow.paste(mask, (x, y + 26))
    page.paste(
        "#0c121c",
        (0, 0, W, H),
        shadow.filter(ImageFilter.GaussianBlur(35)).point(lambda v: v * 0.40),
    )
    page.paste(img, (x, y), mask)


def finish(name):
    assert page.mode == "RGB" and page.size == (2880, 1800)
    page.save(dest / (name + ".png"), compress_level=5)


warm = "#ffe9b7 #ffb15a #fff3c8 #ef7441 #b34a38 #663644 #223449 #0b1b2c"
night = "#0d2034 #46707e #ffb570 #384e64 #20364c #142a40 #0c2130 #091824"
sea = "#cef1e1 #79c1b4 #fff1c3 #518e96 #286273 #193e58 #0d273a #0b1a27"
coral = "#ffe5cc #ff9871 #fff4c9 #e66244 #b13c39 #713245 #33233a #1b1d30"
scene(warm, (2600, 706, 457), 8)
birds(217, 313, ink, 0.83)
line(1440, 182, "R2, S3 & SFTP. ", "One window.", 141, center=True)
body(
    1440, 282, "Switch between cloud buckets and file servers on your Mac.", center=True
)
panel("grid", 260, 348, 2360)
finish("01-browse")
scene(night, (212, 678, 335), 72)
line(1440, 185, "Preview with ", "one click.", 149, white, "#ffb36f", True)
body(
    1440,
    283,
    "Open photos, videos, audio, PDFs and text right where you browse.",
    white,
    center=True,
)
panel("preview", 260, 352, 2360)
finish("02-preview")
scene(sea, (330, 1235, 378), 22)
birds(292, 1110, ink, 0.88)
line(136, 365, "Find the", "", 146)
line(124, 546, "", "right file.", 165, accent="#84381f")
body(135, 689, "Filter by name or|open a favorite folder|from the sidebar.", size=57)
panel("browser", 947, 211, 1820)
panel("search", 798, 991, 1940, (484, 171, 2360, 784))
finish("03-search")
scene(warm, (2580, 736, 460), 23)
birds(2654, 396, ink, 0.85)
line(1440, 182, "Keep transfers ", "in sight.", 150, center=True)
body(
    1440,
    284,
    "Pause your queue, check completed files and retry interrupted transfers.",
    center=True,
)
panel("transfers", 350, 365, 2180)
panel("transfers", 220, 1153, 2440, (484, 985, 2360, 1321))
finish("04-transfers")
scene(night, (2450, 1355, 356), 45)
birds(2415, 1150, ink, 0.84)
line(1830, 351, "Share a", "", 140, white)
line(1812, 525, "", "scoped key.", 144, white, "#ffb36f")
body(
    1834,
    687,
    "Export a connection to|an encrypted file. Send|its passphrase separately.",
    white,
    57,
)
panel("share", 114, 126, 1570, (487, 168, 1849, 1210))
panel("encrypt", 260, 1034, 1470, (713, 488, 1647, 891))
finish("05-sharing")
scene(coral, (2532, 628, 455), 88)
birds(210, 391, ink, 0.72)
line(1440, 183, "Choose ", "your look.", 151, center=True)
body(
    1440,
    282,
    "Mix Shad, Retro or Comic with your favorite colors and light or dark mode.",
    center=True,
)
panel("retro", 155, 393, 2060)
panel("comic-style", 1664, 541, 1030, (730, 178, 1630, 1202), 9)
finish("06-appearance")
