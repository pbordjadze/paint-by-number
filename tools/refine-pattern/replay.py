#!/usr/bin/env python3
"""Replays a tester's tracing pattern (make_gestures.py) on the parrots coloring book of
`Tests/Corpus` with `pbn refine`, then fills (Make Cell, the photo's color) on what it made, and
prints analyze.py's headline numbers for both: areas, detail areas, numbers hidden at fit,
paints added, "too small" toasts. Run it with two builds of pbn (PBN=...) to compare them.
Needs Pillow; writes only under <work-dir>.
    python3 tools/refine-pattern/replay.py <work-dir> [--strokes 1000] [--fills 1000]
      [--gestures lines.json] [--seed 1] [--template base.pbnt]
--gestures replays a script already made (the same lines for two builds); otherwise one is
made with make_gestures.py's defaults and --strokes, --seed. --template traces on that base
(a template of the parrots) instead of the book `pbn refine` makes from the committed maps."""
import argparse, json, os, subprocess, sys
from PIL import Image
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
from common import ROOT, run

a = argparse.ArgumentParser()
a.add_argument('work'); a.add_argument('--strokes', type=int, default=1000); a.add_argument('--fills', type=int, default=1000)
a.add_argument('--gestures'); a.add_argument('--seed', type=int, default=1); a.add_argument('--template')
o = a.parse_args()
os.makedirs(o.work, exist_ok=True)


def convert(src, dst, mode):
    if not os.path.exists(dst):
        Image.open(src).convert(mode).save(dst)
    return dst


photo = convert(os.path.join(ROOT, 'Tests/Corpus/parrots.jpg'), os.path.join(o.work, 'parrots.ppm'), 'RGB')
edges = convert(os.path.join(ROOT, 'tools/baseline/lines/parrots-contours.png'), os.path.join(o.work, 'parrots-contours.pgm'), 'L')
lines = convert(os.path.join(ROOT, 'tools/baseline/lines/parrots-drawing.png'), os.path.join(o.work, 'parrots-drawing.pgm'), 'L')

script = o.gestures or os.path.join(o.work, 'lines.json')
if not o.gestures:
    subprocess.run([sys.executable, os.path.join(here, 'make_gestures.py'), script, '--strokes', str(o.strokes),
                    '--seed', str(o.seed)], check=True)
traced = os.path.join(o.work, 'traced')
base = ['--template', o.template] if o.template else ['--edges', edges, '--lines', lines]
run('refine', photo, script, '--out', traced, *base, '--no-steps')

fills = os.path.join(o.work, 'fills.json')
if o.fills:
    subprocess.run([sys.executable, os.path.join(here, 'make_gestures.py'), os.path.join(o.work, 'all.json'), '--frames', '0',
                    '--strokes', '0', '--fills', str(o.fills), '--seed', str(o.seed)], check=True, stdout=subprocess.DEVNULL)
    g = json.load(open(os.path.join(o.work, 'all.json')))
    g['gestures'] = [x for x in g['gestures'] if x['tool'] == 'fill']
    json.dump(g, open(fills, 'w'))
    filled = os.path.join(o.work, 'filled')
    run('refine', photo, fills, '--out', filled, '--template', os.path.join(traced, 'template.pbnt'), '--no-steps')

for name in ['traced'] + (['filled'] if o.fills else []):
    out = subprocess.run([sys.executable, os.path.join(here, 'analyze.py'), os.path.join(o.work, name)],
                         capture_output=True, text=True, check=True).stdout
    print(name, out.strip().splitlines()[-1])
if o.fills:
    base = json.load(open(os.path.join(traced, 'refine.json')))['palette']
    print('filled', subprocess.run([sys.executable, os.path.join(here, 'added_paints.py'), os.path.join(o.work, 'filled', 'template.pbnt'),
                                    str(base)], capture_output=True, text=True, check=True).stdout.strip())
