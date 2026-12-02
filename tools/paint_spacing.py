#!/usr/bin/env python3
"""How far apart a painting's paints are, at each Colors setting and paint spacing.

    tools/paint_spacing.py --out DIR [--spacings 1,1.5] [--colors 24,48,96,150] [--sheets NAME,...]

Generates every photo of Tests/Corpus as a new painting is made (a coloring book from the
committed maps of tools/baseline/lines, beauty paint, the app's `CreateModel.newTuning`) at
each Colors count and `PipelineTuning.paintSpacing` (`--tuning paintSpacing=S`), and prints per
photo and over the corpus: the paints made, the median distance from a paint to its nearest
(OKLab, from the palette's sRGB hex, so within about 0.002 of the pipeline's own), how many
paints lie within 0.03 of another, the nearest pair, the regions, and `valid`. With --sheets,
`DIR/sheet-<name>.png` lays each run of those photos out: the painting (pbn's raster.ppm) over
its paints in number order (kit order: a family light to dark, so near twins sit side by side
as in the tray), each swatch ringed red when another paint lies within 0.03. Look at the
sheets with the Read tool.

Requires a static release build of pbn (tools/swift.sh build -c release --static-swift-stdlib,
or PBN=/path/to/pbn) and Pillow. Painting-company row: Colors' identical paints.
"""
import argparse
import json
import math
import os
import statistics
import subprocess
from concurrent.futures import ThreadPoolExecutor

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PBN = os.environ.get("PBN", os.path.join(ROOT, ".build", "release", "pbn"))
NAMES = ["barn", "espresso", "hibiscus", "lighthouse", "parrots", "regatta"]
NEW_TUNING = ["--tuning", "subjectCellSize=2.5", "--tuning", "faceCellSize=3"]
NEAR = 0.03


def linear(c):
    c /= 255
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def oklab(hex_color):
    r, g, b = (linear(int(hex_color[i:i + 2], 16)) for i in (0, 2, 4))
    lms = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b,
           0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b,
           0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    l, m, s = (math.copysign(abs(x) ** (1 / 3), x) for x in lms)
    return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)


def prepare(out):
    inputs = os.path.join(out, "input")
    os.makedirs(inputs, exist_ok=True)
    for name in NAMES:
        ppm = os.path.join(inputs, name + ".ppm")
        if not os.path.exists(ppm):
            Image.open(os.path.join(ROOT, "Tests", "Corpus", name + ".jpg")).convert("RGB").save(ppm)
        for kind in ("contours", "drawing"):
            pgm = os.path.join(inputs, f"{name}-{kind}.pgm")
            if not os.path.exists(pgm):
                Image.open(os.path.join(ROOT, "tools", "baseline", "lines", f"{name}-{kind}.png")).convert("L").save(pgm)
    return inputs


def run(job):
    inputs, out, name, colors, spacing = job
    target = os.path.join(out, f"{name}-{colors}-{spacing}")
    args = [PBN, "generate", os.path.join(inputs, name + ".ppm"), target, "--colors", str(colors),
            "--line-style", "coloringBook", "--edges", os.path.join(inputs, f"{name}-contours.pgm"),
            "--lines", os.path.join(inputs, f"{name}-drawing.pgm"), "--paint-mix", "beauty",
            *NEW_TUNING, "--tuning", f"paintSpacing={spacing}"]
    subprocess.run(args, check=True, capture_output=True)
    with open(os.path.join(target, "stats.json")) as f:
        stats = json.load(f)
    labs = [oklab(h) for h in stats["palette"]]
    nearest = [min(math.dist(a, b) for j, b in enumerate(labs) if j != i) for i, a in enumerate(labs)]
    return dict(name=name, colors=colors, spacing=spacing, dir=target, palette=stats["palette"], nearest=nearest,
                paints=len(labs), median=statistics.median(nearest), near=sum(d < NEAR for d in nearest),
                least=min(nearest), regions=stats["regions"], valid=stats["valid"])


def sheet(runs, path):
    width, swatch = 900, 24
    per_row = width // swatch
    blocks = []
    for r in runs:
        picture = Image.open(os.path.join(r["dir"], "raster.ppm")).convert("RGB")
        picture = picture.resize((width, round(picture.height * width / picture.width)))
        rows = math.ceil(r["paints"] / per_row)
        block = Image.new("RGB", (width, 24 + picture.height + rows * swatch + 8), "white")
        draw = ImageDraw.Draw(block)
        draw.text((6, 5), f"{r['name']}  Colors {r['colors']}  spacing {r['spacing']}: {r['paints']} paints, "
                          f"median nearest {r['median']:.3f}, {r['near']} within {NEAR}", fill="black")
        block.paste(picture, (0, 24))
        for i, (h, d) in enumerate(zip(r["palette"], r["nearest"])):
            x, y = (i % per_row) * swatch, 24 + picture.height + (i // per_row) * swatch
            draw.rectangle([x + 1, y + 1, x + swatch - 2, y + swatch - 2], fill="#" + h,
                           outline="red" if d < NEAR else "white", width=2)
        blocks.append(block)
    out = Image.new("RGB", (width, sum(b.height for b in blocks)), "white")
    y = 0
    for b in blocks:
        out.paste(b, (0, y))
        y += b.height
    out.save(path)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", required=True)
    ap.add_argument("--spacings", default="1,1.5")
    ap.add_argument("--colors", default="24,48,96,150")
    ap.add_argument("--sheets", default="")
    a = ap.parse_args()
    spacings = [float(s) for s in a.spacings.split(",")]
    counts = [int(c) for c in a.colors.split(",")]
    inputs = prepare(a.out)
    jobs = [(inputs, a.out, n, c, s) for s in spacings for n in NAMES for c in counts]
    with ThreadPoolExecutor(os.cpu_count() or 4) as ex:
        runs = list(ex.map(run, jobs))
    print(f"{'spacing':>7} {'photo':10} {'colors':>6} | paints median-nearest within-{NEAR} nearest regions valid")
    for r in runs:
        print(f"{r['spacing']:7} {r['name']:10} {r['colors']:6} | {r['paints']:6} {r['median']:14.4f} "
              f"{r['near']:9} {r['least']:7.4f} {r['regions']:7} {r['valid']}")
    print(f"\n{'spacing':>7} {'colors':>6} | mean paints  median nearest  within {NEAR} (of all)  mean regions")
    for s in spacings:
        for c in counts:
            rs = [r for r in runs if r["spacing"] == s and r["colors"] == c]
            print(f"{s:7} {c:6} | {sum(r['paints'] for r in rs) / len(rs):11.1f} "
                  f"{statistics.median(r['median'] for r in rs):15.4f} "
                  f"{sum(r['near'] for r in rs):8}/{sum(r['paints'] for r in rs):<8} "
                  f"{sum(r['regions'] for r in rs) / len(rs):12.0f}")
    for name in filter(None, a.sheets.split(",")):
        sheet([r for r in runs if r["name"] == name], os.path.join(a.out, f"sheet-{name}.png"))


if __name__ == "__main__":
    main()
