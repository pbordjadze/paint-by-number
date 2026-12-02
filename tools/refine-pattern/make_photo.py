#!/usr/bin/env python3
"""A synthetic old painting for parallel.py and loose.py to draw on: a framed panel with a cream,
softly shaded background, a red robe with shading, and a gilt moulding frame (bands shaded
across). Needs Pillow.
    python3 tools/refine-pattern/make_photo.py out.ppm"""
import sys, math
from PIL import Image
W, H = 900, 1200
im = Image.new('RGB', (W, H))
px = im.load()
for y in range(H):
    for x in range(W):
        # frame: distance from outside edge
        d = min(x, y, W-1-x, H-1-y)
        if d < 90:
            band = d // 15
            t = (d % 15) / 15
            base = [(150,110,50),(190,150,70),(120,85,35),(200,165,90),(140,100,45),(175,135,60)][band]
            s = 0.85 + 0.3*math.sin(t*math.pi)
            c = tuple(min(255,int(v*s)) for v in base)
        else:
            # cream background, vignette
            r = math.hypot((x-W/2)/W, (y-H/2)/H)
            k = 1 - 0.35*r
            c = (int(235*k), int(222*k), int(190*k))
            # robe ellipse
            ex, ey = (x-450)/220, (y-750)/300
            if ex*ex+ey*ey < 1:
                sh = 0.55 + 0.45*(0.5+0.5*math.sin(x/37.0)*math.cos(y/53.0))
                c = (int(200*sh), int(45*sh), int(30*sh))
        px[x, y] = c
im.save(sys.argv[1])
