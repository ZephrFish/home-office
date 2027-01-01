#!/bin/bash
# Builds "build/Home Office.app". Needs full Xcode: the Command Line Tools lack the SwiftUI macros.
set -euo pipefail
cd -P "$(dirname "$0")"  # the actions below need the real path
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
# The Shortcuts app reads the actions from descriptions that Xcode makes, but "swift build" doesn't.
actions=.build/actions
rm -rf "$actions"
mkdir -p "$actions"
printf '%s\n' "$PWD"/Sources/HomeOffice/*.swift > "$actions/sources"
echo "$PWD/$actions/values" > "$actions/values-list"
echo '["AppEntity","AppEnum","AppIntent","AppShortcutsProvider","DynamicOptionsProvider","EntityQuery"]' > "$actions/protocols.json"
target=arm64-apple-macos26.0
xcrun swiftc -c -wmo -swift-version 5 -parse-as-library -module-name HomeOffice -target "$target" \
    -sdk "$(xcrun --show-sdk-path)" -o "$actions/unused.o" -emit-const-values-path "$actions/values" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$actions/protocols.json" Sources/HomeOffice/*.swift
xcrun appintentsmetadataprocessor --output "$app/Contents/Resources" --module-name HomeOffice \
    --toolchain-dir "$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain" --sdk-root "$(xcrun --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" --platform-family macOS \
    --deployment-target 26.0 --target-triple "$target" --source-file-list "$actions/sources" \
    --swift-const-vals-list "$actions/values-list" --force --quiet-warnings 2> "$actions/log" ||
    { cat "$actions/log" >&2; exit 1; }
[ -f "$app/Contents/Resources/Metadata.appintents/extract.actionsdata" ] || { cat "$actions/log" >&2; exit 1; }

# Without the certificate from setup-signing.sh, macOS asks for the app's permissions again after every change.
identity="Home Office Local Signing"
security find-certificate -c "$identity" >/dev/null 2>&1 || identity=-
codesign --force --sign "$identity" "$app"
echo "Built $app"
