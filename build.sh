#!/bin/bash
# Builds "build/Home Office.app". Needs full Xcode: the Command Line Tools lack the SwiftUI macros.
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

swift build -c release
app="build/Home Office.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
cp "$(swift build -c release --show-bin-path)/HomeOffice" "$app/Contents/MacOS/"
# Without a signing identity, macOS asks for the app's permissions again after every change.
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$app"
echo "Built $app"
