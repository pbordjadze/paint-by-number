#!/usr/bin/env python3
"""A pen line across a rectangle on a Blank start of make_photo.py's picture (1200 × 1600
canvas, 1000-pt screen) ending `short` screen points before the far side, at zooms 1 and 4,
Snap on and off: does it close the shape?
    python3 tools/refine-pattern/loose.py <work-dir>"""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import run, photo

work = sys.argv[1]; os.makedirs(work, exist_ok=True)
picture = photo(work)
rect = {"tool": "shape", "shape": "rectangle", "from": [0.2, 0.2], "to": [0.8, 0.8]}
for zoom in [1, 4]:
    for short in [3, 8, 12, 20]:
        for snap in [True, False]:
            end = 0.8 - short / (1000 * zoom)
            pen = {"tool": "pen", "inked": True, "zoom": zoom, "points": [[0.19 + i * (end - 0.19) / 60, 0.5] for i in range(61)]}
            if not snap: pen["snap"] = False
            out = os.path.join(work, f'loose-{zoom}-{short}-{int(snap)}')
            json.dump({"screen": {"width": 1000}, "gestures": [rect, pen]}, open(out + '.json', 'w'))
            run('refine', picture, out + '.json', '--out', out, '--blank', '--no-steps')
            s = json.load(open(os.path.join(out, 'refine.json')))['steps'][-1]
            print(f'zoom {zoom} short {short:>2}pt ({short * 1.2 / zoom:5.1f} canvas u) snap {snap!s:5}: '
                  f'split {s["regionsSplit"]} strokes {s["strokes"]} toast {s.get("toast")}')
