# Broccoli release channels

Broccoli, Broccoli Beta, Broccoli Dev, and Broccoli AI are independent installed apps.
Dev replaces the former Alpha name. Dev and AI intentionally share yellow artwork.

| | Public | Beta | Dev | AI |
| --- | --- | --- | --- | --- |
| Application | Broccoli.app | Broccoli Beta.app | Broccoli Dev.app | Broccoli AI.app |
| Bundle identifier suffix | (none) | .beta | .dev | .ai |
| Icon | Green | Purple | Yellow | Yellow |
| Fresh launcher shortcut | Command-Space | Shift-Command-Space | Control-Shift-Command-Space | Option-Shift-Command-Space |
| Build selector | public | beta | dev | ai |

Bundle IDs start with `dev.gauravpandey.broccoli`. Saved shortcuts are preserved;
if an existing choice conflicts, registration reports it rather than stealing it.

Without `BROCCOLI_CHANNEL`, packaging maps `main` to public, `beta` to beta, `ai`
to AI, and all other branches to Dev. Detached and non-Git sources default to Dev.
Explicit selectors override this mapping. The installed identity is fixed: merging
approved changes into a destination branch changes its next build's branding,
not any already-installed application. Once the release workflow is activated,
pushes (including merges) to Dev and Beta publish prereleases; Main prepares a draft.
No merge installs an app on the development Mac.

## Build and local verification

Use the repository scripts from the root directory. Verification builds a
universal app without installing it:

    BROCCOLI_CHANNEL=public BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/verify.sh
    BROCCOLI_CHANNEL=beta BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/verify.sh

Install and relaunch the selected app in the background:

    BROCCOLI_CHANNEL=public BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/install-local.sh
    BROCCOLI_CHANNEL=beta BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/install-local.sh

Add the corresponding `BROCCOLI_CHANNEL=dev` or `BROCCOLI_CHANNEL=ai` command for
those channels. Bundles are written to `build/<Application>.app`.

To install the code from another long-lived branch without changing the checkout:

    BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/install-branch.sh main
    BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/install-branch.sh beta
    BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/install-branch.sh dev
    BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/install-branch.sh ai

This exports source through `git archive`, applies only the current channel
compatibility files/adapters, and invokes `install-local.sh` inside the snapshot.
It does not merge, switch branches, commit, or push. Source snapshots and build
outputs are retained at the printed temporary directory for inspection. Their
`BroccoliSource.json` records the source revision and a hash of the adapted source.
These locally adapted builds are not identical to an unmodified GitHub revision.
Use `install-local.sh` directly to include current uncommitted development work.

The older AI prototype retains its own clipboard implementation, scoped to its
new AI identity; its encrypted history uses that identity's storage and Keychain
service. Current public/Beta/Dev ad hoc builds keep history only for the session.
No old AI connection credentials or clipboard history are migrated automatically.
The installer stops only the selected app's installed and build-directory
processes. Existing saved shortcuts stay unchanged.

## Independent data and permissions

Each app uses its own preferences domain, Application Support directory, native
icon cache, clipboard encryption-key service and provisioned Keychain group.
The public identity and its existing paths remain unchanged. Each new channel starts fresh;
do not automatically copy or migrate public clipboard history or preferences.

macOS grants permissions to each app independently. A new channel install does not
inherit the public app's grants. Do not reset or borrow the public grants.

Window shortcuts, drag snapping, automatic tiling and clipboard capture start
off in a fresh installation. Use one app for desktop window automation at a
time, since all apps act on the same windows when those features are enabled.

## A long beta period

Keep distributing beta revisions for as long as needed. Automatic versioning starts
at **0.0.1** when `Support/VersionPolicy.json` is first committed on each channel.
Older history is not retroactively numbered. The policy is independent of publishing;
version checks and the manual major action do not create releases or tags.

| Event | Version behavior |
| --- | --- |
| Ordinary commit | Increase the last number; each new commit in an ordinary feature merge counts once |
| Dev → Beta merge | Increase Beta's middle number and reset its last number to zero |
| Beta → Main merge | Keep the exact Beta version; the promotion merge adds no patch |
| Start next major version | Reset Dev to the requested next major with `.0.0` |
| First promotion of that new major | Carry `1.0.0` through Beta and Main |

For example, Dev `0.0.7-dev` promotes to Beta `0.1.0-beta`, then Stable `0.1.0`.
Later Dev → Beta promotions produce `0.2.0-beta`, `0.3.0-beta`, and so on.
Each channel has its own history; a Beta promotion does not silently change Dev's
history or version. Normal subsequent commits on that channel increase its patch.

Beta and Main require successful `version` and `application-checks` statuses from
GitHub Actions. The application check runs the full native suite, benchmarks and
universal ad hoc verification on a disposable hosted Mac without signing secrets.
Checks exercise the PR merge result. Branch protection does not force a reverse
merge just to update ancestry; check the latest tested merge result before promotion.

Backport missing fixes through PRs rather than synchronizing every promotion.
Main → Beta, Beta → Dev, and Main → Dev merges are recognized as synchronization.
They preserve the destination's version and do not publish automatically, even
when they bring an actual fix. A later normal product change or explicit manual
release can ship the fix. For a custom merge subject, use `Broccoli-Sync: main`
or `Broccoli-Sync: beta` as a final commit trailer. Forward promotions cannot
claim synchronization, and a single-parent commit cannot impersonate a sync merge.

Use **Create a merge commit** for promotion PRs; squash and rebase are disabled
in GitHub to preserve the source relationship. Local promotions should use
`git merge --no-ff` with the repository's `chore: Merge dev` / `chore: Merge beta`
subjects. Default Git and GitHub merge messages are also understood. If a custom
subject omits the source, add `Broccoli-Promotion: dev` or `Broccoli-Promotion: beta`
as a commit trailer. Unrecognized promotion merges fail closed. Do not rewrite
long-lived branch history: amendments and rebases replace history rather than
adding ordinary commits. Stable hotfixes must be integrated before a promotion
that would otherwise lower Stable's version.

To see the current version, run `python3 -B scripts/versioning.py`. It only reads
Git; it does not edit, commit, tag, push, build, or publish. Versions change in the
app on its next build. Full Git history is required. Version checks run in GitHub
without any signing credentials or publication permissions.

For the yearly major cycle: GitHub **Actions → Start next major version → Run
workflow**, enter the next first number (for example `1`), and run it. This writes
one version-policy commit to **Dev only**. Repeating that same target is a no-op;
skipping major numbers is rejected. It does not merge application code, create
releases/tags, or dispatch the release workflow. The action's GitHub token
push does not trigger another workflow run; its own version tests validate the change.

`Support/Info.plist` remains a numeric `0.0.1` template. Builds resolve the committed
version and write it to Apple's numeric `CFBundleShortVersionString`, then add
`-dev` / `-beta` only to `BroccoliDisplayVersion` and release display metadata.
`BROCCOLI_VERSION` remains an explicit build override for isolated verification.
Build numbers are separate and continue to increase in release CI for Sparkle.
Snapshots record the resolved version and source revision so exports build the
same version without Git. About declares no Broccoli license; dependency notices
remain bundled with their dependencies.

Keep the last approved public release available while development continues
in beta. Publishing a new beta should not change the public download. Promote
a tested revision by building the public variant from that same revision,
then independently verifying and distributing its public bundle.

## Beta readiness review

Record evidence for the exact candidate revision and both channel identities.
Passing unit tests or compiling the app does not establish visual readiness.
Keep unperformed checks explicitly pending; do not call the candidate beta-ready
until every required gate below is complete.

- Run the core, permission-policy, persistence, channel-isolation, and regression
  tests. Investigate failures outside the test sandbox before attributing them to
  the app. Do not grant or reset the development Mac's privacy permissions.
- Pass release performance gates. For changed latency-sensitive paths, compare
  equivalent before/after measurements, including median and p95 when repeated.
- Verify universal bundles for the selected channels, identities, versions, icons, signing,
  and deployment targets. Install each channel with the supported installer and
  confirm its running executable and installed/build hashes match.
- Inspect the installed launcher and its Settings preview in both designs and
  Light/Dark, including Reduce Transparency, Increase Contrast, and Reduce Motion.
  Check the visible caret against the placeholder and typed text, their baseline,
  and focus changes. Include main search, Files, Clipboard, inline calculations,
  completions, clearing a long query, and narrow or resized views.
- Inspect empty/populated, selected/unselected, focused/inactive, disabled, error,
  permission-denied, and long-content states across the launcher and Settings panes.
  Verify keyboard navigation, Return, Escape, Command-Q, focus restoration, input
  methods, useful accessibility labels, and that desktop input remains usable.
- Check fresh-install and upgrade behavior, independent public/beta data and
  permissions, clipboard exclusions and encrypted persistence, and denied actions.
  Use isolated environments for destructive or permission-onboarding checks.
- Validate macOS 26 and Intel behavior on suitable hardware or VMs. A universal
  build alone does not demonstrate either runtime behavior.
- For an external beta, verify Developer ID signing and provisioning, notarize
  and staple the candidate, test its downloaded artifact through Gatekeeper, and
  publish the beta download without replacing the approved public download.
  If updates are offered, test the separate feed and upgrade path for each channel.

Arrange an agreed desktop testing window only after background checks finish.
Do not run activating UI tests or capture desktop input during routine checks.

## External distribution setup

The local scripts produce and install bundles. The GitHub Actions workflow below
adds signing, notarization and public GitHub Releases after one-time setup.
Sparkle 2.10.1 checks for updates within the packaged channel; About provides
Check for Updates and a persistent automatic-check preference. Downloads and
installation use Sparkle’s consent flow, with automatic installation disabled.

For external distribution, use the appropriate Developer ID signing identity
and provisioning profile for each bundle ID, notarize and staple the app,
and publish separate beta and public downloads. The provisioning resolver
rejects a profile that does not authorize the selected app's identity.

Public, Beta and Dev have separate feeds and distinct bundle IDs. AI has no
release job or updater configuration. Public users never receive Beta or Dev
through the public feed. Unpackaged command-line and test builds stay offline.

## Published Dev version numbers

Dev publication numbers count published releases, not commits. The first is
`0.0.101-dev`, honoring the first 101 iterations; the next is `0.0.102-dev`.
`Support/DevReleasePolicy.json` sets the first publication number. Release CI
reads all published numbered Dev releases from the public downloads repository,
then increments the highest patch in the current series. Drafts, feed releases,
Beta/Stable releases, failed builds, and cancelled attempts do not consume a number.
Release runs are serialized per branch. Read failures stop the release rather than
silently restarting the counter. Dev internal build numbers also count published
Dev releases, starting at 1; failed attempts do not consume a build number.
Other channels retain their existing workflow build numbers.
The existing major-cycle action starts the new Dev series at `1.0.0-dev`.
Branch-history versions remain development previews; signed Dev downloads use
the publication number consistently in the app, tag, release metadata, and feed.
Beta and Main retain the existing promotion version rules.

## Automated release setup

The owner authorizes automatic Dev/Beta prereleases and their update feeds after
all release gates pass. Main may prepare Stable drafts, but only the owner may
authorize final Stable publication. AI is excluded. The release and public-feed
workflows are enabled; version checks and the major action never publish directly.

`.github/workflows/release.yml` evaluates pushes to `dev`, `beta`, and `main`.
It publishes only when the push contains product changes (`Sources`, `Support`,
`Package.swift`, or `Package.resolved`) outside synchronization merges. Documentation,
tests, and tooling-only pushes skip packaging and publication. A manual dispatch
is an explicit release request and may intentionally build an unchanged candidate.
History replacement is not an automatic release request. No release is triggered
retroactively when workflows are enabled.
The user requested automatic publication through Beta and automatic preparation
of Stable. The workflow never merges/promotes branches.

| Source | Channel | Result after passing checks |
| --- | --- | --- |
| dev | dev | Published GitHub prerelease |
| beta | beta | Published GitHub prerelease |
| main | public | Unpublished Stable draft; final publication is manual |

Each run checks out the triggering commit without source overlays. The workflow
and required scripts/assets must be present on each branch before activation;
integrate them through reviewed Git operations without copying unrelated features.
The existing universal verification script runs the full native suite on a
disposable GitHub-hosted Mac. Human visual/input, fresh-install/upgrade, clipboard
persistence and Intel runtime acceptance remain separate and are disclosed in the
generated notes. A passing pipeline does not establish these checks.

Beta/Stable versions come from committed policy and Git history; their build
numbers use `github.run_number`. Dev uses its published-release counter for
both the version patch and internal build number. Tags and ZIP names contain
only the displayed version; internal build numbers remain in metadata and the
Sparkle feed. Before activation, ensure it exceeds any distributed
build number. Keep workflow numbering history stable. Tags are unique, such as
`v0.0.101-dev`; an existing release is never overwritten. Rerunning an
already-published build fails; a new manual workflow run receives a new number.

Prereleases never become the latest stable release. For Main, review the draft's
revision/evidence, complete acceptance, then use GitHub Releases' Publish button
and choose whether to make it latest. Publish the prepared asset without rebuilding.
Older downloads remain available. Installers, public release metadata and channel
feeds live in `yednapg/broccoli-releases`; this source repository remains private.
Only distribution tooling and the public update key are committed to that public
repository. No source archive or private-repository-generated changelog is published.

### One-time configuration

1. Export the Developer ID Application certificate **and private key** from
   Keychain Access as a password-protected `.p12`, and keep a secure backup.
2. Add the following encrypted repository secrets under Settings → Secrets and
   variables → Actions. Base64 is transport encoding, not encryption. Never commit
   credentials or print them in logs.
3. Confirm the runner's Xcode supports this package's Swift tools version (6.3).
   The default is Xcode 27.0 on `xcode-27`, matching the locally verified toolchain;
   Swift 6.3.3 in Xcode 26.6 crashes compiling the Settings callbacks. This runner
   uses macOS 27; the app's verified deployment floor remains macOS 26.0. Override
   the Actions variable
   `BROCCOLI_XCODE_PATH` with a supported Xcode Contents/Developer path if needed.
4. Protect release branches so only trusted reviewed code can change workflows
   or use signing credentials. No secrets run on pull requests. Anyone able to
   modify trusted workflow code can access release secrets.
5. Obtain specific approval to commit/push/integrate the files, then run Dev first,
   Beta next, and Main last. Hosted Mac usage on this private repo may be billable.

| Secret | Value |
| --- | --- |
| `APPLE_CERTIFICATE_BASE64` | Base64-encoded signing identity `.p12` |
| `APPLE_CERTIFICATE_PASSWORD` | The `.p12` export password |
| `APPLE_SIGNING_IDENTITY` | Full `Developer ID Application: … (TEAMID)` name |
| `APPLE_PROFILE_PUBLIC_BASE64` | Base64-encoded Stable profile |
| `APPLE_PROFILE_BETA_BASE64` | Base64-encoded Beta profile |
| `APPLE_PROFILE_DEV_BASE64` | Base64-encoded Dev profile |
| `APPLE_API_KEY_BASE64` | Base64-encoded notarization team private key `.p8` |
| `APPLE_API_KEY_ID` | API Key ID |
| `APPLE_API_ISSUER_ID` | Issuer ID, not Team ID |
| `BROCCOLI_RELEASES_TOKEN` | Fine-grained token: only `broccoli-releases`, Contents read/write |
| `SPARKLE_PRIVATE_KEY` | Private key exported by Sparkle `generate_keys`; never commit |

To avoid entering nine secrets by hand, after authorizing credential storage in
the destination repository, run `zsh scripts/ci/configure-secrets.sh OWNER/REPO
/path/to/identity.p12 /path/to/AuthKey.p8 KEY_ID ISSUER_ID` as one command. It
expects the three named profiles in Downloads and prompts for the full signing
identity and hidden export password. It sends secrets to GitHub on stdin without
printing them or putting them in shell arguments. It does not commit or push.
It replaces these nine secrets in the named repository; if interrupted, rerun to
finish configuring them before enabling the workflow.

The signing job uses a temporary runner Keychain and removes private files on
exit. Only the separate publishing job receives the public-repository publishing token;
it receives no Apple or Sparkle signing secrets. Actions are pinned to verified commit hashes. This workflow
does not install anything on the development Mac.

### Apple delays and recovery

The job submits once, saves the submission ID, and waits up to two hours. Only an
Accepted result followed by stapling, signature checks and Gatekeeper assessment
can publish. It also assesses the extracted final ZIP. Workflow artifacts retain
release evidence and Apple diagnostics for 30 days, including failed runs.
Published assets include the ZIP, checksum, source metadata, toolchain and result.
The publishing job downloads the exact artifact ID returned by its build job,
so retrying publication reuses that verified artifact rather than looking for a
new attempt name or resubmitting it to Apple.

If Apple is still processing at timeout, download `notary-submission.json` from
the run artifact and use its ID with `notarytool info`/`wait`/`log` and the local
Keychain profile. No upload is retried automatically. A rerun submits another
build, so check the existing submission first. Acceptance after timeout does not
automatically publish. Fix rejected builds before a fresh run. Runner cancellation
can interrupt cleanup, so signing is restricted to disposable hosted runners.

### Channel feeds and recovery

After a numbered release is published, the public repository’s `Update published
channel feed` workflow verifies the ZIP checksum and Ed25519 archive signature
against `SparklePublicKey.txt`. It checks the release channel, asset URL, size and
version before replacing only `updates-dev`, `updates-beta` or `updates-public`’s
`appcast.xml`. Builds never move a feed backwards. Stable drafts do not update
the public feed; publishing the approved draft triggers that step.

If feed publication fails after a release is visible, fix the failure and run
that public workflow manually with the existing numbered release tag. This does
not rebuild or replace the signed app. Until the first release passes, its feed
URL will be unavailable; an updater error at that point is expected.

The Sparkle private key is stored in the local login Keychain under account
`dev.gauravpandey.broccoli.updates` and in the source repository’s encrypted
`SPARKLE_PRIVATE_KEY` secret. Keep a separate encrypted backup using Sparkle’s
`generate_keys -x` export option. The committed `Support/SparklePublicKey.txt`
and public repository’s `SparklePublicKey.txt` must remain identical. Renewing
Apple certificates and rotating Sparkle keys require continuity planning; do
not change both at once. Never delete the only copy of either private key.

The publishing token does not expire with each build. Replace it if revoked,
compromised or expired using `gh secret set BROCCOLI_RELEASES_TOKEN --repo
yednapg/broccoli`; it needs only Contents read/write on the downloads repository.
No Apple credential or public token belongs in Git. Disable Release channels in
GitHub Actions to suspend publication, and monitor certificate/profile expiry.

Before calling updates accepted, test an older notarized installed build updating
to a newer build, including cancellation, data/preferences, permissions and each
channel. These desktop/upgrade checks are separate from signature verification.
Existing installations made before Sparkle was added need one manual replacement
with a Sparkle-enabled build before they can receive in-app updates.

References:
- https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution
- https://sparkle-project.org/documentation/publishing/
