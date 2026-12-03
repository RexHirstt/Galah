# Architecture

Galah is a single Swift executable (AppKit + SwiftUI) with a React UI shown in a `WKWebView`.

```
 hotkey ──► Hotkey (CGEventTap) ──► AppDelegate state machine ──► Recorder (AVAudioEngine, 16 kHz)
                                          │                              │ level
                                          │                              ▼
                                          │                         Overlay (SwiftUI pill)
                                          ▼
                                   Transcriber (FluidAudio / Core ML)
                                          │ text
                                          ▼
                     TextCleanup ──► Paster (clipboard + ⌘V) ──► Store (SQLite + WAV)
                                                                     │
               ModelManager ──► Hugging Face                         ▼
                     │                                 Bridge ◄──► web/ (React, pf:// scheme)
                     └───────────────────────────────────┘
```

## Source map (`Sources/Galah`)

| File | What it does |
|---|---|
| `App.swift` | Entry point and `AppDelegate`: permissions, the hotkey state machine (idle → recording → locked → busy), the menu bar item and model loading |
| `Hotkey.swift` | A `CGEventTap` that watches one modifier key, plus Space while that key is held |
| `Recorder.swift` | Captures the microphone, converts it to 16 kHz mono Float32 and reports the loudness level. Also writes WAV files |
| `Transcriber.swift` | An actor that wraps FluidAudio's `AsrManager` |
| `Models.swift` | The model catalogue, custom Hugging Face models, `ModelManager` (download, delete, load) and a small Hugging Face Hub client |
| `Overlay.swift` | The floating pill: a borderless, click-through `NSPanel` hosting SwiftUI |
| `Paster.swift` | `TextCleanup` (spoken replacements, capitalisation) and pasting through the clipboard and a synthetic ⌘V |
| `Store.swift` | SQLite history and audio files |
| `Config.swift` | Settings as JSON, logging, sounds |
| `WebUI.swift` | The window, the `pf://` scheme handler and `Bridge`, which turns app state into JSON and page commands into actions |

## Native ⇄ web bridge

- **Swift → page:** `window.__pf({type, data})`, where `type` is `state`, `dictations`, `navigate` or `toast`.
  State pushes are coalesced to at most one every 100 ms.
- **Page → Swift:** `webkit.messageHandlers.pf.postMessage({cmd, ...args})`. The command list is in `Bridge.handle`.
- The page is served from `Resources/web` via the private `pf://` scheme. Its CSP limits everything to `'self'`,
  so the UI can't load anything from the network.

## Models

- **Built-in** models are FluidAudio `AsrModelVersion`s. FluidAudio downloads them into
  `~/Library/Application Support/FluidAudio/Models/<name>`.
- **Custom** models are any public Hugging Face folder with a Parakeet Core ML export. `HuggingFace.download` lists the
  folder with the Hub API, downloads only the Core ML and JSON files into a hidden `.partial` folder, compiles
  `.mlpackage` files that have no `.mlmodelc` twin, then moves the result into place. They're loaded with
  `AsrModels.loadLocal(from:version:)`. Path components from the API are checked, so a repo can't write outside its folder.
