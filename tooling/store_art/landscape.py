import math
import random
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

out = Path(__file__).resolve().parents[2] / "dist/apple/art"
out.mkdir(parents=True, exist_ok=True)
R = random.Random(77)
w, h = 2400, 1350
im = Image.new("RGB", (w, h))
d = ImageDraw.Draw(im)


def grad(y0, y1, a, b):
    for i in range(y0, y1):
        t = (i - y0) / (y1 - y0)
        d.line((0, i, w, i), tuple(int(x + (y - x) * t) for x, y in zip(a, b)))


grad(0, 500, (200, 68, 51), (255, 155, 69))
grad(500, 865, (255, 155, 69), (255, 216, 124))
d.ellipse((1172, 204, 1832, 864), fill="#fff3bf")
for _ in range(25):
    x = R.randrange(-200, 2350)
    y = R.randrange(150, 730)
    width = R.randrange(200, 720)
    color = R.choice(["#ffcb7d", "#ffb16a", "#ffd185"])
    for j in range(4):
        dx = R.randrange(130)
        d.polygon(
            [
                (x + dx, y + j * 5),
                (x + width * 0.7, y - 8 + j * 5),
                (x + width + dx, y + j * 5),
                (x + width * 0.65, y + j * 5 + 6),
            ],
            fill=color,
        )


def ridge(y, amp, col, seed):
    x = np.arange(w)
    noise = np.random.default_rng(seed)
    wave = sum(
        np.interp(x, np.linspace(0, w, 2**k), noise.uniform(-1, 1, 2**k))
        * amp
        * 0.62 ** (k - 3)
        for k in range(3, 12)
    )
    yy = y + wave
    d.polygon([(0, h), *zip(x.tolist(), yy.tolist()), (w, h)], fill=col)
    return yy


ridge(687, 117, "#ee7f4d", 5)
ridge(740, 108, "#ce533d", 7)
ridge(806, 122, "#a04040", 1)
ridge(853, 100, "#693544", 3)
grad(873, h, (255, 174, 91), (168, 60, 57))
for i in range(1050):
    y = R.randrange(875, h)
    x = R.gauss(1500, (y - 800) * 0.35)
    r = R.uniform(1, 100)
    d.ellipse(
        (x - r, y, x + r, y + R.randint(1, 6)),
        fill=R.choice(["#fff3c6", "#ffcb7a", "#ffad56"]),
    )


def pine(x, y, s, c):
    d.polygon([(x - s * 0.02, y), (x + s * 0.02, y), (x, y - s)], fill=c)
    for i in range(19):
        r = (i + 1) / 19
        a = y - s + r * s * 0.82
        width = R.uniform(0.09, 0.2) * r * s
        d.polygon(
            [
                (x, a - s * 0.09),
                (x - width, a + s * 0.08),
                (x, a + s * 0.047),
                (x + width, a + s * 0.095),
            ],
            fill=c,
        )


for x0, x1, y, slope, c in [
    (0, 1020, 715, 240, "#283546"),
    (1810, 2400, 960, -190, "#383144"),
    (0, 1190, 901, 265, "#112b38"),
    (1560, 2400, 1220, -250, "#132939"),
    (0, 2400, 1390, -15, "#0b1a28"),
]:
    pts = []
    for x in range(x0, x1, 4):
        t = (x - x0) / (x1 - x0)
        a = y + slope * t + 9 * math.sin(x * 0.02) + R.uniform(-4, 4)
        pts.append((x, a))
        if R.random() < 0.38:
            pine(x, a + 6, R.uniform(24, 165) * (1 - t if x0 == 0 else t), c)
    d.polygon(
        pts + [(x1, max(y, y + slope) + 16), (x0, max(y, y + slope) + 16)], fill=c
    )
d.polygon([(0, 1100), (950, 1350), (0, 1350)], fill="#0b1a28")
d.polygon([(2400, 1070), (1660, 1350), (2400, 1350)], fill="#0b1a28")
for x, y, s in [
    (230, 1390, 980),
    (14, 1400, 710),
    (448, 1490, 744),
    (2250, 1450, 911),
    (2070, 1420, 600),
    (1890, 1420, 417),
]:
    pine(x, y, s, "#0b1a28")
for x, y, s in [
    (965, 370, 1),
    (1090, 313, 0.72),
    (1220, 383, 0.53),
    (1025, 482, 0.42),
    (870, 487, 0.35),
]:
    d.polygon(
        [
            (x + s * u, y + s * v)
            for u, v in [
                (-91, -30),
                (-63, -29),
                (-31, -21),
                (0, -5),
                (21, -31),
                (55, -52),
                (84, -56),
                (52, -39),
                (29, -20),
                (9, 8),
                (-2, 14),
                (-36, -10),
            ]
        ],
        fill="#182234",
    )
rng = np.random.default_rng(4)
im = Image.fromarray(
    np.clip(
        np.asarray(im).astype("int16") + rng.normal(0, 5, (h, w, 1)), 0, 255
    ).astype("uint8")
)
im.save(out / "Sunset.jpg", quality=97, subsampling=0)
