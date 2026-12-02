#!/usr/bin/env python3
"""Palette separation of a template: its paints' nearest-neighbour ΔE (OKLab) statistics.
    python3 tools/refine-pattern/palette_stats.py template.pbnt [...]"""
import math, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import paints


def stats(path):
    cols = paints(path)
    nn = [min((math.dist(a, b) for j, b in enumerate(cols) if j != i), default=0) for i, a in enumerate(cols)]
    s = sorted(nn); n = len(s)
    adj = [math.dist(cols[i], cols[i + 1]) for i in range(n - 1)]
    return dict(paints=n, minNN=round(s[0], 4) if n else None, medianNN=round(s[n // 2], 4) if n else None,
                nn_lt_0_03=sum(v < 0.03 for v in nn), nn_lt_0_04=sum(v < 0.04 for v in nn),
                adjacentNumbers_lt_0_04=sum(v < 0.04 for v in adj))


if __name__ == '__main__':
    for p in sys.argv[1:]:
        print(p, stats(p))
