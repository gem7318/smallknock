#!/bin/zsh
# Runs the tests. With only the Command Line Tools installed (no Xcode), SwiftPM does not find the Swift Testing
# macros on its own, so this points the compiler at them. With Xcode it is plain `swift test`.
set -euo pipefail
cd "${0:A:h}/.."
developer="${DEVELOPER_DIR:-$(xcode-select -p)}"
plugins="$developer/usr/lib/swift/host/plugins/testing"
args=()
[[ "$developer" == *CommandLineTools* && -d "$plugins" ]] && args=(-Xswiftc -plugin-path -Xswiftc "$plugins")
swift test "${args[@]}" "$@"
