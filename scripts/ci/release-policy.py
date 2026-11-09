#!/usr/bin/env python3
"""Select release identity from a trusted branch, never from user-provided branding."""
import argparse
import json
import plistlib
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from versioning import resolve_version


def release_metadata(branch, revision, build, info):
    channels = {"main": ("public", "Broccoli"), "beta": ("beta", "Broccoli Beta"),
                "dev": ("dev", "Broccoli Dev")}
    if branch not in channels:
        raise ValueError("Releases are restricted to main, beta, and dev.")
    if not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError("An exact source commit is required.")
    if not re.fullmatch(r"[1-9][0-9]*", str(build)):
        raise ValueError("Build number must be a positive integer.")
    version = info["CFBundleShortVersionString"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Base app version must have three numeric components.")
    channel, name = channels[branch]
    display_version = version + (f"-{channel}" if channel != "public" else "")
    return dict(branch=branch, channel=channel, app_name=name, revision=revision,
                version=version, display_version=display_version, build=str(build),
                tag=f"v{display_version}-build{build}",
                draft=branch == "main")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("branch")
    parser.add_argument("revision")
    parser.add_argument("build")
    parser.add_argument("--info", default="Support/Info.plist")
    args = parser.parse_args()
    with Path(args.info).open("rb") as stream:
        info = plistlib.load(stream)
    info["CFBundleShortVersionString"] = resolve_version(Path.cwd(), args.branch, args.revision)["version"]
    print(json.dumps(release_metadata(args.branch, args.revision, args.build, info), indent=2))
