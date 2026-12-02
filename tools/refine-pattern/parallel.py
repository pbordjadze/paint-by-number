#!/usr/bin/env python3
"""A band between two parallel lines g canvas units apart, on a Blank start of make_photo.py's
picture (1200 × 1600 canvas, 1000-pt screen): a rectangle, then an inked pen line across it g
units below its top edge (open, crossing both sides); and the same as a closed inner rectangle
(a frame's moulding). Prints what each gap made: areas, detail areas, the smallest number's
size on screen.
    python3 tools/refine-pattern/parallel.py <work-dir>"""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import run, numbers, photo

work = sys.argv[1]; os.makedirs(work, exist_ok=True)
picture = photo(work)
W, H = 1200, 1600


def lay(name, gestures):
    out = os.path.join(work, name)
    json.dump({"screen": {"width": 1000}, "gestures": gestures}, open(out + '.json', 'w'))
    run('refine', picture, out + '.json', '--out', out, '--blank', '--no-steps')
    r = json.load(open(os.path.join(out, 'refine.json')))
    st, f = numbers(os.path.join(out, 'template.pbnt'), os.path.join(out, 'st'))
    last = r['steps'][-1]
    return dict(regions=r['regions'], detail=st['detailRegions'], split=last['regionsSplit'], tooSmall=last['tooSmall'],
                toast=last.get('toast'), smallestFontPt=round(min(f) * 1000 / W, 2))


x0, x1, y0, y1 = 0.2, 0.8, 0.2, 0.8
rect = {"tool": "shape", "shape": "rectangle", "from": [x0, y0], "to": [x1, y1]}
for g in [2, 3, 4, 5, 6, 8, 10, 14]:
    y = y0 + g / H
    pen = {"tool": "pen", "inked": True, "points": [[x0 - 0.01 + i * (x1 - x0 + 0.02) / 60, y] for i in range(61)]}
    a = lay(f'par-open-{g}', [rect, pen])
    gx, gy = g / W, g / H
    inner = {"tool": "shape", "shape": "rectangle", "from": [x0 + gx, y0 + gy], "to": [x1 - gx, y1 - gy]}
    b = lay(f'par-rect-{g}', [rect, inner])
    print(f'gap {g:>2}: open line {a}\n         inner rect {b}')
