#!/usr/bin/env python3
"""A tester's tracing pattern as a script for `pbn refine` (Refine's audit, batch 6): hand-drawn
(jittered) pen lines, inked (Color from Photo off, the default), tracing a framed picture: a
moulded frame of N parallel rectangles drawn side by side as separate strokes with mitre
diagonals, then many short strokes inside whose ends land near (not on) other lines, then F
fills (Make Cell) and B Bucket taps at random points. Normalized coordinates. replay.py runs it.
    python3 tools/refine-pattern/make_gestures.py out.json --frames 8 --gap 0.006 --strokes 300
      [--fills 0] [--buckets 0] [--seed 1] [--zoom 2] [--snap on|off] [--pencolors]"""
import json, random, math, argparse
a = argparse.ArgumentParser()
a.add_argument('out'); a.add_argument('--frames', type=int, default=8); a.add_argument('--gap', type=float, default=0.006)
a.add_argument('--strokes', type=int, default=300); a.add_argument('--fills', type=int, default=0)
a.add_argument('--seed', type=int, default=1); a.add_argument('--zoom', type=float, default=2)
a.add_argument('--snap', default='on'); a.add_argument('--pencolors', action='store_true')
a.add_argument('--buckets', type=int, default=0)
o = a.parse_args(); R = random.Random(o.seed)
G = []
def jit(p, s=0.0008): return [min(max(p[0] + R.gauss(0, s), 0), 1), min(max(p[1] + R.gauss(0, s), 0), 1)]
def line(p, q, n=None, zoom=1.0):
    n = n or max(4, int(math.dist(p, q) / 0.004))
    pts = [jit([p[0] + (q[0]-p[0])*i/n, p[1] + (q[1]-p[1])*i/n]) for i in range(n+1)]
    g = {"tool": "pen", "points": pts, "zoom": zoom}
    if not o.pencolors: g["inked"] = True
    if o.snap == 'off': g["snap"] = False
    G.append(g)
m0 = 0.02
for k in range(o.frames):
    d = m0 + k*o.gap
    c = [(d, d), (1-d, d), (1-d, 1-d), (d, 1-d)]
    for i in range(4):
        # hand-drawn: each side stops a little short or runs a little past the corner
        p, q = c[i], c[(i+1) % 4]
        ex = R.uniform(-0.004, 0.003)
        dx, dy = q[0]-p[0], q[1]-p[1]; L = math.hypot(dx, dy); ux, uy = dx/L, dy/L
        line((p[0]-ux*ex, p[1]-uy*ex), (q[0]+ux*ex, q[1]+uy*ex))
# mitres
dmax = m0 + (o.frames-1)*o.gap
for (x, y, sx, sy) in [(0, 0, 1, 1), (1, 0, -1, 1), (1, 1, -1, -1), (0, 1, 1, -1)]:
    line((x + sx*(m0-0.004), y + sy*(m0-0.004)), (x + sx*(dmax+0.004), y + sy*(dmax+0.004)), n=8, zoom=3)
inner = dmax + 0.01
ends = []
for s in range(o.strokes):
    # a short wiggly stroke, starting near an earlier end or anywhere inside
    if ends and R.random() < 0.7:
        e = R.choice(ends); p = [e[0] + R.uniform(-0.006, 0.006), e[1] + R.uniform(-0.006, 0.006)]
    else:
        p = [R.uniform(inner, 1-inner), R.uniform(inner, 1-inner)]
    ang = R.uniform(0, 2*math.pi); L = R.uniform(0.02, 0.12); n = max(5, int(L / 0.003))
    pts = []; cur = list(p)
    for i in range(n+1):
        pts.append(jit(cur, 0.0004))
        ang += R.gauss(0, 0.12); cur[0] += math.cos(ang)*L/n; cur[1] += math.sin(ang)*L/n
        cur = [min(max(cur[0], inner), 1-inner), min(max(cur[1], inner), 1-inner)]
    g = {"tool": "pen", "points": pts, "zoom": o.zoom}
    if not o.pencolors: g["inked"] = True
    if o.snap == 'off': g["snap"] = False
    G.append(g); ends += [pts[0], pts[-1]]
for f in range(o.fills):
    G.append({"tool": "fill", "at": [R.uniform(0.01, 0.99), R.uniform(0.01, 0.99)]})
for f in range(o.buckets):
    G.append({"tool": "bucket", "at": [R.uniform(0.01, 0.99), R.uniform(0.01, 0.99)]})
json.dump({"screen": {"width": 1000}, "gestures": G}, open(o.out, 'w'))
print(len(G), 'gestures')
