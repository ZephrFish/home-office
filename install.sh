#!/bin/bash
# Builds the app, puts it in Applications and opens it. Run again to update.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh

app="/Applications/Home Office.app"
if pkill -x HomeOffice; then
    while pgrep -x HomeOffice >/dev/null; do sleep 0.2; done
fi
rm -rf "$app"
# Moved, not copied: with two copies, macOS may open the wrong one at login.
mv "build/Home Office.app" "$app"
open "$app"
echo "Installed $app"
