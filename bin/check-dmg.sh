#!/bin/zsh
# Checks a release DMG the way a Mac that cannot reach Apple would need it: the DMG and the SmallKnock.app inside
# it each carry their own stapled notarization ticket, and Gatekeeper accepts both. Fails if any of that is missing.
#
#   bin/check-dmg.sh dist/SmallKnock-<version>.dmg
set -euo pipefail
[[ $# -eq 1 && -f "$1" ]] || { echo "usage: bin/check-dmg.sh <SmallKnock.dmg>" >&2; exit 2; }
DMG="${1:a}"
MOUNT=$(mktemp -d)
trap 'hdiutil detach -quiet "$MOUNT" 2>/dev/null || true; rmdir "$MOUNT" 2>/dev/null || true' EXIT

xcrun stapler validate -q "$DMG" || { echo "No notarization ticket stapled to $DMG" >&2; exit 1; }
spctl --assess --type open --context context:primary-signature --verbose "$DMG"

hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MOUNT" "$DMG"
APP="$MOUNT/SmallKnock.app"
codesign --verify --strict --deep "$APP"
xcrun stapler validate -q "$APP" || { echo "No notarization ticket stapled to SmallKnock.app in $DMG" >&2; exit 1; }
spctl --assess --type execute --verbose "$APP"
echo "OK: the DMG and the app in it are notarized and stapled"
