# Contributing

Thanks for helping out! Bug reports, fixes and small focused features are all welcome.

## Before you start

- For anything bigger than a bug fix, please open an issue first so we can agree on the approach.
- Galah aims to stay a **small, focused dictation tool**. Features that need a network
  service, an account or a large new dependency are unlikely to be merged.

## Setup

You need macOS 14+, Xcode 16+ and Node.js 18+.

```bash
git clone https://github.com/RexHirstt/Galah.git
cd Galah
swift build              # compiles the app binary (the first build fetches FluidAudio)
swift test               # unit tests, no network
(cd web && npm install)
```

To run the real app you need a bundle, because macOS permissions attach to the app:

```bash
scripts/build-app.sh            # → build/Galah.app
scripts/build-app.sh --install  # → also copies to ~/Applications and launches it
tail -f ~/Library/Logs/Galah.log
```

### Keep permissions across rebuilds

Ad-hoc signed builds look like a new app to macOS each time, so you have to grant the permissions again.
To avoid this, create a self-signed code-signing certificate once: Keychain Access → Certificate Assistant →
Create a Certificate…, with Name **Galah Dev**, Identity Type *Self Signed Root* and Certificate Type *Code Signing*. Then build with:

```bash
CODESIGN_IDENTITY="Galah Dev" scripts/build-app.sh --install
```

### Working on the UI

The window is a React app (`web/`) shown in a `WKWebView`. In a normal browser it runs with sample data:

```bash
cd web && npm run dev
```

Debug builds (`swift build`) make the web view inspectable in Safari's Develop menu.

## Tests

```bash
swift test                                        # fast, offline
GALAH_NETWORK_TESTS=1 swift test          # also downloads a ~100 MB model from Hugging Face
cd web && npm run build                           # type-checks the UI
```

Please add or update tests for logic you change (parsing, text cleanup, storage, downloads).

## Pull requests

- Keep each PR focused on one change, and describe what you tested by hand. The hotkey, paste and overlay can't be unit-tested.
- Match the surrounding style: 4-space indent in Swift, 2-space indent in TypeScript, and comments that explain *why*.
- Don't commit build output, `node_modules`, recordings or databases.
- By contributing, you agree that your work is released under the [MIT License](LICENSE).

## Releasing (maintainers)

1. Update `VERSION` and move the `[Unreleased]` notes in `CHANGELOG.md` under the new version.
2. Commit, then tag and push:
   ```bash
   git tag v$(cat VERSION) && git push origin main --tags
   ```
3. The **Release** workflow tests, builds `Galah.zip` plus its `.sha256`, and publishes a GitHub release.
   `install.sh` always fetches `releases/latest`, so users get the new version the next time they run it.

To check the installer locally before releasing:

```bash
scripts/build-app.sh --zip
GALAH_BASE_URL="file://$PWD/build" GALAH_DEST=/tmp/pf-test GALAH_NO_OPEN=1 bash install.sh
```
