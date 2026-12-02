#!/usr/bin/env python3
"""Summarizes a `pbn refine --no-steps` run: verdicts and toasts, per-gesture time by tool and
position, paints added, and the final areas, detail areas and numbers' sizes on screen (font
size × screen width / canvas width, at fit: under 6.5 pt the canvas hides a number, 6.5 to 8.5
it fades). Prints a last line of JSON with the headline numbers (replay.py reads it).
    python3 tools/refine-pattern/analyze.py <refine-out-dir> [--screen-width 1000]"""
import argparse, collections, json, os, statistics, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import numbers

a = argparse.ArgumentParser()
a.add_argument('dir'); a.add_argument('--screen-width', type=float, default=1000)
o = a.parse_args()
r = json.load(open(os.path.join(o.dir, 'refine.json'))); s = r['steps']
print('final regions', r['regions'], 'palette', r['palette'], 'valid', r['valid'])
c = collections.Counter((x['tool'], x['verdict'], x.get('toast') or x.get('declined')) for x in s)
for k, v in c.most_common(25): print(' ', v, k)
for tool in sorted(set(x['tool'] for x in s)):
    xs = [x for x in s if x['tool'] == tool]; n = len(xs)
    for lo, hi in [(0, max(1, n // 10)), (n // 2 - n // 20, n // 2 + n // 20 + 1), (n - max(1, n // 10), n)]:
        seg = [x['milliseconds'] for x in xs[lo:hi]] or [0]
        print(f'  {tool} gestures {lo}-{hi}: median {statistics.median(seg):.0f} ms, max {max(seg):.0f} ms')
toasts = sum(1 for x in s if (x.get('toast') or '').startswith('That shape is too small'))
print('paintsAdded', sum(x['paintsAdded'] for x in s), 'regionsSplit', sum(x['regionsSplit'] for x in s),
      'gestures with a "too small" toast', toasts)
st, sizes = numbers(os.path.join(o.dir, 'template.pbnt'), os.path.join(o.dir, 'stats'))
on = sorted(f * o.screen_width / r['width'] for f in sizes)
hidden = sum(v < 6.5 for v in on)
print(f"regions {st['regions']} detailRegions {st['detailRegions']} ({100 * st['detailRegions'] / st['regions']:.0f}%) "
      f"strokes {st['strokes']} palette {st['palette']}")
print(f'numbers {len(on)}; on a {o.screen_width:.0f}-pt-wide fit: <6.5pt (hidden) {hidden} ({100 * hidden / max(1, len(on)):.0f}%), '
      f'6.5-8.5 (faded) {sum(6.5 <= v < 8.5 for v in on)}, >=8.5 {sum(v >= 8.5 for v in on)}; at 4x zoom hidden {sum(v * 4 < 6.5 for v in on)}')
print(json.dumps(dict(regions=st['regions'], detail=st['detailRegions'], palette=st['palette'], numbers=len(on), hidden=hidden,
                      paintsAdded=sum(x['paintsAdded'] for x in s), tooSmallToasts=toasts)))
