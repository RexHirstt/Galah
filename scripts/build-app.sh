#!/bin/zsh
# Builds "Galah.app" into ./build.
#
#   scripts/build-app.sh            # build only
#   scripts/build-app.sh --install  # also copy to ~/Applications and launch
#   scripts/build-app.sh --zip      # also make build/Galah.zip + .sha256 for a release
#
# Environment:
#   CODESIGN_IDENTITY  signing identity (default: ad-hoc "-"). Use a stable identity
#                      (e.g. a self-signed "Galah Dev" certificate or a Developer ID)
#                      so macOS keeps the app's permissions across rebuilds.
#   BUNDLE_ID          bundle identifier (default: io.github.rexhirstt.galah)
set -euo pipefail
cd "${0:A:h}/.."

VERSION=$(cat VERSION)
BUNDLE_ID=${BUNDLE_ID:-io.github.rexhirstt.galah}
IDENTITY=${CODESIGN_IDENTITY:--}
APP="build/Galah.app"

echo "==> Web UI"
( cd web && { [[ -d node_modules ]] || npm ci --no-audit --no-fund; } && npm run build )

echo "==> Swift (release)"
swift build -c release --disable-keychain
BIN=$(swift build -c release --show-bin-path)

echo "==> Bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/Galah" "$APP/Contents/MacOS/Galah"
# SwiftPM resource bundles and any dynamic frameworks from dependencies.
for b in "$BIN"/*.bundle(N); do cp -R "$b" "$APP/Contents/Resources/"; done
for f in "$BIN"/*.framework(N); do cp -R "$f" "$APP/Contents/Frameworks/"; done
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Galah" 2>/dev/null || true
cp Resources/AppIcon.icns Resources/MenuBarIcon.png Resources/MenuBarIcon@2x.png "$APP/Contents/Resources/"
cp -R web/dist "$APP/Contents/Resources/web"
# Ship the licenses of bundled dependencies (Apache-2.0 requires it).
mkdir -p "$APP/Contents/Resources/Licenses"
cp LICENSE "$APP/Contents/Resources/Licenses/Galah-LICENSE.txt"
FA=.build/checkouts/FluidAudio
cp "$FA/LICENSE" "$APP/Contents/Resources/Licenses/FluidAudio-LICENSE.txt"
[[ -d "$FA/ThirdPartyLicenses" ]] && cp -R "$FA/ThirdPartyLicenses" "$APP/Contents/Resources/Licenses/FluidAudio-ThirdParty"

sed -e "s/__VERSION__/$VERSION/g" -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" Resources/Info.plist > "$APP/Contents/Info.plist"

echo "==> Sign ($([[ $IDENTITY == - ]] && echo ad-hoc || echo "$IDENTITY"))"
if [[ $IDENTITY == - ]]; then
  # Ad-hoc: no hardened runtime (it adds nothing without a real identity).
  codesign --force --deep --sign - "$APP"
else
  codesign --force --deep --options runtime --entitlements Resources/Galah.entitlements \
    --sign "$IDENTITY" "$APP"
fi

echo "Built: $APP"

if [[ "${1:-}" == "--zip" ]]; then
  # Release archive + checksum, as uploaded by .github/workflows/release.yml.
  rm -f build/Galah.zip build/Galah.zip.sha256
  ditto -c -k --keepParent "$APP" build/Galah.zip
  ( cd build && shasum -a 256 Galah.zip > Galah.zip.sha256 )
  echo "Archive: build/Galah.zip ($(du -h build/Galah.zip | cut -f1))"
fi

if [[ "${1:-}" == "--install" ]]; then
  DEST="$HOME/Applications/Galah.app"
  pkill -x Galah 2>/dev/null || true
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  echo "Installed: $DEST"
  open "$DEST"
fi
