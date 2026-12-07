#!/usr/bin/env python3
import sys
import xml.etree.ElementTree as ET


def main() -> int:
    if len(sys.argv) != 5:
        raise SystemExit("usage: verify-appcast.py APPCAST VERSION BUILD ASSET_URL")

    appcast_path, version, build, asset_url = sys.argv[1:]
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

    print(signature)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
