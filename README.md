<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Galah icon: three white crest feathers on pink">
</p>

<h1 align="center">Galah</h1>

<p align="center"><b>Hold a key, speak, let go.</b><br>Your words are typed into whatever app you're using.</p>

<p align="center"><a href="https://rexhirstt.github.io/Galah/">Website</a> · <a href="#install">Install</a> · <a href="https://github.com/RexHirstt/Galah/releases">Releases</a></p>

Galah is a small macOS dictation app, named after the pink-and-grey Australian cockatoo. Speech is transcribed **on your Mac** by NVIDIA's
Parakeet models running on the Apple Neural Engine through [FluidAudio](https://github.com/FluidInference/FluidAudio).
No account, no cloud and no audio ever leaves the machine. The only network use is downloading a model from Hugging Face the first time you pick it.

<!-- TODO: add a screenshot or short GIF of the pill and the window: docs/screenshot.png -->

## Features

- **Push to talk:** hold **fn** (or another key you choose), speak, release. The text is pasted where your cursor is.
- **Hands-free:** double-tap the key, or press Space while holding it, to keep listening. Press the key again to stop.
- **A small floating pill** above the Dock with a live waveform while you talk, a shimmer while transcribing, and a check when the text is in.
- **History:** search, replay, copy or delete past dictations. Everything is stored locally in SQLite.
- **Models from Hugging Face:** pick from built-in Parakeet variants (multilingual, English, small, Japanese, filler-word removal), or paste any public Hugging Face repo that contains a Parakeet Core ML export.
- **Spoken formatting:** say "new line" or "new paragraph".
- **Fast:** a few seconds of speech typically transcribes in well under a second on Apple Silicon.

## Requirements

- macOS 14 Sonoma or later, Apple Silicon recommended
- To build from source: Xcode 16 or later (Swift 6) and Node.js 18+

Some models (Bark 3.0, Phonon-2) need macOS 15.

## Install

Paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/RexHirstt/Galah/main/install.sh | bash
```

The script downloads the latest [release](https://github.com/RexHirstt/Galah/releases), checks its
checksum and puts it in `/Applications`. Then it opens the app. The first launch downloads the
default speech model (about 460 MB). [Read the script](install.sh) before you run it, if you like. It's short.

Release builds are for **Apple Silicon**. On an Intel Mac, [build from source](#build-from-source).

To update, run the same command again. To uninstall (your history is kept):

```bash
curl -fsSL https://raw.githubusercontent.com/RexHirstt/Galah/main/install.sh | bash -s -- --uninstall
```

<details>
<summary>Why a script and not a .dmg?</summary>

Galah isn't signed with a paid Apple Developer ID, so macOS blocks a downloaded `.dmg` with an
"unidentified developer" warning. Files fetched with `curl` aren't quarantined, so Gatekeeper doesn't check them
and the app opens normally. The release build is already ad-hoc signed, so nothing is signed on your Mac.
</details>

### Build from source

```bash
git clone https://github.com/RexHirstt/Galah.git
cd Galah
scripts/build-app.sh --install
```

### Permissions

macOS will ask for three permissions. The wording macOS uses sounds broad, so here is exactly what each one is for:

| Permission | What macOS says | What Galah actually does with it |
|---|---|---|
| **Microphone** | "access the microphone" | Records only while the key is held (or hands-free is on) |
| **Input Monitoring** | "receive keystrokes from any application" | Watches for the dictation key going down and up, plus Space while it's held. Nothing else is read or stored |
| **Accessibility** | "control this computer" | Sends a single ⌘V to paste your text. Without it, the text is copied and you paste it yourself |

Other push-to-talk dictation apps need the same three.

If you use **fn**, also set **System Settings → Keyboard → "Press 🌐 key to" → Do Nothing**, or macOS will open the emoji picker too.

> The app is ad-hoc signed, so after an update macOS may treat it as a new app and ask for these permissions again.

## Usage

| Do this | Result |
|---|---|
| Hold **fn**, speak, release | Transcribes and pastes |
| Double-tap **fn**, or **fn + Space** | Hands-free. Press **fn** again to stop |
| Say "new line" / "new paragraph" | Inserts line breaks |
| Galah menu bar icon → **Recent** | Copies one of your last 8 dictations |

The galah crest in the menu bar dims while a model is loading or if something needs attention; hover it to see the status.
Open the window from the Dock or the menu bar icon:

- **Transcriptions:** your history, with search, stats, replay, copy and delete
- **Models:** download, switch between and delete models, or add one from Hugging Face
- **Settings:** hotkey, hands-free, sounds, clipboard, audio retention and permission status

## Models

| Model | Languages | Notes |
|---|---|---|
| Parakeet TDT 0.6B v3 *(default)* | 25 European languages | Fast and accurate |
| Parakeet TDT 0.6B v2 | English | Slightly better English accuracy |
| Parakeet TDT-CTC 110M | English | Small and quick |
| Parakeet Ultra | 25 European languages | Higher-precision post-training of v3 |
| Bark 3.0 / Bark 3.0 Clean | English | Clean removes "um"s and false starts (macOS 15+) |
| Phonon-2 | English | Quantization-aware retraining (macOS 15+) |
| Parakeet 0.6B Japanese | Japanese | |

**Custom models.** On the Models tab, paste `owner/repo`, or a URL like
`https://huggingface.co/owner/repo/tree/main/some-folder`, and choose the layout it follows. The folder must contain
`Preprocessor`, `Encoder`, `Decoder` and `JointDecision` Core ML models (`.mlmodelc`, or `.mlpackage`, which is compiled
on your Mac) and `parakeet_vocab.json`, the same layout as the
[FluidInference](https://huggingface.co/FluidInference) exports. Only public repos are supported.

Each model has its own license (for example, Parakeet v3 is CC-BY-4.0). Check the model card before you use one.

## Privacy

- Audio is recorded only while the key is held, or while hands-free mode is on.
- Transcription runs on-device. Nothing is uploaded.
- History and settings are stored in `~/Library/Application Support/Galah/`: `history.db`, `audio/*.wav` and `config.json`.
  You can turn off audio recordings in Settings, and delete everything from the Transcriptions tab.
- Models are stored in `~/Library/Application Support/FluidAudio/Models/` (built-in) and
  `~/Library/Application Support/Galah/Models/` (custom).
- Logs go to `~/Library/Logs/Galah.log`. They don't contain your transcripts unless you set
  `GALAH_DEBUG=1`.

## Configuration

Most settings are in the app. A few extra ones live in `config.json`:

- `replacements`: spoken phrase → text, e.g. `{"new line": "\n", "smiley face": "🙂"}`
- `minSeconds`: ignore recordings shorter than this (default `0.3`)

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

```bash
swift build                      # build the app binary
swift test                       # unit tests
cd web && npm install && npm run dev   # work on the UI in a browser with sample data
```

The icon is drawn in `Resources/AppIcon.svg`. `AppIcon.icns`, the menu bar template (`Resources/MenuBarIcon*.png`),
`web/public/galah.png` and `docs/icon.png` are all rendered from it.

## Acknowledgements

- [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache-2.0) runs Parakeet on Core ML
- [NVIDIA Parakeet](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) speech models
- Model conversions by [FluidInference](https://huggingface.co/FluidInference) and the community

Galah is an independent project. It is not affiliated with NVIDIA or Apple.

## License

[MIT](LICENSE)
