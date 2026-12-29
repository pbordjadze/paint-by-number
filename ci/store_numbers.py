#!/usr/bin/env python3
"""Copies Apple's App Store analytics for Paint by Moonlight into a folder, and sums each week.

    ASC_KEY_ID=… ASC_ISSUER_ID=… ASC_KEY_P8=… python3 ci/store_numbers.py <out>

Apple's Analytics Reports API (painting-company row 388) makes reports only for an app that has
an ongoing report request, starting a day or two after the request. The first run makes that
request (it needs a key with the Admin role; any key that reads analytics can download), and
every run after it downloads what is new:

- `<out>/analytics/<report>/<granularity>/<date>-<instance>-<n>.tsv`: each report instance's files as Apple
  wrote them (tab-separated), for the categories in CATEGORIES: the store's impressions and
  product page views by source, downloads by kind, purchases and proceeds, sessions, installs
  and deletions. An instance already saved is left alone, so a second run adds only new ones.
- `<out>/weekly/<week>.md`: the WEEKLY instances' numbers summed by their main dimension
  (Event, Download Type, …), rewritten each run from the saved files.

Apple drops rows under its privacy threshold, so small counts can be missing: the raw files are
what Apple gave. Run every Monday by `.github/workflows/store-numbers.yml`, which commits the
folder to the private feedback repository's `numbers/`. Nothing of the numbers is printed (this
repository's logs are public): only how many files were saved. Needs `cryptography`; the client
is ci/testflight_testers.py's.
"""

import argparse
import collections
import csv
import gzip
import io
import os
import re
import sys
import urllib.request
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from testflight_testers import APIError, Client, find_app, private_key  # noqa: E402

CATEGORIES = ["APP_STORE_ENGAGEMENT", "APP_STORE_COMMERCE", "APP_USAGE"]
GRANULARITIES = ["DAILY", "WEEKLY", "MONTHLY"]
# The columns a week's summary groups by, the first a report has; and the ones it sums.
DIMENSIONS = ["Event", "Download Type", "Purchase Type", "Source Type", "Page Type"]
SUMMED = re.compile(r"\bcounts?\b|sessions|proceeds|purchases|devices|downloads|installations|deletions", re.I)


def pages(client, path, query=None):
    while path:
        page = client.call("GET", path, query=query)
        yield from page.get("data", [])
        nxt = page.get("links", {}).get("next")
        path, query = (nxt.removeprefix("https://api.appstoreconnect.apple.com/v1"), None) if nxt else (None, None)


def ensure_request(client, app_id):
    """The app's ongoing report request, made the first time. Returns (id, made_now)."""
    for request in pages(client, f"/apps/{app_id}/analyticsReportRequests",
                         {"filter[accessType]": "ONGOING"}):
        if not request["attributes"].get("stoppedDueToInactivity"):
            return request["id"], False
        # Apple stops a request nobody downloaded from for a while; an app has one ONGOING request.
        client.call("DELETE", f"/analyticsReportRequests/{request['id']}")
    body = {"data": {"type": "analyticsReportRequests", "attributes": {"accessType": "ONGOING"},
                     "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}}
    return client.call("POST", "/analyticsReportRequests", body=body)["data"]["id"], True


def slug(name):
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")


def download(client, request_id, out):
    saved = 0
    for category in CATEGORIES:
        for report in pages(client, f"/analyticsReportRequests/{request_id}/reports",
                            {"filter[category]": category}):
            name = slug(report["attributes"]["name"])
            for granularity in GRANULARITIES:
                folder = out / "analytics" / name / granularity.lower()
                for instance in pages(client, f"/analyticsReports/{report['id']}/instances",
                                      {"filter[granularity]": granularity}):
                    date = instance["attributes"].get("processingDate") or "undated"
                    stem = f"{date}-{instance['id'][:8]}"
                    if list(folder.glob(f"{stem}-*.tsv")):
                        continue
                    segments = list(pages(client, f"/analyticsReportInstances/{instance['id']}/segments"))
                    texts = []
                    for segment in segments:
                        # A presigned URL: no Authorization header, and it never goes to the log.
                        with urllib.request.urlopen(segment["attributes"]["url"], timeout=120) as r:
                            raw = r.read()
                        texts.append(gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw)
                    # Written only once every segment came, so a failed instance is tried again.
                    folder.mkdir(parents=True, exist_ok=True)
                    for n, text in enumerate(texts, 1):
                        (folder / f"{stem}-{n}.tsv").write_bytes(text)
                        saved += 1
    return saved


def number(text):
    try:
        return float(text.replace(",", "")) if text.strip() else 0.0
    except ValueError:
        return None


def summarize(out):
    """weekly/<date>.md for each WEEKLY date saved: every report's sums by its main dimension."""
    weeks = collections.defaultdict(list)
    for path in sorted((out / "analytics").glob("*/weekly/*.tsv")):
        weeks[path.name[:10]].append(path)
    for week, paths in weeks.items():
        lines = [f"# App Store numbers, week of {week}", "",
                 "Sums of Apple's weekly analytics reports (ci/store_numbers.py). Apple leaves out "
                 "rows under its privacy threshold, so small numbers may be missing.", ""]
        by_report = collections.defaultdict(list)
        for path in paths:
            by_report[path.parent.parent.name].append(path)
        for report, files in sorted(by_report.items()):
            rows = []
            for path in files:
                rows += list(csv.DictReader(io.StringIO(path.read_text(errors="replace")), delimiter="\t"))
            if not rows:
                continue
            columns = list(rows[0].keys())
            dimension = next((d for d in DIMENSIONS if d in columns), None)
            summed = [c for c in columns if c and SUMMED.search(c) and c != dimension
                      and any(number(row.get(c) or "") is not None for row in rows)]
            totals = collections.defaultdict(lambda: collections.defaultdict(float))
            for row in rows:
                key = (row.get(dimension) or "") if dimension else "all"
                for column in summed:
                    value = number(row.get(column) or "")
                    if value is not None:
                        totals[key][column] += value
            lines += [f"## {report}", "", f"| {dimension or ''} | " + " | ".join(summed) + " |",
                      "|---" * (len(summed) + 1) + "|"]
            for key in sorted(totals):
                lines.append(f"| {key} | " + " | ".join(f"{totals[key][c]:g}" for c in summed) + " |")
            lines.append("")
        (out / "weekly").mkdir(parents=True, exist_ok=True)
        (out / "weekly" / f"{week}.md").write_text("\n".join(lines))
    return len(weeks)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    client = Client(private_key())
    app_id = find_app(client)["id"]
    try:
        request_id, made = ensure_request(client, app_id)
    except APIError as error:
        sys.exit(f"Could not make the report request (making one needs a key with the Admin role): {error}")
    if made:
        print("Made the ongoing analytics report request; Apple's first reports come in a day or two.")
    saved = download(client, request_id, args.out)
    weeks = summarize(args.out)
    print(f"Saved {saved} new report files; {weeks} weekly summaries.")


if __name__ == "__main__":
    main()
