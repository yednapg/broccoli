"""Generate one channel's Sparkle item for an already notarized, signed archive."""
import argparse
import json
from pathlib import Path
import xml.etree.ElementTree as ET

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)


def appcast(metadata, signature, size):
    channel = metadata["channel"]
    if channel not in ("dev", "beta", "public"):
        raise ValueError("Unsupported update channel")
    tag = metadata["tag"]
    display_version = metadata["version"] + (f"-{channel}" if channel != "public" else "")
    if metadata.get("display_version") != display_version or tag != f'v{display_version}-build{metadata["build"]}':
        raise ValueError("Release identity mismatch")
    root = ET.Element("rss", version="2.0")
    feed = ET.SubElement(root, "channel")
    ET.SubElement(feed, "title").text = metadata["app_name"]
    item = ET.SubElement(feed, "item")
    ET.SubElement(item, "title").text = f'{metadata["app_name"]} {display_version}'
    ET.SubElement(item, f"{{{SPARKLE}}}version").text = metadata["build"]
    ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = display_version
    ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = "26.0.0"
    ET.SubElement(item, "enclosure", {
        "url": f"https://github.com/yednapg/broccoli-releases/releases/download/{tag}/{tag}.zip",
        "length": str(size), "type": "application/octet-stream",
        f"{{{SPARKLE}}}edSignature": signature,
    })
    return ET.tostring(root, encoding="utf-8", xml_declaration=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("metadata", type=Path)
    parser.add_argument("archive", type=Path)
    parser.add_argument("signature")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.write_bytes(appcast(json.loads(args.metadata.read_text()),
                                   args.signature, args.archive.stat().st_size))
