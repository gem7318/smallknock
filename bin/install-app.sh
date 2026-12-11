#!/bin/zsh
# Builds SmallKnock and installs it to ~/Applications. Hooks are a separate step: bin/hook-settings.py.
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release
APP="$HOME/Applications/SmallKnock.app"
pkill -x Smallknock 2>/dev/null || true
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BIN=$(swift build -c release --show-bin-path)
cp "$BIN/Smallknock" "$BIN/smallknock-hook" "$APP/Contents/MacOS/"
# SwiftPM records the deployment target as the SDK. macOS reads that to choose the design, so without this
# every control draws in the macOS 15 style. The minimum comes from the build, so it follows Package.swift.
MINOS=$(vtool -show-build "$BIN/Smallknock" | awk '/minos/ {print $2; exit}')
[[ -n "$MINOS" ]] || { echo "Could not read the minimum macOS version from the build" >&2; exit 1; }
vtool -set-build-version macos "$MINOS" "$(xcrun --show-sdk-version)" -replace \
    -output "$APP/Contents/MacOS/Smallknock" "$APP/Contents/MacOS/Smallknock"
cp Resources/Info.plist "$APP/Contents/Info.plist"
plutil -replace LSMinimumSystemVersion -string "$MINOS" "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/hook-events.json "$APP/Contents/Resources/"
codesign --force --deep --sign - "$APP"
# Spotlight indexes the bundle while it is still being copied in, without its identifier, and then never
# lists it as an app. Importing it again once it is complete fixes that. A failure here must not stop the app
# reopening below, since the running copy was already stopped.
mdimport -i "$APP" || echo "Spotlight re-import failed: the app is installed but may not appear in Spotlight" >&2
open "$APP"
echo "Installed $APP"
