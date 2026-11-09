# Broccoli beta and public releases

Broccoli and Broccoli Beta are separate macOS apps built from the same codebase.
Both can be installed at once. A beta build never replaces the public app.

| | Public | Beta |
| --- | --- | --- |
| Application | Broccoli.app | Broccoli Beta.app |
| Bundle identifier | dev.gauravpandey.broccoli | dev.gauravpandey.broccoli.beta |
| Icon | Original green artwork | Violet artwork; original black background in Dark |
| Fresh-install launcher shortcut | Command-Space | Shift-Command-Space |
| Build selector | BROCCOLI_CHANNEL=public | BROCCOLI_CHANNEL=beta |

The default selector is beta while development continues. The public selector
creates a public-branded build; it does not declare that build ready to release.

## Build and local verification

Use the repository scripts from the root directory. Verification builds a
universal app without installing it:

    BROCCOLI_CHANNEL=public BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/verify.sh
    BROCCOLI_CHANNEL=beta BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/verify.sh

Install and relaunch the selected app in the background:

    BROCCOLI_CHANNEL=public BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/install-local.sh
    BROCCOLI_CHANNEL=beta BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/install-local.sh

The bundles are written to build/Broccoli.app and build/Broccoli Beta.app.
The installer stops only the selected app's installed and build-directory
processes. Existing saved shortcuts stay unchanged.

## Independent data and permissions

Each app uses its own preferences domain, Application Support directory, native
icon cache, clipboard encryption-key service and provisioned Keychain group.
The public identity and its existing paths remain unchanged. Beta starts fresh;
do not automatically copy or migrate public clipboard history or preferences.

macOS grants permissions to each app independently. A new beta install does not
inherit the public app's grants. Do not reset or borrow the public grants.

Window shortcuts, drag snapping, automatic tiling and clipboard capture start
off in a fresh installation. Use one app for desktop window automation at a
time, since both apps act on the same windows when those features are enabled.

## A long beta period

Keep distributing beta revisions for as long as needed. Public and beta can
have independent version/build histories. Set BROCCOLI_VERSION to the numeric
app version and BROCCOLI_BUILD_NUMBER to an increasing build number for that app.
The beta app name and icon identify prerelease builds without adding a suffix
to CFBundleShortVersionString.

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
- Verify universal public and beta bundles, identities, versions, icons, signing,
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

The current scripts produce and install local bundles. They do not publish
downloads, submit notarization requests, or provide automatic updates.

For external distribution, use the appropriate Developer ID signing identity
and provisioning profile for each bundle ID, notarize and staple the app,
and publish separate beta and public downloads. The provisioning resolver
rejects a profile that does not authorize the selected app's identity.

When an updater is added, give the two apps separate update feeds so each
updates within its own identity. Public users should never receive a beta
bundle as an automatic replacement.

References:
- https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution
- https://sparkle-project.org/documentation/publishing/
