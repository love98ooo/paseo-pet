# Paseo Pet — Design

Paseo Pet is a native macOS companion for Paseo. It renders a Codex-compatible pet in a transparent always-on-top window and reflects live agent state from the local Paseo daemon.

## Architecture

```text
AppDelegate
├── PetWindow
│   └── SpriteView
├── MessagePanelWindow
│   └── PetMessagePanelView (SwiftUI hosted in AppKit)
├── QuickChatWindow
├── SpriteEngine
├── LookTracker
└── DaemonConnection ── WebSocket ── Paseo daemon
```

The app uses Apple frameworks only: AppKit, SwiftUI, Foundation, QuartzCore, and CoreGraphics.

## Data flow

`DaemonConnection` connects to `ws://localhost:6767/ws`, performs the Paseo hello handshake, subscribes to active agents, and maps updates into three UI channels:

- Agent lifecycle → aggregate pet animation and per-session message bubble
- Tool timeline → one in-place activity bubble
- Permission requests → actionable waiting bubble

All session RPCs use the Paseo session envelope. Authentication uses `hello.auth`, preferring an explicit `PASEO_PASSWORD`, then the matching local daemon's rotating credential, then the pet's saved password. The hello advertises `all_providers` so Pi conversations are discoverable. Connection state is visible in the menu and failure card; generation guards isolate stale sockets and correlated requests wait for confirmation. See `docs/paseo-protocol.md`.

## Pet animation

`PetCatalog` includes the original Codex companion and scans `~/.codex/pets/`. ImageIO validates spritesheet dimensions and `SpriteView` crops eight columns and either nine rows (v1) or eleven rows (v2), from the image's top-left.

Unconfigured size is 112 × 121 points. Configured widths round within 80–224, with height rounded upward at the 192:208 aspect ratio. Idle frame durations are [1680, 660, 660, 840, 840, 1920] ms. Non-idle animations play three times before entering slow idle; a directional override persists until release or reversal. Drag overrides hover, and hover overrides session state. V2 look frames (rows 9–10) apply only in effective idle/running/waving states. The gaze resolver prioritizes quick-chat caret, reply caret, then computer-use cursor; this app supplies both editor carets. Reduced motion holds one frame.

## Windows

### PetWindow

A transparent borderless nonactivating `.statusBar` panel containing the sprite. Saved size is applied before restoring position. Crossing 4 points on either axis updates both direction anchors; vertical movement preserves the current horizontal animation. Multi-display dragging can cross screen edges until release. Bounds retain the work-area top/sides and extend to the display bottom with an 8-point reserve. Option-release selects one of six edge positions and follows the source's 220/26 spring. The voice-orb release impulse is not used for sprite pets.

Clicking the pet activates Paseo. Clicking a session bubble opens the existing Paseo agent deep link:

```text
paseo://h/<serverId>/agent/<agentId>
```

### MessagePanelWindow

A nonactivating transparent panel centered on the pet with a 12-point visible gap, flipping above/below to fit the screen. Cards are 330 points wide, at least 56 high, with 32-point corners and 13/16 typography. The material follows Codex's CSS fallback palette, inset highlights, outline, and shadow. Its private native glass compositor is not reproduced.

- Stable thread IDs update bubbles in place; all active sessions remain reachable in the expanded scroll view
- Three explicit states: collapsed (1), stacked (2), and expanded (3)
- The corner interaction button moves 1 → 2, 2 → 1, and 3 → 2; clicking a stacked message moves 2 → 3
- Two backplates scale to 94% / 86% with 8 / 16 point bottom offsets; expanded cards have an 8-point gap
- Hover reveals original SVG actions without changing stack state; wheel gestures lock their initial intent, with a 32-point threshold and 180 ms reset
- A collapsed stack stays hidden across updates while its badge/count refresh
- The 24-point badge starts at the pet's top-right and can be dragged to any corner
- Pointer passthrough excludes the panel's transparent outer area

Permission details expand independently and all provided actions remain visible. Running session actions appear on hover; the stacked multi-card view suppresses normal controls until expanded. Reply opens one multiline editor keyed by card and turn; Enter submits, Shift+Enter inserts a line, and Escape discards it. Failures retain the draft, and an old response cannot close a newer editor. Stop and permission decisions wait for daemon confirmation and display failures. Source evidence, remaining rendering differences, and headless verification commands are in `docs/codex-reference.md`. The tests compare 300 overlay and 72 stack layouts against outputs of the extracted original JavaScript functions.

### QuickChatWindow

A compact composer with a conversation picker. It sends to the selected agent, waits for acceptance, retains input on failure, and never silently retargets an existing draft if a conversation disappears. Opening it closes inline Reply; opening Reply hides Quick Chat.

## State mapping

| Paseo state | Pet animation | Bubble indicator |
|---|---|---|
| running | running | loading text, no status glyph |
| pending permission | waiting | danger exclamation circle; warning-colored badge |
| error | failed | danger exclamation circle |
| requires attention | review | green check |
| idle / closed without attention | idle | removed |

Pet animation uses the highest-priority active session: waiting, failed, running, review, idle. Closed conversations with unread attention can still produce review cards.

## Persistence

- Pet position, selected pet, size, badge corner, and first-awake state: `UserDefaults`
- Daemon password: `~/Library/Application Support/PaseoPet/daemon-password` (`0700` parent directory, `0600` file)

## Security

- The default WebSocket target is localhost.
- Credentials are not written to project files or logs.
- The local credential file is readable only by the current macOS user account.
- Pet assets are read from the app bundle and `~/.codex/pets/`.
- No telemetry or updater is included.
