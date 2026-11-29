# Releasing Broccoli

Releases are automatic. Every product change that lands on a release branch is
built, tested, signed, notarized and published to this repository's
[Releases](https://github.com/yednapg/broccoli/releases).

| Branch | App | Bundle ID | Icon | Release |
| --- | --- | --- | --- | --- |
| `main` | Broccoli | `dev.gauravpandey.broccoli` | Green | Stable, marked Latest |
| `develop` | Broccoli Develop | `dev.gauravpandey.broccoli.dev` | Purple | Prerelease |

Work is committed directly to `develop`. When it is ready, a `develop` → `main`
pull request ships it as Stable; nobody commits to `main` directly. Fixes that reach
`main` are merged back into `develop`.
Broccoli Develop uses the `.dev` bundle identifier. Each app has its own preferences, Application Support data,
caches, clipboard keys, permissions and launcher shortcut. Nothing is migrated
between apps.

## Versions

Versions come from this repository's Git tags and `Support/VersionPolicy.json`:

```json
{ "schema": 3, "series": "0.1" }
```

| Event | Tag |
| --- | --- |
| First Stable release in a series | `v0.1.0` |
| Each later Stable release | Next patch: `v0.1.1`, `v0.1.2`, … |
| Develop release | Next Stable version plus a counter: `v0.1.3-develop.1`, `.2`, … |
| After a Stable release | Develop restarts its counter on the following patch |

To start a new minor or major version, change `series` (for example to `"0.2"` or
`"1.0"`) in a commit to `develop`. A series lower than the latest Stable release is rejected.
Major versions follow major macOS releases by deliberate choice, not by date.

The internal build number (`CFBundleVersion`, used by Sparkle) is the branch's
first-parent commit count, so it only increases. It never appears in version labels.
Preview a branch's next version with:

```sh
python3 -B scripts/versioning.py --branch develop
```

Resolution is read-only, needs full history with tags, and fails on malformed
`v*` tags or policy.

## Agent release duties

Agents propose and the owner approves. When work is heading for users:

- Compare each channel with its last release tag. Tell the owner what will ship
  and which number it gets.
- Choose the bump and give the reason in a sentence or two:
  - **Patch** (`0.1.4` → `0.1.5`): the default for fixes and ordinary
    improvements. It's automatic.
  - **Minor** (`series` `0.1` → `0.2`): for notable new features, behavior or
    default changes users will notice, or removals.
  - **Major** (`0.x` → `1.0`): only for a deliberate milestone or a major macOS
    release, never because of a date or a large patch number.
  Change `series` in a commit to `develop` before the work ships, so Develop
  prereleases already carry the new number.
- Prepare the `RELEASE (main): Ship vX.Y.Z` PR with a short summary for users.
- After a release run, check that the release, tag, ZIP and update feed exist
  and match. If it failed, find the cause and propose a fix rather than just
  rerunning.

Never set versions by hand in `Info.plist`, create release tags manually, lower
`series`, or delete published releases or tags. A deleted tag lets a version
label be reused.

## What triggers a release

`.github/workflows/release.yml` runs on pushes to `main` and `develop`. It publishes
when `Sources/`, `Support/`, `Package.swift` or `Package.resolved` changed since that
channel's **last release tag**, not merely in the latest push. A product fix is
therefore never skipped because the workflow was paused, a queued run was cancelled,
or the next push only touched docs. Documentation, test and tooling changes alone
don't publish. A channel with no release yet publishes on its first push. A manual
**Run workflow** is an explicit release request. A commit that already carries its
release tag is skipped, so reruns never publish twice.

The build job runs the full test suite, performance gates and universal verification
on a disposable GitHub-hosted Mac. It then signs with Developer ID, notarizes,
staples, and checks the extracted ZIP with Gatekeeper. The publish job uses the
workflow's own `GITHUB_TOKEN`:

- **Stable**: creates `vX.Y.Z` with the ZIP and `appcast.xml`. Its update feed is
  `releases/latest/download/appcast.xml`, which GitHub serves from the latest
  non-prerelease release.
- **Develop**: creates the `vX.Y.Z-develop.N` prerelease, then replaces `appcast.xml`
  on the rolling `updates-develop` prerelease. That is Develop's update feed.

CI doesn't establish visual and keyboard acceptance, clean-machine install,
upgrades, or Intel runtime behavior. The release notes say so.

Pull requests into `main` run `version` and `application-checks`. Tooling tests always
run in seconds; the full native suite and universal build (no secrets) run only when
`Sources/`, `Support/`, `Tests/`, `Package.*` or build scripts changed. Direct commits to `develop` run no PR checks;
the release job runs the full suite before any Develop release publishes. Pull requests from forks
never receive signing secrets.

## Building locally

```sh
zsh scripts/install-local.sh                                  # build, install and relaunch this branch's app
BROCCOLI_CHANNEL=public BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/verify.sh
BROCCOLI_CHANNEL=develop BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/verify.sh
```

`main` builds Broccoli, and every other branch builds Broccoli Develop.
`BROCCOLI_CHANNEL=public|develop` overrides that. Bundles are
written to `build/<App>.app`. The installer stops only the selected app's processes.
Ad hoc local builds keep Clipboard History in memory until exit.

## One-time setup

Repository secrets (Settings → Secrets and variables → Actions):

| Secret | Value |
| --- | --- |
| `APPLE_CERTIFICATE_BASE64` | Base64 Developer ID Application `.p12` (certificate and private key) |
| `APPLE_CERTIFICATE_PASSWORD` | The `.p12` export password |
| `APPLE_SIGNING_IDENTITY` | Full `Developer ID Application: … (TEAMID)` name |
| `APPLE_PROFILE_PUBLIC_BASE64` | Base64 provisioning profile for `dev.gauravpandey.broccoli` |
| `APPLE_PROFILE_DEV_BASE64` | Base64 provisioning profile for `dev.gauravpandey.broccoli.dev` (Develop) |
| `APPLE_API_KEY_BASE64` | Base64 App Store Connect API key `.p8` for notarization |
| `APPLE_API_KEY_ID` | API key ID |
| `APPLE_API_ISSUER_ID` | Issuer ID (not the Team ID) |
| `SPARKLE_PRIVATE_KEY` | Sparkle EdDSA private key from `generate_keys`; never commit |

`zsh scripts/ci/configure-secrets.sh OWNER/REPO identity.p12 AuthKey.p8 KEY_ID ISSUER_ID`
sets all of them from stdin without printing them. It expects
`Broccoli_Developer_ID.provisionprofile` and `Broccoli_Dev_Developer_ID.provisionprofile`
in Downloads.

The runner Xcode defaults to Xcode 27 on the `xcode-27` image. Override it with the
`BROCCOLI_XCODE_PATH` Actions variable. Swift 6.3.3 in Xcode 26.6 crashes compiling
Settings. Protect `main`: require pull requests and the `application-checks` and `version`
checks, and block force pushes and deletion. On `develop`, allow direct pushes but
block force pushes and deletion.

## Recovery

- **Notarization timeout**: the job saves `notary-submission.json` in the run's
  artifacts (kept 30 days). Check it with `notarytool info`/`log` before rerunning,
  because a rerun submits a new build.
- **Publish failed after build**: rerun only the failed `publish` job. It reuses the
  verified artifact from the same run.
- **Develop feed missing or stale**: download `candidate-appcast.xml` from the
  release's run artifacts and upload it as `appcast.xml` to the `updates-develop` release.
- **Suspend releases**: disable the *Release channels* workflow in GitHub Actions.

The Sparkle private key lives in the local login Keychain (account
`dev.gauravpandey.broccoli.updates`) and in `SPARKLE_PRIVATE_KEY`. Keep an encrypted
backup made with `generate_keys -x`. `Support/SparklePublicKey.txt` must match it.
Don't rotate Apple certificates and the Sparkle key at the same time, and never
delete the only copy of either private key.

References:
- https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution
- https://sparkle-project.org/documentation/publishing/
