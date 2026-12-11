#!/bin/zsh
# Builds SmallKnock and installs it to ~/Applications. Hooks are a separate step: smallknock-cli hooks install.
set -euo pipefail
cd "${0:A:h}/.."
APP="$HOME/Applications/SmallKnock.app"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
bin/build-app.sh "$STAGE/SmallKnock.app"
pkill -x Smallknock 2>/dev/null || true
mkdir -p "$HOME/Applications"
rm -rf "$APP"
mv "$STAGE/SmallKnock.app" "$APP"
codesign --force --deep --sign - "$APP"
# Spotlight indexes the bundle while it is still being copied in, without its identifier, and then never
# lists it as an app. Importing it again once it is complete fixes that. A failure here must not stop the app
# reopening below, since the running copy was already stopped.
mdimport -i "$APP" || echo "Spotlight re-import failed: the app is installed but may not appear in Spotlight" >&2
open "$APP"
echo "Installed $APP"
