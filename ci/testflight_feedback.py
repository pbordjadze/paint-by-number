#!/usr/bin/env python3
"""Copies TestFlight's beta feedback (screenshots with a comment, and crashes) into a folder.

    ASC_KEY_ID=… ASC_ISSUER_ID=… ASC_KEY_P8=… python3 ci/testflight_feedback.py <out> [--others <dir>] [--days 14]

What testers send from the TestFlight app (a screenshot's Share Beta Feedback, or a crash's) lands
in App Store Connect, not in the feedback relay. This writes each submission of the last `--days`
days to `<out>/<YYYY-MM-DD>/testflight-<id>/` (beside the relay's reports): `submission.json` (Apple's record, as it came), `feedback.md`
(the comment, device, build and time) and the screenshots (`screenshot-<n>.jpg`), or for a crash
`crash.txt` (its log). A submission already there is left alone, so a second run adds only new
ones; a submission that fails (a crash whose log isn't ready, a screenshot that won't
download) is tried again next run, and the run exits 1 so it is seen. Run by `.github/workflows/testflight-feedback.yml`, which commits them to the private
feedback repository's `reports/` every hour: the comments and pictures are testers' own, so nothing of them is printed
here (the repository's logs are public), only counts. Needs `cryptography`; the client is
ci/testflight_testers.py's.

With `--others`, every other app the key sees is fetched too, found by asking App Store Connect, so
a new app needs no change here: each to `<dir>/<app>/<YYYY-MM-DD>/testflight-<id>/`, `<app>` the
last part of its bundle id. They are counted together, never named, since the logs are public.
"""

import argparse
import datetime
import json
import os
import re
import sys
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from testflight_testers import APIError, BUNDLE_ID, Client, find_app, private_key, summarize  # noqa: E402

KINDS = {
    "betaFeedbackScreenshotSubmissions": "screenshot",
    "betaFeedbackCrashSubmissions": "crash",
}


def created(item):
    """When the submission was made, in UTC (Apple's dates carry their own offset)."""
    text = item["attributes"].get("createdDate") or ""
    try:
        return datetime.datetime.fromisoformat(text.replace("Z", "+00:00")).astimezone(datetime.timezone.utc)
    except ValueError:
        return None


def submissions(client, app_id, kind, since):
    """(submission, its build's CFBundleVersion or ""), newest first."""
    path = f"/apps/{app_id}/{kind}"
    query = {"limit": "50", "sort": "-createdDate", "include": "build"}
    while path:
        page = client.call("GET", path, query=query)
        builds = {b["id"]: b.get("attributes") or {} for b in page.get("included", []) if b.get("type") == "builds"}
        for item in page.get("data", []):
            when = created(item)
            if when and when < since:
                return
            build = ((item.get("relationships") or {}).get("build") or {}).get("data") or {}
            yield item, builds.get(build.get("id"), {}).get("version") or ""
        path, query = following(page)


def eastern(when):
    """`when` as Paul reads times: Eastern, labelled ET."""
    if when is None:
        return "?"
    from zoneinfo import ZoneInfo
    local = when.astimezone(ZoneInfo("America/New_York"))
    return local.strftime("%B %-d, %-I:%M %p ET")


def other_apps(client):
    """(app, folder name) for every app but this one."""
    found, path, query = [], "/apps", {"limit": "200", "fields[apps]": "bundleId,name"}
    while path:
        page = client.call("GET", path, query=query)
        for app in page.get("data", []):
            bundle = app["attributes"].get("bundleId") or ""
            if bundle != BUNDLE_ID:
                # The name is a folder and a GitHub label: letters, digits and hyphens only.
                slug = re.sub(r"[^a-z0-9-]", "", bundle.rsplit(".", 1)[-1].lower())
                found.append((app, slug or "app-" + app["id"]))
        path, query = following(page)
    # Two bundle ids may end alike: then each keeps its own id in the name.
    slugs = [slug for _, slug in found]
    return [(app, slug if slugs.count(slug) == 1 else f"{slug}-{app['id']}") for app, slug in found]


def following(page):
    nxt = page.get("links", {}).get("next")
    return (nxt.removeprefix("https://api.appstoreconnect.apple.com/v1"), None) if nxt else (None, None)


def markdown(kind, item, version, app_name=""):
    a = item["attributes"]
    # The first line, without its "# ", is the report's issue title too (the workflow's Issues step).
    prefix = f"{app_name}: " if app_name else ""
    lines = [f"# {prefix}TestFlight {kind} feedback, {eastern(created(item))} ({version or '?'})", ""]
    lines.append(f"{a.get('createdDate', '?')}, build {version or '?'} "
                 f"on {a.get('deviceModel', '?')} ({a.get('deviceFamily', '')}), {a.get('osVersion', '?')}")
    lines += ["", "## Comment", "", a.get("comment") or "(none)", ""]
    keys = ("appUptimeInMilliseconds", "batteryPercentage", "diskBytesAvailable", "connectionType",
            "screenWidthInPoints", "screenHeightInPoints", "locale", "timeZone", "architecture")
    lines += ["## Device", ""] + [f"- {k}: {a[k]}" for k in keys if a.get(k) is not None] + [""]
    return "\n".join(lines)


def save(client, out, kind, item, version, app_name=""):
    """Writes one submission; returns its folder, or None when it was already there. Anything
    that fails leaves `submission.json` (the done mark) unwritten, so the next run tries again."""
    a = item["attributes"]
    when = created(item)
    # UTC dates, as the relay's folders.
    folder = os.path.join(out, when.strftime("%Y-%m-%d") if when else "unknown", "testflight-" + item["id"])
    if os.path.exists(os.path.join(folder, "submission.json")):
        return None
    os.makedirs(folder, exist_ok=True)
    for n, shot in enumerate(a.get("screenshots") or [], 1):
        with urllib.request.urlopen(shot["url"], timeout=60) as response:
            with open(os.path.join(folder, f"screenshot-{n}.jpg"), "wb") as f:
                f.write(response.read())
    if kind == "crash":
        # Not yet processed: no log, and the next run asks again.
        log = client.call("GET", f"/betaFeedbackCrashSubmissions/{item['id']}/crashLog")
        text = log.get("data", {}).get("attributes", {}).get("logText") or ""
        if not text:
            raise APIError("crash log not ready")
        with open(os.path.join(folder, "crash.txt"), "w") as f:
            f.write(text)
    with open(os.path.join(folder, "feedback.md"), "w") as f:
        f.write(markdown(kind, item, version, app_name))
    with open(os.path.join(folder, "submission.json"), "w") as f:
        json.dump(item, f, indent=2)
    return folder


def fetch(client, app_id, out, since, added, app_name=""):
    """One app's submissions; returns {kind: [found, new, to try again]} and the errors. `added` is
    told each new folder at once: a run cut short still has its list. Every kind of failure is
    caught, so one app's bad answer costs no other app its reports."""
    counts, errors = {}, []

    def say(error):
        # An Apple id or a folder would name another app in the public log: only what went wrong.
        if app_name:
            status = re.search(r": (\d{3}) ", str(error))
            return type(error).__name__ + (" " + status[1] if status else "")
        return str(error) if isinstance(error, (APIError, OSError)) else type(error).__name__

    for path, kind in KINDS.items():
        tally = counts[kind] = [0, 0, 0]
        try:
            for item, version in submissions(client, app_id, path, since):
                tally[0] += 1
                try:
                    folder = save(client, out, kind, item, version, app_name)
                except Exception as error:
                    tally[2] += 1
                    errors.append(f"{kind} {item['id']}: {say(error)}")
                    continue
                if folder:
                    tally[1] += 1
                    added(folder)
        except Exception as error:
            errors.append(f"{kind}: {say(error)}")
    return counts, errors


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out")
    parser.add_argument("--others", help="a folder for every other app's feedback, one folder an app")
    parser.add_argument("--days", type=int, default=14)
    parser.add_argument("--new-list", help="a file to write the folders this run added to, one a line")
    args = parser.parse_args()
    client = Client(private_key())
    since = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=args.days)

    if args.new_list:
        open(args.new_list, "w").close()

    def added(folder):
        if args.new_list:
            with open(args.new_list, "a") as f:
                f.write(folder + "\n")

    def tell(counts, label=""):
        return [f"{label}{kind}: {found} in the last {args.days} days, {new} new, {missed} to try again"
                for kind, (found, new, missed) in counts.items()]

    counts, errors = fetch(client, find_app(client)["id"], args.out, since, added)
    lines = tell(counts)
    if args.others:
        total, apps = {kind: [0, 0, 0] for kind in KINDS.values()}, []
        try:
            apps = other_apps(client)
        except Exception as error:
            errors.append(f"other apps: {type(error).__name__}")
        for app, slug in apps:
            counts, failed = fetch(client, app["id"], os.path.join(args.others, slug), since, added,
                                   app["attributes"].get("name") or slug)
            errors += failed
            for kind, tally in counts.items():
                total[kind] = [a + b for a, b in zip(total[kind], tally)]
        lines += tell(total, f"{len(apps)} other apps, ")
    lines += errors
    print("\n".join(lines))
    summarize(lines)
    # Red, so a lasting failure (an expired key) is seen; what was saved is still committed.
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
