#!/bin/zsh
# Builds SmallKnock.app at the path given, unsigned. Extra arguments go to `swift build` (make-dmg.sh passes
# --arch twice for a universal build). bin/install-app.sh and bin/make-dmg.sh sign the result.
set -euo pipefail
[[ $# -ge 1 ]] || { echo "usage: bin/build-app.sh <path/SmallKnock.app> [swift build arguments]" >&2; exit 2; }
APP="${1:a}"
shift
cd "${0:A:h}/.."
swift build -c release "$@"
BIN=$(swift build -c release "$@" --show-bin-path)
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# The command line tool cannot be called `smallknock` here: macOS volumes ignore case, so that name is the
# app itself, Smallknock. `smallknock-cli link` puts it on the PATH as `smallknock`.
cp "$BIN/Smallknock" "$BIN/smallknock-hook" "$BIN/smallknock-cli" "$APP/Contents/MacOS/"
# SwiftPM records the deployment target as the SDK. macOS reads that to choose the design, so without this
# every control draws in the macOS 15 style. The minimum comes from the build, so it follows Package.swift.
MINOS=$(vtool -show-build "$BIN/Smallknock" | awk '/minos/ {print $2; exit}')
[[ -n "$MINOS" ]] || { echo "Could not read the minimum macOS version from the build" >&2; exit 1; }
SDK=$(xcrun --sdk macosx --show-sdk-version)
vtool -set-build-version macos "$MINOS" "$SDK" -replace \
    -output "$APP/Contents/MacOS/Smallknock" "$APP/Contents/MacOS/Smallknock"
cp Resources/Info.plist "$APP/Contents/Info.plist"
plutil -replace LSMinimumSystemVersion -string "$MINOS" "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/hook-events.json "$APP/Contents/Resources/"
