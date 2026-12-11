#!/usr/bin/env python3
import argparse
import xml.etree.ElementTree as ET


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate a generated Sparkle release entry.")
    parser.add_argument("appcast")
    parser.add_argument("version")
    parser.add_argument("build")
    parser.add_argument("asset_url")
    parser.add_argument("--require-critical", action="store_true")
    args = parser.parse_args()
    appcast_path, version, build, asset_url = args.appcast, args.version, args.build, args.asset_url
    namespace = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}
    root = ET.parse(appcast_path).getroot()
    matches = [
        item for item in root.findall("./channel/item")
        if item.findtext("sparkle:shortVersionString", namespaces=namespace) == version
        and item.findtext("sparkle:version", namespaces=namespace) == build
    ]
    if len(matches) != 1:
        raise SystemExit(f"appcast must contain exactly one entry for version {version} build {build}")

    enclosure = matches[0].find("enclosure")
    if enclosure is None or enclosure.get("url") != asset_url:
        raise SystemExit("appcast archive URL does not match the release asset")
    signature = enclosure.get(f"{{{namespace['sparkle']}}}edSignature")
    length = enclosure.get("length")
    if not signature or not length or int(length) <= 0:
        raise SystemExit("appcast archive signature or length is missing")
    if matches[0].find("sparkle:releaseNotesLink", namespace) is None:
        raise SystemExit("appcast release notes link is missing")
    if args.require_critical:
        critical = matches[0].find("sparkle:criticalUpdate", namespace)
        if critical is None or critical.get(f"{{{namespace['sparkle']}}}version"):
            raise SystemExit("appcast entry must be critical for all previous versions")

    print(signature)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
