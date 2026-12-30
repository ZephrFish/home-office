#!/bin/bash
# Builds "build/Home Office.app". Needs full Xcode: the Command Line Tools lack the SwiftUI macros.
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# Without the folder this was built in, so that a shared copy doesn't tell where that was.
flags=(-c release -debug-info-format none -Xswiftc -file-prefix-map -Xswiftc "$PWD=.")
swift build "${flags[@]}"
app="build/Home Office.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp AppIcon.icns "$app/Contents/Resources/"
cp "$(swift build "${flags[@]}" --show-bin-path)/HomeOffice" "$app/Contents/MacOS/"
strip -S -x "$app/Contents/MacOS/HomeOffice"
# Without the certificate from setup-signing.sh, macOS asks for the app's permissions again after every change.
identity="Home Office Local Signing"
security find-certificate -c "$identity" >/dev/null 2>&1 || identity=-
codesign --force --sign "$identity" "$app"
echo "Built $app"
