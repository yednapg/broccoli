# Working in Broccoli

Broccoli is a native Mac launcher for macOS 26 and later. Release builds support both Apple silicon and Intel Macs.

Read `DESIGN.md` before changing anything a user can see or interact with.

This file applies to the whole repository and its long-lived branches (`main`,
`develop`, `ai`). Keep shared repository guidance consistent across those branches
without merging unrelated application changes just to synchronize this document.

## Keep the development Mac usable

The user works on this Mac while agents run. Preserve their keyboard and mouse
ownership throughout development.

- Default to background file edits, compilation, log inspection, and tests that
  do not activate windows or capture input.
- Do not use desktop control, simulated keyboard or mouse input, AppleScript UI
  scripting, or foreground activation during routine development.
- Inspect native test commands before running them. AppKit and SwiftUI tests can
  take focus even when started from a terminal. Defer tests that activate apps,
  install input hooks, or drive Xcode or Simulator on this desktop.
- Do not launch, relaunch, or repeatedly reinstall apps for visual checking.
  An explicit request to install or run authorizes that requested action, not
  repeated desktop interaction for the rest of development.
- Finish independent background checks before arranging an agreed desktop
  testing window. Stop desktop testing when the user resumes using the Mac.
- If input interference occurs, stop only the responsible process started by
  this task. Do not kill unrelated apps or reset privacy permissions.
- Report deferred visual and keyboard checks honestly. Passing background tests
  does not establish visual readiness.

## Branches, releases, and channels

Broccoli is open source (GPL-3.0) and everything, including releases and update
feeds, lives in this one repository. See `RELEASING.md` for the full procedure.

| Branch | Role | App | Icon | Release |
| --- | --- | --- | --- | --- |
| `main` | Stable product | Broccoli | Green | Automatic Stable release on every product change |
| `develop` | Integration branch; commit directly | Broccoli Develop | Purple | Automatic prerelease on every product change |
| `ai` | Experimental AI and Ask prototype | Broccoli AI | Yellow | Never published |

- Work is committed **directly to `develop`**; do not open pull requests into it.
  A `develop` → `main` pull request ships it as Stable. Any fix that reaches `main`
  must be merged back into `develop` so a later release cannot lose it. An AI feature stays on `ai`
  until explicitly selected for integration into `develop`.
- Merges, backports, tags, and publishing still require the user's Git approval.
  The owner has authorized CI to publish automatically after its checks pass;
  that standing approval does not authorize agents to merge.
- **Nobody commits directly to `main`.** It accepts pull requests only, with
  `application-checks` and `version` required. No direct pushes, force pushes, or
  branch deletion on `main`; do not bypass these protections.
- `develop` accepts direct pushes but never force pushes or deletion. Every product
  push to `develop` publishes a prerelease, so run the relevant tests locally before
  pushing; the release job's full test suite is the last gate.
- A push publishes when `Sources/`, `Support/`, `Package.swift`, or
  `Package.resolved` changed since that channel's last release tag. Docs, tests,
  and tooling alone don't. A manual workflow dispatch is an explicit release request.
- Versions come from this repository's tags and `Support/VersionPolicy.json`
  (schema 3, `series`). Stable takes the next patch (`v0.1.0`, `v0.1.1`, …).
  Develop takes the next Stable version plus a counter (`v0.1.2-develop.1`). Change
  `series` in a commit to `develop` to start a new minor or major version; majors follow
  major macOS releases by choice. Keep the `-develop.N` label visible. The internal
  build (first-parent commit count) stays out of version labels.
- Version resolution (`scripts/versioning.py`) is read-only, needs full history
  with tags, and fails closed on malformed tags or policy.
- Preserve the tested revision, version, build, channel identity, and
  verification evidence for every release.
- Compare branch contents as well as commit ancestry; do not merge duplicate work
  merely to make an ahead/behind counter disappear.

### Channel implementation

Channel selection happens at build time, never at app runtime. Without an explicit
`BROCCOLI_CHANNEL`, `main` selects public, `ai` selects AI, and `develop`, other
branches, detached sources, or non-Git sources select develop. Use explicit
selectors for verification and installation. Merging does not rebuild or update
installed apps.

| Channel | Selector | Bundle identifier | Installed app |
| --- | --- | --- | --- |
| Stable | `public` | `dev.gauravpandey.broccoli` | `/Applications/Broccoli.app` |
| Develop | `develop` | `dev.gauravpandey.broccoli.dev` | `/Applications/Broccoli Develop.app` |
| AI | `ai` | `dev.gauravpandey.broccoli.ai` | `/Applications/Broccoli AI.app` |

- Develop deliberately keeps the former Dev bundle ID so its data and permissions
  carry over. The retired Beta identity (`….beta`) is no longer built.
- Every channel has separate preferences, Application Support data, caches,
  clipboard keys and storage, permissions, and signing/provisioning identity.
- Never migrate private data or borrow another channel's permissions automatically.
- Preserve saved shortcuts. Fresh installations have distinct launcher defaults;
  report conflicts rather than silently replacing the user's choices.
- Only one channel should control desktop window automation at a time.
- Sparkle feeds: Stable uses `releases/latest/download/appcast.xml`; Develop uses
  the rolling `updates-develop` prerelease. AI has no updater or release job.
- `scripts/install-branch.sh main|develop|ai` exports an isolated branch snapshot
  and applies the current channel compatibility support before using the supported
  installer. It performs no checkout, merge, or Git mutation. The old AI prototype
  has checked adapters for its data, cache, clipboard, and connection namespaces.
  Such builds include a local overlay, recorded in `BroccoliSource.json`; they must
  not be described as unmodified remote commits. Keep adapters narrow and fail closed
  when source patterns change. Do not copy product features between branches.

## Versioning and releases are the agent's job

The owner builds features and ships them to users. Agents own the version and
release bookkeeping so the owner never has to track it, but **agents propose and
the owner approves**: nothing below happens without a clear yes for that action.

Agents handle, unprompted, whenever work is heading for users:

- Know what each channel will ship next. Compare against the channel's last release
  tag and preview the version with `python3 -B scripts/versioning.py --branch develop`
  or `--branch main`. When a release is coming, tell the owner what it contains and
  what number it will get.
- Choose the bump and say why in one or two sentences:
  - **Patch** (`0.1.4` → `0.1.5`): the default for fixes and ordinary improvements.
    It is automatic and needs no policy change.
  - **Minor** (`series` `0.1` → `0.2`): propose it when a release adds a notable
    user-facing feature or set of features, changes behavior or defaults users will
    notice, or removes something.
  - **Major** (`series` `0.x` → `1.0`, or aligned with a macOS generation): propose
    it only for a deliberate milestone, such as "ready for everyone" or a major macOS
    release. Never because of a date, a count, or a large patch number.
  Bump `series` in a commit to `develop` before the work ships, so Develop
  prereleases already carry the upcoming number.
- Prepare the `develop` → `main` release PR (`RELEASE (main): Ship vX.Y.Z`) with a
  short, user-facing summary of what changed. After any fix lands on
  `main`, merge `main` back into `develop` directly (`chore: Merge main`).
- After a release run, confirm the release, tag, ZIP, and update feed exist and match.
  On failure, find the cause and propose the fix; don't just rerun.
- Keep `RELEASING.md` and this file accurate when the process changes.

Always ask first, with one short question that names the version and the reason,
before you:

- change `series` in `Support/VersionPolicy.json`;
- commit or push to `develop`, or merge `main` back into it;
- open or merge a `develop` → `main` release PR;
- run, rerun, enable, or disable the release workflow;
- create, move, or delete a tag or GitHub release.

Approval covers that one action; a yes for one release does not cover the next.
Never set versions by hand in `Info.plist`, create release tags manually, lower
`series`, or delete published releases unless the owner explicitly asks. Deleted
tags let a version label be reused.

## Where things live

| Path | What belongs there |
| --- | --- |
| `Sources/BroccoliCore` | Search, calculator, persistence, models, and other UI-independent behavior |
| `Sources/BroccoliApp` | AppKit and SwiftUI UI, app lifecycle, permissions, hotkeys, clipboard monitoring, and actions |
| `Sources/BroccoliBenchmark` | Release-mode performance checks |
| `Tests/BroccoliCoreTests` | Core behavior and persistence tests |
| `Tests/BroccoliAppTests` | Launcher, Settings, rendering, icons, permissions, and window-management tests |
| `Support` | Bundle metadata, entitlements, icons, and brand assets |
| `scripts` | The supported build, verification, and local-install commands |
| `Sources/BroccoliApp/Assistant`, `Sources/BroccoliCore/Assistant*` | AI prototype code on `ai`; preserve the core/app boundary when integrating |
| `ASSISTANT.md` | AI prototype behavior, connections, limitations, and verification on branches containing it |
| `RELEASING.md` | Current packaging and distribution procedure on branches containing it |

## Find the right code first

| Area | Start here | Keep true |
| --- | --- | --- |
| App launch and window ownership | `BroccoliMain.swift`, `AppDelegate.swift` | SwiftUI owns the app and Settings scenes. The launcher itself is an AppKit panel. The placeholder SwiftUI launcher window must remain suppressed. |
| Launcher behavior | `LauncherCoordinator.swift`, `LauncherModeController.swift` | One coordinator owns query state, modes, selection, and execution. Do not add a parallel state path for one feature. |
| Launcher window and controls | `LauncherPanelController.swift`, `LauncherThemeController.swift` | AppKit owns the live search field, result rows, keyboard handling, geometry, and materials. Measurements stay centralized. |
| Search and ranking | `BroccoliCore/SearchEngine.swift`, `SearchModels.swift`, `SearchNormalizer.swift` | Search stays deterministic and UI-independent. Raw queries are not persisted. |
| Applications and System Settings | `ApplicationCatalogService.swift`, `SystemSettingsCatalogService.swift`, `SystemSettingsIconResolver.swift` | Discovery remains incremental and searchable. Use native application and System Settings artwork through the existing icon path. |
| File search | `FileSearchService.swift`, `ApplicationDiscoveryPolicy.swift` | File search is explicit, bounded, and does not expose excluded or inaccessible locations. |
| Calculator | `BroccoliCore/CalculatorEngine.swift` | Calculation stays on device and independent of UI state. Only a dated currency-rate snapshot is downloaded, and a missing or stale rate is never shown as current. |
| Clipboard | `ClipboardMonitor.swift`, `ClipboardKeyProvider.swift`, `BroccoliCore/ClipboardPersistence.swift` | Stored history remains encrypted, retention-bounded, and fail-closed. Preserve sensitive-content and ignored-application exclusions. |
| Actions and permissions | `ActionRegistry.swift`, `ActionExecutor.swift`, `AudioController.swift`, `AutomationPermission.swift`, `WindowManagement.swift` | Keep policy, permission checks, and execution separate. A denied permission must not become an attempted action. |
| Preferences and persistence | `AppPreferences.swift`, `PreferenceModels.swift`, `BroccoliCore/Persistence.swift` | Keep old stored values decodable and sanitize invalid values instead of crashing or silently changing unrelated preferences. |
| Settings | `Settings/BroccoliSettingsView.swift`, `SettingsDetailView.swift`, `SettingsModels.swift`, `NativeSettingsComponents.swift` | The shell owns navigation and search. Individual panes own only their feature state. Shared visual decisions belong in the shared components. |
| Launcher preview | `LauncherPreviewRenderer.swift`, `LauncherInteractivePreview.swift` | The preview uses the production measurements and rendering decisions. It must not become a second approximation of the launcher. |
| Channel identity and packaging | `AppIdentity.swift`, `scripts/release-channel.sh`, `scripts/build-app.sh`, `scripts/verify-signing.sh` | Use the existing channel identity path; do not derive app identity from a Git branch name at runtime. Inspect availability on older branches. |
| AI and Ask prototype | `Assistant/LocalAssistantService.swift`, `Assistant/AssistantConnections.swift`, `LauncherModeController.swift`, `ASSISTANT.md` on `ai` | Keep connection secrets in the existing secure path, retrieved content untrusted, and tool policy separate from model output. Integration must preserve current launcher, clipboard, and permission fixes. |
| Updates, where implemented | Existing channel policy and `Settings/Panes/AboutSettingsPane.swift` | Keep eligibility, policy, presentation, and updater callbacks separate. Background checks stay quiet; download and installation consent remain explicit. |
| Bundle and release work | `Support/`, `scripts/` | Keep the bundle identifier, signing requirements, entitlements, version metadata, architecture checks, and appcast expectations aligned. |

## Branches and a dirty worktree

Check `git status -sb` before editing. Uncommitted changes belong to the working directory, not to the branch name shown in the prompt, and will follow a checkout when Git can carry them across.

- `main` is the stable product baseline. Use the branch roles above to select the
  target of new work; do not create or rename branches without authorization.
- Do not switch branches with a dirty worktree until every changed and untracked file has been accounted for and the user has approved the Git operation.
- Never treat an untracked file as disposable. It may be the only copy of the user's work.

## Commands

Run commands from the repository root and use the scripts instead of rebuilding their behavior by hand.
Inspect the checked-out branch's scripts before execution, especially on `ai`.
The table below describes branches with the current channel-aware scripts.

| Task | Command |
| --- | --- |
| Focused test | `zsh -c 'source scripts/select-xcode.sh && swift test --filter <TestName>'` |
| Full tests | `zsh -c 'source scripts/select-xcode.sh && swift test'` |
| Performance checks | `zsh scripts/run-benchmark.sh` |
| Build without installing, only when explicitly requested | `zsh scripts/build-app.sh` |
| Verify the local app | `zsh scripts/verify.sh` |
| Build and verify the universal app | `VERIFY_UNIVERSAL=1 zsh scripts/verify.sh` |
| Build or run Broccoli for the user | `zsh scripts/install-local.sh` |

Build and install the channel the user requested. For current channel-aware
scripts, `main` maps to `public`, `ai` to `ai`, and other branches to `develop`. Do not refresh the stable app with experimental code
merely because another channel received a fix. When the user requests multiple
channels, run the supported installer separately for each authorized channel.
Keep channel identities, data, permissions, and icon assets separate. Consult
`RELEASING.md` when present; it documents every channel identity.

Background verification examples for supported channels:

```sh
BROCCOLI_CHANNEL=public BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/verify.sh
BROCCOLI_CHANNEL=develop BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/verify.sh
BROCCOLI_CHANNEL=ai BROCCOLI_BACKGROUND_INSTALL=1 VERIFY_UNIVERSAL=1 zsh scripts/verify.sh
```

`BROCCOLI_BACKGROUND_INSTALL=1` selects background checks; it is not evidence that
the full native UI suite or visual acceptance checks ran. Do not launch an app
to close that gap without the requested install/run action or agreed test window.

When the user asks to build or run an app, use `scripts/install-local.sh` with the selected channel. A successful build must replace and relaunch that channel's installed copy; leaving a new app only in `build/` does not satisfy the request. Use `scripts/build-app.sh` by itself only when the user explicitly asks for a build without installation, or when another supported script invokes it internally. Documentation-only work does not need an install.

The installer must stop only the selected channel's processes launched from its Applications bundle and repository build bundle, including processes with launch arguments. It must not stop or replace the other app. After relaunch, verify that the selected executable comes from its `/Applications` bundle, that no matching build-directory process remains, and that installed and build executables have the same hash. Replacing a bundle on disk does not replace a process already running from that bundle.

## Release acceptance

- Develop and Stable releases both require passing relevant tests and
  performance gates. Automatic publishing does not waive permission, privacy,
  persistence, or signing checks.
- For external distribution, verify the selected channel's Developer ID signing,
  provisioning, notarization, stapled ticket, downloaded artifact, and Gatekeeper
  acceptance. Ad hoc local verification is not external distribution approval.
- Verify universal architecture and macOS 26 deployment targets. Runtime checks
  on macOS 26 and Intel remain separate from producing a universal binary.
- Exercise fresh installs and upgrades with isolated data. Verify channel-specific
  permissions, shortcuts, storage, and update behavior without resetting the
  development Mac's privacy permissions.
- Record visual and keyboard acceptance in an agreed desktop window. List any
  incomplete gate explicitly instead of declaring the candidate release-ready.
- Publish only the authorized channel and revision. Never delete published
  Stable downloads.

## Make changes without creating new problems

- Read the affected implementation, its callers, and its existing tests before editing.
- Keep the change about the requested behavior. Do not mix in unrelated cleanup.
- Preserve unrelated worktree changes. Never discard or include them just to make the diff tidy.
- Reuse the existing component, preference model, metric source, icon registry, or persistence path when it fits. Do not create a second way to do the same job.
- Add regression coverage for bug fixes and behavior changes when the behavior can be tested reliably.
- When changing stored data or preferences, preserve decoding compatibility and sanitization.
- Keep Swift concurrency boundaries intact. Do not add `@unchecked Sendable` without a real synchronization invariant and coverage for it.
- Do not edit generated content in `.build/`, `build/`, or release output directories.

Before finishing, inspect the nearby behavior most likely to have been affected. Passing compilation is not enough.

## Architecture that should stay true

- `BroccoliCore` must not depend on `BroccoliApp` or import AppKit or SwiftUI.
- Keep UI and application-lifecycle concerns in `BroccoliApp`.
- Put reusable domain behavior in `BroccoliCore` when it does not need UI or lifecycle state.
- Keep launcher geometry and appearance values in `LauncherThemeController.swift` and its metric types.
- Keep the live launcher and its Settings preview on the same measurements and rendering decisions.
- Fix shared Settings layout in the shared component rather than nudging one pane with local constants.

## The approved Settings baseline

The Settings UI currently on `main` is the approved design. A request to fix Settings behavior is not permission to restyle or restructure it.

- Keep the SwiftUI `Settings` scene in `BroccoliMain.swift`.
- Keep `BroccoliSettingsNativeSearchSplitView` as the active shell: a balanced `NavigationSplitView` with the sidebar permanently visible.
- Keep `SettingsNativeSearchSidebarView` and SwiftUI's native `.searchable(..., placement: .sidebar)`. Do not replace it with the unused custom search-field path or a different container without explicit approval.
- Keep the sidebar toggle removed, the existing section order and symbols, the navigation history behavior, and the geometry in `SettingsShellLayout`.
- Keep `SettingsDetailView` as the single router for General, Appearance, Search, Files, Calculator, Clipboard, Window Management, Actions, Permissions, and About.
- Keep update controls in About and permission controls in their existing panes. Do not move them as incidental cleanup.
- Do not change the deployment target to work around a visual bug. Prove which process and bundle are running, inspect saved window state, and compare the current UI before editing.

If a task truly needs a different shell, sidebar, search placement, pane order, window size, or shared component appearance, explain the visible change and get explicit approval first.

## macOS compatibility

- macOS 26 is the deployment floor. Do not change it without explicit approval.
- Keep `Package.swift`, `Support/Info.plist`, asset compilation, release verification, Homebrew metadata, and user-facing documentation aligned with that floor.
- Guard APIs introduced after macOS 26 with `#available` or an equivalent supported abstraction.
- Core behavior, keyboard use, accessibility, and readable presentation must work on every supported release.
- Release work must produce and verify a universal `arm64` and `x86_64` application.
- When compatibility code changes, test on the oldest affected macOS version when that machine or VM is available. If it is not available, say exactly what remains unverified.

## Performance

Do not accept a repeatable performance regression.

For performance-sensitive work, measure the affected path before editing and after the final implementation under equivalent conditions. Report median and p95 when the measurement is repeated. An optimization must improve the path it claims to optimize; unrelated work must not make that path measurably slower.

The current release benchmark checks these p95 ceilings:

- Search: 10 ms
- Calculator: 2 ms
- Clipboard filtering: 5 ms

Those are regression ceilings, not targets. Also consider activation, launcher presentation, keystroke-to-results latency, indexing, rendering, icon loading, clipboard monitoring, persistence, memory, and idle CPU when a change can affect them. If the relevant path is not measured yet, add a focused measurement when practical or disclose the gap.

## UI work

- Follow `DESIGN.md` and use the existing components and centralized metrics.
- Inspect the states touched by the change: empty and populated, selected and unselected, focused and inactive, disabled, error, permission denied, resized, and long content where applicable.
- Check Light and Dark appearances. Check Reduce Transparency and Increase Contrast when material or contrast changes.
- Verify keyboard navigation, focus restoration, Return and Escape, and useful accessibility labels.
- Compare the live launcher with its Settings preview whenever either rendering path changes.
- Say plainly when visual inspection was not performed. Automated tests do not replace that disclosure.

## Permissions on the development Mac

macOS privacy permissions cannot be granted by the app or a normal build script. Keep the production bundle identifier and local designated requirement stable so existing grants continue to identify Broccoli across rebuilds.

- Do not reset TCC permissions or change Privacy & Security settings unless the user explicitly asks for permission-onboarding testing.
- Test allowed, denied, not-requested, and unavailable states through the existing permission abstractions where possible.
- If the installed app needs a manual grant, open or identify the correct System Settings pane and report the remaining step. Never claim that a permission was granted automatically.

## Git and publishing

All Git mutations require the user's specific approval. This includes staging, committing, amending, merging, rebasing, tagging, creating or publishing branches, rewriting history, and pushing. Approval to edit files is not approval for any of those actions. Approval to commit is not approval to push.

When work is ready and Git actions are not yet authorized, leave it unstaged and
report intended files, checks, and a proposed commit subject. Obtain commit and
push authorization separately; an instruction explicitly requesting both covers
both operations. Existing authorization in the conversation persists.

### Pull request titles

- Use uppercase categories and a short, plain-language description:
  `CATEGORY (scope): Description`. Scope is optional except for releases.
- Categories: `RELEASE`, `FIX`, `FEATURE`, `SYNC`, `BUILD`, and `DOCS`.
  Do not use a `PERFORMANCE` category. Use `FIX` for bug fixes; `BUG` is for issue reports.
- Keep branch names lowercase (`develop`, `main`), descriptions in sentence
  case, and omit a trailing period. Avoid Conventional Commit prefixes in PR titles.
- A `develop` → `main` pull request names the destination and the Stable version
  it will publish: `RELEASE (main): Ship v0.1.3`.
- Keep synchronization titles simple, such as `SYNC: Align develop with main`.
- Show proposed titles and obtain approval before bulk renaming existing PRs,
  unless the user has already approved the replacements in the conversation.
- These are PR metadata conventions only. Preserve the Conventional Commit and
  recognized channel-merge message rules below; renaming a PR does not rewrite Git history.

### Commit messages

Every commit uses Conventional Commits, including commits the user asks for in casual words such as "fixed border and animation". Turn the request into this format rather than copying it verbatim.

```text
fix(launcher): Restore native selected text colors
```

- Subject: `type(scope): Description`, 50 characters or fewer in total, imperative mood, capital letter after the colon, and no trailing period. It should complete the sentence "If applied, this commit will …".
- Types: `feat` (new behavior), `fix` (bug fix), `perf` (measurable speedup), `refactor` (no behavior change), `docs` (documentation only), `style` (formatting only), `test` (tests only), `build` (scripts, packaging, signing), and `chore` (maintenance and merges).
- Scope is optional and names the area: `launcher`, `settings`, `search`, `calculator`, `clipboard`, `icons`, `window`, `release`, and similar. Keep one lowercase word.
- Use a self-explanatory subject with roughly four or five words after the prefix.
  Use subject-only messages by default, as requested by the user. Add a body only
  when explicitly requested; then separate it with a blank line and wrap at 72
  characters. Exact user-approved subjects take precedence over the length rule.
- Keep existing trailers such as `Co-authored-by:` at the end, after a blank line.
- A merge commit reads `chore: Merge <branch-name>` with a one-line body saying what it brings in.

When the user asks to reword existing commits, change only the messages. Preserve
each commit's author, author date, committer identity/date, tree, and parent
structure. Before an approved history rewrite, save recovery evidence outside
the working tree and verify every rewritten commit against it. Do not create
backup branches unless requested. Preserve names, emails, timestamps, time zones,
messages except those being reworded, and merge structure; explain unavoidable
hash changes. Use exact `--force-with-lease` expectations for any approved force
push, and never replace concurrent remote work.

For an approved branch rename, publish and verify the new remote branch before
removing the old remote name. Keep `main` as the default branch. Do not merge AI
code, alter repository visibility, or configure release automation as an
incidental part of branch administration.

The installed application may contain uncommitted work. If so, state that it is newer than GitHub and is not represented by a remote commit. Do not say a build is on GitHub until the exact commit has been pushed and the remote state has been checked.

Never bypass hooks or checks with `--no-verify`. Never commit secrets, credentials, local environment files, build products, or debug artifacts.

## What done means

Use focused checks while iterating. Before handing off:

| Change | Required finish |
| --- | --- |
| Source or app resources | `zsh scripts/install-local.sh` |
| User-visible UI | Install/relaunch plus visual and keyboard inspection |
| Performance-sensitive code | Baseline/after evidence plus install/relaunch |
| Build, signing, entitlements, bundle, or release work | Relevant full verification; universal verification for release work |
| Documentation only | Diff review and `git diff --check` |

Review the final diff for accidental changes, debug code, generated files, and unsupported claims. If a check cannot run, give the exact command, the blocker, and the remaining risk.

Finish with changed behavior and files, checks actually run, remaining gaps, and
Git status. If commit/push actions were authorized, report their exact results
and verify remote tips. Otherwise leave the work unstaged and provide a proposed
subject. Documentation and branch-only work must not trigger native app launches.
