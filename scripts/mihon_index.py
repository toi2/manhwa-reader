#!/usr/bin/env python3
"""List the sites inside a Mihon/Tachiyomi index.min.json.

Android extensions cannot run on iPhone. This shows which sites a repository covers.

  python3 scripts/mihon_index.py <address or file> [--lang en] [--csv out.csv]
"""
import argparse
import csv
import json
import sys
import urllib.request

p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
p.add_argument("index", help="web address or file path of index.min.json")
p.add_argument("--lang", help="only this language, such as en or ko")
p.add_argument("--csv", help="save the list as a spreadsheet file")
p.add_argument("--nsfw", action="store_true", help="include 18+ sources")
a = p.parse_args()

if a.index.startswith(("http://", "https://")):
    req = urllib.request.Request(a.index, headers={"User-Agent": "ManhwaReader"})
    raw = urllib.request.urlopen(req, timeout=30).read()
else:
    with open(a.index, "rb") as f:
        raw = f.read()

rows = []
for ext in json.loads(raw):
    if ext.get("nsfw") and not a.nsfw:
        continue
    for s in ext.get("sources") or [{}]:
        lang = s.get("lang", ext.get("lang", ""))
        if a.lang and lang not in (a.lang, "all"):
            continue
        rows.append((s.get("name", ext["name"]), lang, ext.get("version", ""), s.get("baseUrl", "")))
rows.sort(key=lambda r: r[0].lower())

out = open(a.csv, "w", newline="") if a.csv else sys.stdout
writer = csv.writer(out)
writer.writerow(["name", "language", "version", "website"])
writer.writerows(rows)
print(f"{len(rows)} sources", file=sys.stderr)
