#!/usr/bin/env python3
"""For the paints a run appended (numbers past the base's count), each one's distance to the
nearest earlier paint: how many sit within the draw path's tolerance
(`TemplateEditor.paintTolerance`, 0.02 to 0.06) of one already there.
    python3 tools/refine-pattern/added_paints.py <template.pbnt> <base paint count>"""
import math, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import paints

cols = paints(sys.argv[1]); n0 = int(sys.argv[2])
ds = [min(math.dist(cols[i], cols[j]) for j in range(i)) for i in range(n0, len(cols))]
print(f'added {len(ds)}; nearest earlier paint <0.03: {sum(d < 0.03 for d in ds)}, <0.04: {sum(d < 0.04 for d in ds)}, '
      f'<0.06: {sum(d < 0.06 for d in ds)}; sorted {sorted(round(d, 3) for d in ds)}')
