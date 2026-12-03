# paseo-pet

A native macOS desktop companion for [Paseo](https://paseo.sh). It displays Codex pet sprites and mirrors live agent activity, permissions, and session state from a local Paseo daemon.

## Requirements

- macOS 13 or later
- Paseo desktop app or daemon running locally
- Xcode 16 or later (Swift 6) to build (the installer automatically uses `/Applications/Xcode.app`)
- Optional custom pets installed under `~/.codex/pets/`; the original Codex companion is included

## Install

```bash
./install.sh
```

This builds and installs `Paseo Pet.app` to `~/Applications`. To install in another directory, pass it as the first argument:

```bash
./install.sh /Applications
```

To update, pull the latest code and rerun the same install command.

To start Paseo Pet automatically, add the installed app in **System Settings → General → Login Items**.

## Run

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift run
```

By default, Paseo Pet connects to `ws://localhost:6767/ws` and authenticates with the matching local daemon's `~/.paseo/local-credential`. It rereads that token after a daemon restart. Set `PASEO_HOME` or `PASEO_PORT` for a custom local daemon. An explicit `PASEO_PASSWORD` overrides local authentication; a password saved from the menu is the fallback. Saved passwords remain in `~/Library/Application Support/PaseoPet/daemon-password` with private permissions. Connection failures appear in the pet card and menu, with a reconnect action.

## Features

- Native AppKit/SwiftUI process with a transparent always-on-top window
- Codex v1/v2 spritesheets and v2 look-direction frames
- Agent-state animation and live tool activity, including Pi and other Paseo plugin providers
- Codex-sized activity cards, original SVG icons, CSS fallback material, and source-verified stack geometry
- Expandable, scrollable notifications and a draggable corner count badge
- Inline card replies with Enter/Shift+Enter/Escape, retry, and draft preservation on failure
- Expandable permission details, all supplied action buttons, and confirmed send/stop/approval results
- Quick Chat with an explicit conversation picker and session deep links
- Pet selection, sizing, multi-display dragging, Option-release snapping, and position persistence

## Build

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

## Visual preview

Run `swift run PaseoPet --preview` with the Xcode environment above to show labeled sample activity without connecting to Paseo. Add `--dark`, `--expanded`, or `--collapsed` to inspect those states.

Codex source contracts, 372 generated layout comparisons, and remaining rendering differences are documented in [docs/codex-reference.md](docs/codex-reference.md). Authentication and RPC details are in [docs/paseo-protocol.md](docs/paseo-protocol.md). Structured questions currently open Paseo for answering; the pet does not fabricate an approval response for them.

## License

The message data model evolved from [OpenPetsKit](https://github.com/alterhq/OpenPetsKit), distributed under the MIT License. See `LICENSES/OpenPetsKit-MIT.txt`. The original Codex artwork has separate ownership; see [LICENSES/Codex-assets.md](LICENSES/Codex-assets.md).
