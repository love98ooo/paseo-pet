# Codex reference assets

`Sources/PaseoPet/Resources/codex.webp` is the unmodified original Codex companion spritesheet from the user's local Codex Mac reference, version 26.1120.50957:

```
codex-mac/extracted/app/webview/assets/codex-spritesheet-v6.922b99db4b.webp
```

The artwork belongs to OpenAI and its respective rightsholders. It is included for the requested local visual reproduction. This repository's MIT license does not grant rights to this artwork. No separate redistribution license for the image was present in the supplied reference.

`Sources/PaseoPet/CodexIcon.swift` contains paths translated from the reference's original SVG assets by `scripts/extract-codex-icons.py`: exclamation circle, check circle, reply, stop, badge chevron, request-expansion chevron, and dismiss cross. These paths are derived artwork covered by the same attribution above; the repository's MIT license does not grant rights to them. Source modules are `Quid`, `tUff`, `GCsp`, and `LOPj` under the reference's `recovered/` tree.

The Swift interaction and layout implementation is newly written. Source module names, parameters, verification, and remaining differences are documented in `docs/codex-reference.md`.
