# Rules for agents

Broccoli is a native Mac launcher for macOS 26 and later, for Apple silicon and
Intel. This file says how to work. `DESIGN.md` says what the app looks like and
how it behaves. `RELEASING.md` says how versions and releases work.

These rules apply to every branch. When two rules seem to conflict, the user's
words in chat win, then section 1, then the rest of this file.

## 1. The rules that always apply

1. **Keep the Mac usable.** No desktop automation, no simulated keyboard or
   mouse, and don't bring apps or windows to the front (section 4).
2. **No Git changes without the user's yes.** That includes staging, committing,
   pushing, merging, tagging and releases. Approval covers one action (section 7).
3. **Never build for installation or install unless the user asks.** Asking to
   fix something isn't asking to install it (section 6).
4. **Ask before any visible design change.** The Settings UI on `main` is the
   approved design. A behavior fix isn't permission to restyle it (section 2).
5. **No performance regressions.** Measure before and after, and paste the numbers
   (section 5).
6. **Stay on macOS 26 and universal.** Don't change the deployment floor. Release
   builds are `arm64` and `x86_64`.
7. **Report honestly.** Say what you checked, what you didn't, and what is a
   guess (section 9).

## 2. Design authority

- Read `DESIGN.md` before changing anything a user can see or interact with.
- Show mockups before building. Build only what the user approved.
- Keep the live launcher and its Settings preview on the same measurements and
  rendering code. The preview must not become a second approximation.
- Launcher geometry and appearance values live in `LauncherThemeController.swift`
  and its metric types. Fix shared Settings layout in the shared component, not
  with local constants in one pane.

### The approved Settings shell

Keep these unless the user approves a change:

- The SwiftUI `Settings` scene in `BroccoliMain.swift`.
- `BroccoliSettingsNativeSearchSplitView`: a balanced `NavigationSplitView`
  with the sidebar always visible and no sidebar toggle.
- `SettingsNativeSearchSidebarView` with native
  `.searchable(..., placement: .sidebar)`.
- The section order and symbols, navigation history, and the geometry in
  `SettingsShellLayout`.
- `SettingsDetailView` as the single router for every pane. Update controls stay
  in About. Permission controls stay in their panes.

Don't change the deployment target to work around a visual bug. First prove
which process and bundle are running and check saved window state.

## 3. How to change code

1. **Look first.** Run `git status -sb`. Read the code, its callers and its
   tests. Say what will change and what must stay. Uncommitted and untracked
   files may be the only copy of the user's work. Never discard them, and never
   switch branches while the worktree is dirty.
2. **Find the owner.** Use the map below. Don't add a second path for something
   that already has one.
3. **Make the smallest complete change.** Leave unrelated work alone. Don't mix
   in cleanup.
4. **Write a test that reproduces the bug** before you fix it, when it can be
   tested reliably. Check the behavior next to the change as well.
5. **Review the final diff** for debug code, generated files and claims you
   can't support.

### Where things live

| Area | Start here | Keep true |
|---|---|---|
| App launch | `BroccoliMain.swift`, `AppDelegate.swift` | SwiftUI owns the app and Settings. The launcher is an AppKit panel. The placeholder SwiftUI launcher window stays suppressed. |
| Launcher state | `LauncherCoordinator.swift`, `LauncherModeController.swift` | One coordinator owns query, modes, selection and execution. |
| Launcher window | `LauncherPanelController.swift`, `LauncherThemeController.swift` | AppKit owns the search field, rows, keys, geometry and materials. |
| Search | `BroccoliCore/SearchEngine.swift`, `SearchModels.swift`, `SearchNormalizer.swift` | Deterministic and UI-independent. Raw queries are never stored. |
| Apps and System Settings | `ApplicationCatalogService.swift`, `SystemSettingsCatalogService.swift`, `SystemSettingsIconResolver.swift` | Discovery is incremental. Use native artwork through the existing icon path. |
| Files | `FileSearchService.swift`, `ApplicationDiscoveryPolicy.swift` | Explicit and bounded. Never expose excluded or inaccessible locations. |
| Calculator | `BroccoliCore/CalculatorEngine.swift` | Runs on device. Only a dated currency snapshot is downloaded. A stale rate is never shown as current. |
| Clipboard | `ClipboardMonitor.swift`, `ClipboardKeyProvider.swift`, `BroccoliCore/ClipboardPersistence.swift` | Encrypted, retention-bounded, fails closed. Keep sensitive-content and ignored-app exclusions. |
| Actions and permissions | `ActionRegistry.swift`, `ActionExecutor.swift`, `AutomationPermission.swift`, `WindowManagement.swift` | Policy, permission checks and execution stay separate. A denied permission never becomes an attempted action. |
| Preferences | `AppPreferences.swift`, `PreferenceModels.swift`, `BroccoliCore/Persistence.swift` | Old stored values still decode. Sanitize invalid values instead of crashing. |
| Settings | `Settings/BroccoliSettingsView.swift`, `SettingsDetailView.swift`, `NativeSettingsComponents.swift` | The shell owns navigation and search. Panes own only their own state. |
| Preview | `LauncherPreviewRenderer.swift`, `LauncherInteractivePreview.swift` | Uses production measurements and rendering. |
| Channel identity | `AppIdentity.swift`, `scripts/release-channel.sh` | The channel is chosen at build time, never from a Git branch at runtime. |
| Updates | `Settings/Panes/AboutSettingsPane.swift` | Background checks stay quiet. Downloading and installing need consent. |

### Architecture

- `BroccoliCore` never imports AppKit or SwiftUI or depends on `BroccoliApp`.
- Keep Swift concurrency boundaries. Don't add `@unchecked Sendable` without a
  real synchronization invariant and a test for it.
- Guard APIs newer than macOS 26 with `#available`.
- Never edit `.build/`, `build/` or release output.

## 4. Keep the Mac usable

The user works on this Mac while agents run.

- Work in the background: edit files, compile, read logs, and run tests that
  don't open windows or capture input.
- No computer control, simulated input, AppleScript UI scripting or foreground
  activation.
- Read a test command before running it. AppKit and SwiftUI tests can take
  keyboard focus even from a terminal.
- If a desktop check is needed, finish all background work first, then ask for
  a short agreed time. Stop when the user starts using the Mac again.
- If input is disturbed, stop only the process this task started. Don't kill
  other apps or reset privacy permissions.

| Command | Use |
|---|---|
| `zsh -c 'source scripts/select-xcode.sh && swift build'` | Background. Compiles only |
| `zsh -c 'source scripts/select-xcode.sh && swift test --filter <Name>'` | Background, if `<Name>` is in the background list in `scripts/verify.sh` |
| `BROCCOLI_BACKGROUND_INSTALL=1 zsh scripts/verify.sh` | Background. Background-safe tests, performance gates, build and bundle checks |
| `zsh scripts/run-benchmark.sh` | Background. Performance gates |
| `swift test` with no filter, `zsh scripts/verify.sh` | **Not background.** The full suite sends key events. Run only in an agreed desktop time |
| `zsh scripts/install-local.sh` | Replaces and relaunches the app. Only when the user asks |

## 5. Performance

Don't accept a performance regression you can repeat.

- **Before and after:** run `zsh scripts/run-benchmark.sh` on the unchanged code
  and again on the final code. Paste both outputs in your report.
- The benchmark only covers these BroccoliCore paths. Its p95 limits:

  | Path | p95 limit |
  |---|---|
  | Search, 10,000 entries | 10 ms |
  | Calculator | 2 ms |
  | Clipboard filtering, 1,000 items | 5 ms |

  These limits catch regressions. They aren't targets.
- **Not measured:** opening the launcher, keystroke to results, icon loading,
  panel rendering, indexing, clipboard monitoring, memory and idle CPU. If your
  change touches one of these, say **"performance unverified for <path>"** in the
  report. Never write "no regression" for a path nothing measured.
- An optimization must make the path it claims faster, with numbers. Report
  median and p95.
- Keep diagnostics and logging out of hot paths.

## 6. Builds and installation

- Compiling and background verification are always allowed.
- Install only when the user asks, using `zsh scripts/install-local.sh` for the
  channel they asked for. `main` builds Broccoli (`public`). Every other branch
  builds Broccoli Develop (`develop`). Override it with `BROCCOLI_CHANNEL`.
- An install must replace and relaunch that channel's app in `/Applications`.
  Leaving a new app only in `build/` doesn't count. Afterwards, confirm that:
  - the running executable is from `/Applications`;
  - no build-directory process is left;
  - the installed and built executables have the same hash.
- Never touch the other channel's app, data or permissions. Each channel has its
  own bundle ID, preferences, storage, clipboard keys, permissions and signing.
  Never copy data between them.
- Keep the bundle identifier and signing requirement stable so existing
  permissions keep working. Don't reset TCC or change Privacy & Security. If a
  permission needs a manual grant, name the System Settings pane and say so.
- The installed app may contain uncommitted work. If it does, say it's newer
  than GitHub.

## 7. Git, commits and releases

**Ask first, by name, for each action:** staging, committing, amending, pushing,
merging, rebasing, tagging, creating branches, changing `series`, opening a
release PR, or running the release workflow. A yes for one doesn't cover the
next. Asking to commit isn't asking to push, unless the user asks for both.

- Work goes **directly to `develop`**. A `develop` → `main` PR ships it as
  Stable. **Nobody commits to `main`.** After a fix reaches `main`, merge `main`
  back into `develop` (`chore: Merge main`).
- Never force push, delete `main` or `develop`, skip hooks with `--no-verify`,
  or bypass branch protection.
- Every product push to `develop` publishes a prerelease. Run the relevant tests
  before pushing.
- When work is ready but not approved, leave it unstaged. Report the files, the
  checks and a proposed commit subject.
- Never commit secrets, local environment files, build products or debug
  output.

### Commit messages

Conventional Commits, subject only, 50 characters or fewer, imperative, capital
letter after the colon, no trailing period:

```text
fix(launcher): Restore native selected text colors
```

Types: `feat`, `fix`, `perf`, `refactor`, `docs`, `style`, `test`, `build` and
`chore`. Scope is one lowercase word such as `launcher`, `settings`, `search` or
`release`. Add a body only when the user asks. Keep trailers such as
`Co-authored-by:` at the end.

### Pull request titles

`CATEGORY (scope): Description`. Categories are `RELEASE`, `FIX`, `FEATURE`,
`SYNC`, `BUILD` and `DOCS`. A release PR is `RELEASE (main): Ship vX.Y.Z`.

### Releases

Agents track versions and releases so the owner doesn't have to. When work is
heading for users, preview the next version with
`python3 -B scripts/versioning.py --branch develop`, then say what will ship and
which number it gets. How to choose the version bump, what triggers a release,
and how to recover a failed one are all in `RELEASING.md`.

## 8. Evidence

- A clean compile or passing tests don't prove that the launcher looks right,
  keeps focus, or responds to keys. Changing a test to match new code proves
  nothing.
- Prove the failure on the unchanged code before claiming a fix.
- Background verification isn't the full native suite or a visual check. A UI
  change without an agreed desktop check is an **unverified candidate**. List
  what still needs checking:
  - Light and Dark, and Reduce Transparency and Increase Contrast when material
    or contrast changed;
  - empty, populated, selected, disabled, error, permission-denied and
    long-content states;
  - keyboard navigation, Return, Escape, focus restoration and accessibility
    labels;
  - the live launcher compared with its Settings preview.
- Don't raise timeouts to get a pass.

## 9. Reporting

- Keep it to a few short paragraphs in plain words.
- List separately:
  - what changed;
  - the commands that ran and their results;
  - the benchmark numbers before and after;
  - what you didn't check and why;
  - Git status.
- Never skip the deciding check without saying so. If a check couldn't run,
  give the command, the blocker and the remaining risk.
- Mention any change to `DESIGN.md`, uncommitted work, and an installed app
  that is newer than GitHub.
