"""Generate the release's AltStore source from the exact IPA being uploaded."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import plistlib
from urllib.parse import quote
import zipfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("tag")
    args = parser.parse_args()
    with zipfile.ZipFile(args.ipa) as archive:
        info = plistlib.loads(archive.read("Payload/SayoSign.app/Info.plist"))

    version = info["CFBundleShortVersionString"]
    if args.tag != "v" + version:
        parser.error(f"Expected tag v{version} for this IPA, got {args.tag}")

    repo = "https://github.com/DeraDream/SayoSign"
    icon = "https://raw.githubusercontent.com/DeraDream/SayoSign/main/docs/assets/icon.png"
    date = datetime.now(timezone.utc).date().isoformat()
    url = f"{repo}/releases/download/{quote(args.tag, safe='')}/{quote(args.ipa.name)}"
    size = args.ipa.stat().st_size
    source = {
        "name": "SayoSign · DeraDream",
        "identifier": "io.github.deradream.sayosign.source",
        "subtitle": "SayoSign for iOS",
        "description": "DeraDream’s independent fork of SayoSign by murk (Asuka4scape-team/SayoSign).",
        "iconURL": icon,
        "website": repo,
        "tintColor": "#F0566E",
        "apps": [{
            "name": info["CFBundleDisplayName"],
            "bundleIdentifier": info["CFBundleIdentifier"],
            "developerName": "DeraDream · Original by murk",
            "subtitle": "On-device IPA signing and installation",
            "localizedDescription": "Sign and manage IPA files on your iPhone with preflight checks, storage management and installation diagnostics.",
            "iconURL": icon,
            "tintColor": "#F0566E",
            "category": "utilities",
            "versions": [{
                "version": version,
                "buildVersion": info["CFBundleVersion"],
                "date": date,
                "downloadURL": url,
                "size": size,
                "minOSVersion": info["MinimumOSVersion"],
            }],
            "appPermissions": {
                "entitlements": [],
                "privacy": {k: v for k, v in info.items() if k.endswith("UsageDescription")},
            },
            "version": version,
            "versionDate": date,
            "downloadURL": url,
            "size": size,
        }],
        "news": [],
    }
    print(json.dumps(source, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
