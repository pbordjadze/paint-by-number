#!/usr/bin/env python3
"""Compares two `editor-bench run` outputs (or `trail --steps` ones, each as a directory's
steps.csv) before and after a change, edit by edit.

    tools/editor-bench/compare.py <before-dir> <after-dir> [--by edits|drawn] [--bucket N] [--with-paint]

Says how many of the edits both laid left the same template (kind, verdict and hash alike, and
the editor's outcome where both wrote it) and
where the first difference is, then the milliseconds of `EditTrail.add` per bucket of edits (or
of pen lines made so far, `--by drawn`): mean, 90th percentile and largest, before and after;
with `--with-paint`, of `TemplateEditor.painted` and `add` together (a `run`'s whole cost of a line).
A run stopped early is compared as far as both went.
"""
import argparse
import csv
import statistics
import sys


def rows(directory):
    with open(f"{directory}/steps.csv", newline="") as f:
        return list(csv.DictReader(f))


def summary(values):
    if not values:
        return "         -        -        -"
    v = sorted(values)
    return f"{statistics.mean(v):9.0f}{v[min(len(v) - 1, int(len(v) * 0.9))]:9.0f}{v[-1]:9.0f}"


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("before")
    parser.add_argument("after")
    parser.add_argument("--by", choices=["edits", "drawn"], default="edits")
    parser.add_argument("--bucket", type=int, default=100)
    parser.add_argument("--with-paint", action="store_true")
    args = parser.parse_args()
    before, after = rows(args.before), rows(args.after)
    both = min(len(before), len(after))
    # The editor's outcome too, where both runs wrote it (`trail --steps`).
    key = ("kind", "verdict", "hash") + (("outcome",) if before and after and "outcome" in before[0] and "outcome" in after[0] else ())
    same = sum(1 for b, a in zip(before, after) if all(b[k] == a[k] for k in key))
    print(f"{len(before)} edits before, {len(after)} after: {same} of {both} identical ({', '.join(key)})")
    first = next((i for i, (b, a) in enumerate(zip(before, after)) if any(b[k] != a[k] for k in key)), None)
    if first is not None:
        print(f"  first difference at edit {first}")

    def bucket(r, i):
        return (int(r["drawn"]) if args.by == "drawn" else i) // args.bucket

    groups = {}
    for side, rs in (("before", before), ("after", after)):
        for i, r in enumerate(rs):
            ms = float(r["addMs"]) + (float(r.get("paintMs") or 0) if args.with_paint else 0)
            groups.setdefault(bucket(r, i), {"before": [], "after": []})[side].append(ms)
    label = "pen lines" if args.by == "drawn" else "edits"
    print(f"  {label:>11}    before: mean      p90      max    after: mean      p90      max")
    for k in sorted(groups):
        g = groups[k]
        print(f"  {k * args.bucket:5}-{(k + 1) * args.bucket - 1:<5}  {summary(g['before'])}          {summary(g['after'])}")
    for side, rs in (("before", before), ("after", after)):
        print(f"  {side}: add {sum(float(r['addMs']) for r in rs) / 1000:.1f} s over {len(rs)} edits")
        if args.with_paint:
            print(f"  {side}: painted {sum(float(r.get('paintMs') or 0) for r in rs) / 1000:.1f} s over {len(rs)} edits")
    return 0 if first is None else 1


if __name__ == "__main__":
    sys.exit(main())
