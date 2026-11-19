#!/usr/bin/env python3
"""Resolve and check the provisioned identity used by clipboard Keychain access.

Input profiles are plists decoded by `security cms -D`; macOS remains responsible
for validating their Apple signature and enforcing their entitlements at launch.
"""

import argparse
import datetime
import plistlib
import re
import sys
from pathlib import Path


DISABLE_LIBRARY_VALIDATION = "com.apple.security.cs.disable-library-validation"


class ProfileError(ValueError):
    pass


def permits(pattern, value):
    """Provisioning wildcards are terminal stars, not general shell patterns."""
    if not isinstance(pattern, str):
        return False
    if "*" not in pattern:
        return pattern == value
    return pattern.count("*") == 1 and pattern.endswith("*") and value.startswith(pattern[:-1])


def resolve_entitlements(profile, bundle_id, base, now=None):
    now = now or datetime.datetime.now(datetime.timezone.utc)
    if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", bundle_id):
        raise ProfileError("The bundle identifier is invalid.")
    expiration = profile.get("ExpirationDate")
    if not isinstance(expiration, datetime.datetime):
        raise ProfileError("The provisioning profile has no expiration date.")
    if expiration.tzinfo is None:
        expiration = expiration.replace(tzinfo=datetime.timezone.utc)
    if expiration <= now:
        raise ProfileError("The provisioning profile has expired.")
    if not set(profile.get("Platform", [])).intersection({"OSX", "macOS"}):
        raise ProfileError("The provisioning profile does not support macOS.")
    certificates = profile.get("DeveloperCertificates", [])
    if not isinstance(certificates, list) or not certificates or not all(
            isinstance(certificate, bytes) and certificate for certificate in certificates):
        raise ProfileError("The provisioning profile has no valid signing certificates.")

    allowed = profile.get("Entitlements", {})
    if not isinstance(allowed, dict):
        raise ProfileError("The provisioning profile has invalid entitlements.")
    team = allowed.get("com.apple.developer.team-identifier")
    if not isinstance(team, str) or team not in profile.get("TeamIdentifier", []):
        raise ProfileError("The provisioning profile's team identifiers do not agree.")
    permitted_app_id = allowed.get("com.apple.application-identifier")
    prefixes = profile.get("ApplicationIdentifierPrefix", [])
    if not isinstance(prefixes, list) or not prefixes:
        raise ProfileError("The provisioning profile has no application identifier prefix.")
    candidates = [prefix + "." + bundle_id for prefix in prefixes
                  if isinstance(prefix, str) and re.fullmatch(r"[A-Za-z0-9]+", prefix)
                  and permits(permitted_app_id, prefix + "." + bundle_id)]
    if len(candidates) != 1:
        raise ProfileError("The provisioning profile does not uniquely authorize this bundle identifier.")
    app_id = candidates[0]
    groups = allowed.get("keychain-access-groups", [])
    if not isinstance(groups, list) or not any(permits(group, app_id) for group in groups):
        raise ProfileError("The provisioning profile does not authorize the app's private Keychain group.")
    if not isinstance(base, dict):
        raise ProfileError("The base entitlements must be a dictionary.")
    if DISABLE_LIBRARY_VALIDATION in base:
        raise ProfileError("Provisioned builds must use library validation.")
    result = dict(base)
    result.update({
        "com.apple.application-identifier": app_id,
        "com.apple.developer.team-identifier": team,
        "keychain-access-groups": [app_id],
    })
    return result


def verify_identity(profile, bundle_id, signed_entitlements, certificate, team_id):
    if DISABLE_LIBRARY_VALIDATION in signed_entitlements:
        raise ProfileError("Provisioned builds must use library validation.")
    expected = resolve_entitlements(profile, bundle_id, {})
    for key, value in expected.items():
        if signed_entitlements.get(key) != value:
            raise ProfileError("The signed app's " + key + " does not match its provisioning profile.")
    if team_id != expected["com.apple.developer.team-identifier"]:
        raise ProfileError("The signing certificate's Team ID does not match the provisioning profile.")
    if certificate not in profile.get("DeveloperCertificates", []):
        raise ProfileError("The provisioning profile does not authorize the selected signing certificate.")


def verify_development(entitlements, uses_sparkle=False):
    for key in ("com.apple.application-identifier", "com.apple.developer.team-identifier",
                "keychain-access-groups"):
        if key in entitlements:
            raise ProfileError("An ad hoc build must not claim the restricted " + key + " entitlement.")
    if uses_sparkle:
        if entitlements.get(DISABLE_LIBRARY_VALIDATION) is not True:
            raise ProfileError("An ad hoc build with Sparkle needs the local library validation exception.")
    elif DISABLE_LIBRARY_VALIDATION in entitlements:
        raise ProfileError("The local library validation exception requires Sparkle.")


def read_plist(path):
    with Path(path).open("rb") as stream:
        return plistlib.load(stream)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subcommands = parser.add_subparsers(dest="command", required=True)
    prepare = subcommands.add_parser("prepare")
    prepare.add_argument("--base-entitlements", required=True)
    prepare.add_argument("--output", required=True)
    verify = subcommands.add_parser("verify")
    verify.add_argument("--entitlements", required=True)
    verify.add_argument("--certificate", required=True)
    verify.add_argument("--team-id", required=True)
    development = subcommands.add_parser("verify-development")
    development.add_argument("--entitlements", required=True)
    development.add_argument("--uses-sparkle", action="store_true")
    for command in (prepare, verify):
        command.add_argument("--profile", required=True)
        command.add_argument("--bundle-id", required=True)
    args = parser.parse_args()
    try:
        if args.command == "verify-development":
            verify_development(read_plist(args.entitlements), uses_sparkle=args.uses_sparkle)
        elif args.command == "prepare":
            profile = read_plist(args.profile)
            entitlements = resolve_entitlements(profile, args.bundle_id, read_plist(args.base_entitlements))
            with Path(args.output).open("wb") as stream:
                plistlib.dump(entitlements, stream)
        else:
            profile = read_plist(args.profile)
            verify_identity(profile, args.bundle_id, read_plist(args.entitlements),
                            Path(args.certificate).read_bytes(), args.team_id)
    except (ProfileError, OSError, plistlib.InvalidFileException, TypeError, AttributeError) as error:
        print("Signing profile: " + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
