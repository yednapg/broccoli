# Broccoli

A fast, keyboard-first launcher for macOS. Search apps, files, and settings, do math and currency conversion, browse clipboard history, and run actions without leaving the keyboard.

Requires macOS 26 or later. Universal build for Apple silicon and Intel.

## Download

Get the latest build from [Releases](https://github.com/yednapg/broccoli/releases).

| App | Branch | Release |
| --- | --- | --- |
| **Broccoli** | `main` | Stable, published on every product change merged to `main` |
| **Broccoli Develop** | `develop` | Prerelease, published on every product change pushed to `develop` |

Both apps can be installed side by side, and each has its own settings, data, and permissions. Updates arrive through Sparkle, and nothing installs without your consent.

## Build from source

Requires Xcode 27 or later (Swift 6.3).

```sh
git clone https://github.com/yednapg/broccoli.git
cd broccoli
zsh scripts/install-local.sh        # build, install to /Applications, and relaunch
```

Other common tasks:

```sh
zsh -c 'source scripts/select-xcode.sh && swift test'   # all tests
zsh scripts/run-benchmark.sh                            # performance gates
zsh scripts/verify.sh                                   # build and verify without installing
```

The branch picks the app. `main` builds Broccoli, and any other branch builds Broccoli Develop. Set `BROCCOLI_CHANNEL=public|develop` to override it. Local builds are signed ad hoc, and Clipboard History stays in memory until you quit.

## Project layout

| Path | Contents |
| --- | --- |
| `Sources/BroccoliCore` | Search, calculator, persistence (no UI) |
| `Sources/BroccoliApp` | AppKit launcher, SwiftUI Settings, permissions, actions |
| `Tests/` | Core and app tests |
| `scripts/` | Build, verify, install, and release tooling |

## Contributing

Open pull requests against `develop`. [`DESIGN.md`](DESIGN.md) describes how the app should look and behave, and [`AGENTS.md`](AGENTS.md) describes engineering conventions. Releases are automated; see [`RELEASING.md`](RELEASING.md).

## License

Copyright © 2026 Gaurav Pandey. Licensed under [GPL-3.0](LICENSE). Bundled [Sparkle](https://sparkle-project.org) is MIT-licensed (`Support/ThirdParty/Sparkle-LICENSE.txt`).
