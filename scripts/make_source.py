#!/usr/bin/env python3
"""Write the source.json that SideStore reads to offer app updates."""
import argparse
import datetime
import json
import os

p = argparse.ArgumentParser()
p.add_argument("--ipa", required=True)
p.add_argument("--version", required=True)
p.add_argument("--repo", required=True, help="owner/name on GitHub")
p.add_argument("--out", required=True)
a = p.parse_args()

base = f"https://github.com/{a.repo}"
icon = f"https://raw.githubusercontent.com/{a.repo}/main/ManhwaReader/Assets.xcassets/AppIcon.appiconset/icon.png"
bundle_id = "com.toi2.manhwareader"
now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

source = {
    "name": "Manhwa Reader",
    "identifier": "com.toi2.manhwareader.source",
    "iconURL": icon,
    "website": base,
    "apps": [{
        "name": "Manhwa Reader",
        "bundleIdentifier": bundle_id,
        "developerName": a.repo.split("/")[0],
        "subtitle": "Ad-free manhwa and manga reader",
        "localizedDescription": "A native, ad-free manhwa and manga reader inspired by Mihon.",
        "iconURL": icon,
        "tintColor": "2E6BE6",
        "versions": [{
            "version": a.version,
            "date": now,
            "localizedDescription": f"Build {a.version}",
            "downloadURL": f"{base}/releases/download/v{a.version}/{os.path.basename(a.ipa)}",
            "size": os.path.getsize(a.ipa),
            "minOSVersion": "17.0",
        }],
        "appPermissions": {
            "entitlements": [],
            "privacy": {
                "NSFaceIDUsageDescription": "Unlock the app with Face ID when App Lock is on.",
            },
        },
    }],
    "news": [],
}
with open(a.out, "w") as f:
    json.dump(source, f, indent=2)
