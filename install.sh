#!/bin/bash
# Galah installer.
#
#   curl -fsSL https://raw.githubusercontent.com/RexHirstt/Galah/main/install.sh | bash
#
# Downloads the latest release from GitHub, checks its SHA-256 and installs it
# into /Applications, or ~/Applications if /Applications isn't
# writable. It never uses sudo.
#
# Options (after `bash -s --` when piping):
#   --version 0.2.0   install a specific release instead of the latest
#   --uninstall       remove the app (your history and settings are kept)
#
#   curl -fsSL https://raw.githubusercontent.com/RexHirstt/Galah/main/install.sh | bash -s -- --uninstall
set -euo pipefail

REPO="${GALAH_REPO:-RexHirstt/Galah}"
APP="Galah.app"
ASSET="Galah.zip"
VERSION="latest"
UNINSTALL=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="${2#v}"; shift 2 ;;
    --uninstall) UNINSTALL=1; shift ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
fail() { printf '\033[31mError:\033[0m %s\n' "$*" >&2; exit 1; }

quit_running() {
  if pgrep -x Galah >/dev/null 2>&1; then
    osascript -e 'tell application "Galah" to quit' >/dev/null 2>&1 || true
    sleep 1
    pkill -x Galah 2>/dev/null || true
  fi
}

# --- Uninstall --------------------------------------------------------------
if [[ $UNINSTALL == 1 ]]; then
  quit_running
  removed=0
  for dir in /Applications "$HOME/Applications"; do
    if [[ -d "$dir/$APP" ]]; then rm -rf "$dir/$APP" && echo "Removed $dir/$APP" && removed=1; fi
  done
  [[ $removed == 1 ]] || echo "Galah isn't installed."
  echo "Your history and settings are still in ~/Library/Application Support/Galah"
  echo "(delete that folder, and ~/Library/Application Support/FluidAudio, to remove everything)."
  exit 0
fi

# --- Checks -----------------------------------------------------------------
[[ "$(uname -s)" == "Darwin" ]] || fail "Galah only runs on macOS."
[[ "$(uname -m)" == "arm64" ]] || fail "Release builds are for Apple Silicon Macs. On an Intel Mac, build from source: https://github.com/$REPO"
major=$(sw_vers -productVersion | cut -d. -f1)
(( major >= 14 )) || fail "Galah needs macOS 14 or later (you have $(sw_vers -productVersion))."

if [[ -n "${GALAH_BASE_URL:-}" ]]; then
  BASE="$GALAH_BASE_URL"   # for testing the installer against a local build
elif [[ $VERSION == latest ]]; then
  BASE="https://github.com/$REPO/releases/latest/download"
else
  BASE="https://github.com/$REPO/releases/download/v$VERSION"
fi

if [[ -n "${GALAH_DEST:-}" ]]; then DEST_DIR="$GALAH_DEST"; mkdir -p "$DEST_DIR"
elif [[ -w /Applications ]]; then DEST_DIR=/Applications; else DEST_DIR="$HOME/Applications"; mkdir -p "$DEST_DIR"; fi
DEST="$DEST_DIR/$APP"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --- Download & verify ------------------------------------------------------
bold "Downloading Galah ($VERSION)…"
curl -fL --progress-bar -o "$TMP/$ASSET" "$BASE/$ASSET" || fail "Couldn't download $BASE/$ASSET"
curl -fsSL -o "$TMP/$ASSET.sha256" "$BASE/$ASSET.sha256" || fail "Couldn't download the checksum file."
expected=$(awk '{print $1}' "$TMP/$ASSET.sha256")
actual=$(shasum -a 256 "$TMP/$ASSET" | awk '{print $1}')
[[ -n "$expected" && "$expected" == "$actual" ]] || fail "Checksum mismatch. The download may be corrupted. Please try again."

ditto -x -k "$TMP/$ASSET" "$TMP/unzipped"
[[ -d "$TMP/unzipped/$APP" ]] || fail "The download didn't contain $APP."

# --- Install ----------------------------------------------------------------
bold "Installing to ${DEST_DIR}…"
[[ -n "${GALAH_DEST:-}" ]] || quit_running
rm -rf "$DEST"
mv "$TMP/unzipped/$APP" "$DEST"
# curl doesn't set the quarantine flag, but clear it in case something else did.
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
# Release builds are already ad-hoc signed, so normally there's nothing to do. Only re-sign
# if the signature got damaged on the way (Apple Silicon won't run unsigned code at all).
if ! codesign --verify --deep --strict "$DEST" >/dev/null 2>&1; then
  codesign --force --deep --sign - "$DEST" >/dev/null 2>&1 || fail "Couldn't sign the app."
fi

[[ -n "${GALAH_NO_OPEN:-}" ]] || open "$DEST"

echo
bold "✓ Galah is installed."
cat <<'EOF'

Next:
  1. Allow Microphone, Input Monitoring and Accessibility when macOS asks
     (System Settings → Privacy & Security). The first launch downloads the speech model (~460 MB).
  2. If you'll use fn: System Settings → Keyboard → "Press 🌐 key to" → Do Nothing.
  3. Hold fn, speak, let go.

After an update, macOS may ask for the permissions again.
EOF
