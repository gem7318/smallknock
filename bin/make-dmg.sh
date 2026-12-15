#!/bin/zsh
# Builds a universal SmallKnock.app, signs it with a Developer ID, notarizes and staples it, packs it in a DMG, then
# notarizes and staples that too. The app needs a ticket of its own: Homebrew and drag-to-install copy it out of the
# DMG, and without its own ticket macOS has to look one up with Apple online the first time the app opens.
#
#   bin/make-dmg.sh                 signed, notarized dist/SmallKnock-<version>.dmg
#   bin/make-dmg.sh --unsigned      ad-hoc signed, no notarization: checks the packaging only
#
# Needs, once per Mac: a "Developer ID Application" certificate in the keychain, and notarization credentials
# stored under the profile name below with `xcrun notarytool store-credentials smallknock ...`.
# SIGN_IDENTITY picks a certificate when the keychain holds more than one.
set -euo pipefail
cd "${0:A:h}/.."
PROFILE="${NOTARY_PROFILE:-smallknock}"
UNSIGNED=false
[[ "${1:-}" == "--unsigned" ]] && UNSIGNED=true

VERSION=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
OUT="dist/SmallKnock-$VERSION.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/root/SmallKnock.app"
mkdir -p "$STAGE/root" dist

bin/build-app.sh "$APP" --arch arm64 --arch x86_64

if $UNSIGNED; then
    codesign --force --deep --sign - "$APP"
else
    IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')}"
    [[ -n "$IDENTITY" ]] || { echo "No Developer ID Application certificate in the keychain (or pass --unsigned)" >&2; exit 1; }
    # Inside out: the helper binaries first, then the app that contains them. Hardened runtime is required to notarize.
    codesign --force --timestamp --options runtime --sign "$IDENTITY" "$APP/Contents/MacOS/smallknock-hook"
    codesign --force --timestamp --options runtime --sign "$IDENTITY" "$APP/Contents/MacOS/smallknock-cli"
    codesign --force --timestamp --options runtime --sign "$IDENTITY" "$APP"
    codesign --verify --strict --deep "$APP"
    # notarytool takes a zip, not a bare app. The ticket is stapled to the app itself, before it goes in the DMG.
    ditto -c -k --keepParent "$APP" "$STAGE/SmallKnock.zip"
    xcrun notarytool submit "$STAGE/SmallKnock.zip" --keychain-profile "$PROFILE" --wait
    xcrun stapler staple "$APP"
fi

ln -s /Applications "$STAGE/root/Applications"
rm -f "$OUT"
hdiutil create -quiet -volname SmallKnock -srcfolder "$STAGE/root" -fs HFS+ -format UDZO "$OUT"

if $UNSIGNED; then
    echo "Built $OUT (unsigned: Gatekeeper will block it on other Macs)"
    exit 0
fi
codesign --force --timestamp --sign "$IDENTITY" "$OUT"
xcrun notarytool submit "$OUT" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$OUT"
bin/check-dmg.sh "$OUT"
echo "Built $OUT"
