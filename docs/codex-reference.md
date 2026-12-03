# Codex desktop-pet reference

Reference checkout: `/Users/liaocai1/Projects/github/codex-mac`, recovered Codex Mac **26.1120.50957**. Paths below are relative to that checkout. The implementation remains a native macOS companion for the Paseo daemon.

## Source contracts

| Surface | Contract | Evidence |
| --- | --- | --- |
| Sprite | 8 columns; 192 × 208 cells; v1 has 9 rows, v2 has 11 | `recovered/webview_assets_async__49792/module-FPUb.js` |
| Size | Unconfigured: 112 × 121 pt. Configured widths round to integers within 80–224; height uses `ceil(width × 208 / 192)`, so explicitly configured 112 is 122 high | `extracted/app/.vite/build/early-bootstrap-916-5cf181a62de3d3c8.js`, `hd`, `hy` |
| Initial position | Bottom-right of the work area, 24 pt from each edge | bootstrap `hp` |
| Idle | [1680, 660, 660, 840, 840, 1920] ms | `module-FPUb.js`, `p`, `h`, `m` |
| Directional animation | Eight frames: seven × 120 ms, then 220 ms. Three cycles (3180 ms), followed by slow idle. The drag override remains active; only a direction change restarts it | `module-FPUb.js`, `m`; `recovered/webview_assets_async__898589/module-xJjI.js`, `x` |
| State priority | Transient drag, then hover jump, then session state. Gaze applies only in idle/running/waving. Reduced motion holds a single frame but does not override eligible gaze | `module-xJjI.js`, `x` |
| Gaze | Quick-chat caret → reply caret → computer-use cursor. No ordinary mouse fallback, timeout, or distance cap. Sixteen clockwise directions with a one-pixel radial dead zone | `recovered/webview_assets_async__268134/module-Quid.js`, `iN`; `module-FPUb.js`, `I` |
| Drag threshold | Either axis reaching 4 pt updates both direction anchors. Pure vertical movement does not choose a horizontal animation. Mouse-up can establish a drag even without a prior move event | `module-Quid.js`, `lY`, `lQ`, `lz` |
| Pointer capture | Capture belongs to the outer wrapper; hover belongs to the inner mascot. First captured move exits inner hover; release restores hover at the final pointer position | `module-Quid.js`, outer `motion.div` and inner mascot |
| Displays | Select using requested pet center. macOS multi-display movement may cross an edge until release. Clamp to work-area top/sides and full-display bottom + 8 pt | bootstrap `hA`, `hB`, `getLayoutForDisplay`, `endDrag` |
| Option release | Select top/bottom and left/center/right by pointer position; 16 pt work-area inset. Center uses the display center. Spring stiffness 220, damping 26; dt capped at 32 ms; settle at ≤0.5 pt and speed <10, or 1000 ms | bootstrap `hG`, `hJ`, `getPetSnapAnchor`, `animatePresentationTo` |
| Card | 330 pt wide, minimum 56 high, circular radius 32; horizontal padding 16, vertical padding 12; title/subtitle 13 pt with 16 pt lines | `recovered/webview_assets_async__976185/module-DBCl.js`; `module-Quid.js`; `extracted/app/webview/assets/async/abcf46e4d120.css` |
| Status glyphs | Original 16 pt exclamation **circle**, rendered with the danger token; original 16 pt green check circle. Loading has no status glyph | `module-Quid.js`, `am`; `module-tUff.js` |
| Actions | Original reply SVG at 20 pt, stop SVG canvas at 28 pt; circular buttons 32 pt, gap 8, trailing inset 16. Gray activity-control colors come from the default theme. Dismiss is a 12 pt stroked cross inside a 20 pt button | `module-Quid.js`, `av`, `ie`; `recovered/webview_assets_async__972521/module-Sm6l.js` |
| Text fade | 64 pt ramp; transparent right inset 52 pt for one control, 92 for two, on a mask 16 pt wider than text | `abcf46e4d120.css`, `.activityPill*` |
| Loading shimmer | 5 s; 48 steps during the first 40%; background position −100% → 250%; background size 50% × 200%; light contrast `#ffffff5c`, dark `#00000047` | `abcf46e4d120.css`; `4ff0598cbb79.css` |
| Stack | Backplates scale to .94/.86, bottom offsets 8/16 pt; expanded gap 8. Cards retain their identities while rectangles change | `recovered/webview_assets_async__976185/module-hhTi.js`, `jN`, `dw` |
| Stack spring | Mass 1, stiffness 720, damping 37.7 | `module-hhTi.js` |
| Badge | 24 pt, default top-end. Bottom-end has a **28 pt right inset**. Original 20 × 21 SVG fits an 18 × 18 viewport preserving aspect ratio. Placement below the pet rotates it 180° | `module-xJjI.js`, `y`, `w`; `recovered/webview_assets_async__366996/module-GCsp.js`; `module-Quid.js` |
| Wheel | First event locks expand/collapse/scroll intent. Threshold 32 pt; gap >180 ms starts a new gesture. An overflowing list scrolls instead of collapsing | `module-Quid.js`, wheel handler |
| Tray layout | Visible gap 12 pt; horizontal inset 16, vertical inset 12. Candidate score = overflow penalty +32 if not preferred −96 if on previous side. Ordinary viewport is 384 × 400; a 121 pt pet leaves 235 pt maximum tray height | bootstrap measured overlay layout, `hR`, `hL`, `hO`, `hj` |

The ordinary pet has no release throw, tilt, squash, or up/down running row. Velocity-based release impulses belong to the voice orb. The Option snap is a separate explicit gesture.

## Verification

`scripts/extract-codex-layout-fixtures.mjs` extracts only pure layout functions into an isolated JavaScript context. It imports no Codex app code and starts no application. Its checked-in output contains source SHA-256 hashes, **300 overlay cases** and **72 stack cases**, including negative display coordinates, half-pixel rounding, edges, scrolling, and previous placement. `CodexSourceGeometryTests` compares the Swift geometry with those outputs.

Other headless tests cover animation cycles and override persistence, gaze priority and all direction boundaries, vertical/diagonal dragging, final-release coordinates, capture cancellation, multi-display constraints, wheel intent, badge position, size rounding, and Option snap dynamics. Tests advance animation frames directly rather than waiting for wall-clock timers.

```sh
node scripts/extract-codex-layout-fixtures.mjs /Users/liaocai1/Projects/github/codex-mac Tests/PaseoPetTests/Fixtures/codex-layout.json
python3 scripts/extract-codex-icons.py /Users/liaocai1/Projects/github/codex-mac Sources/PaseoPet/CodexIcon.swift
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build -c release
```

This verification runs no GUI and does not install, launch, or control Codex or the desktop pet.

## Rendering and integration limits

The default sprite is copied byte-for-byte. The seven SVG glyphs are translated directly into Swift paths, retaining their coordinates, fill rules, stroke widths, and SVG aspect-ratio behavior. See `LICENSES/Codex-assets.md`. Custom sprites under `~/.codex/pets/` remain available. ImageIO checks dimensions and crops cells from the top-left.

Cards use Codex's CSS fallback material: white / `#202020` at `230/255` opacity, highlights, outline, and shadow. Codex requests non-adaptive regular glass through a private native bridge. Public AppKit glass does not establish equivalent compositor behavior; private glass equality remains unresolved.

Geometry comparisons establish source-level numeric equivalence for the ordinary pet without the optional voice, quick-chat control row, or docked picture-in-picture layout. They do not establish pixel identity of SwiftUI/CoreText versus Chromium, wall-clock scheduling, native glass, or clipped transitions while the native window resizes. No screenshot or live-runtime comparison was performed in this source-only pass.

Paseo retains its own session and permission protocol and quick-chat window. Inline card replies now use the card's explicit agent ID, retain drafts on failure, isolate stale completions, and supply the reply caret to gaze tracking. Quick Chat has an explicit conversation picker and supplies its caret too. Permission cards expand independently and render all provided actions. Structured questions still open Paseo for answering; computer-use cursor input remains unconnected. Private glass, mute/swipe behavior, and the full set of Codex request-specific renderers are not implemented, so this is not a complete Codex UI clone.

The later Paseo integration pass uses proper local-token authentication and advertises plugin-provider support. It adds correlated send/stop/permission results and connection failure feedback; see `paseo-protocol.md`. Live verification targets Paseo Pet only and does not launch or control Codex.
