#!/bin/bash
# Builds build/HoldStill.app. Start it with ./hold-still.
set -euo pipefail
cd "$(dirname "$0")"
source ./require-macos-27.sh

# SwiftPM's default build system fails to start with some Command Line Tools installations.
flags=(--build-system native -c release --product HoldStill)
swift build "${flags[@]}"
binary="$(swift build "${flags[@]}" --show-bin-path)/HoldStill"

app=build/HoldStill.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp icon/HoldStill.icns "$app/Contents/Resources/HoldStill.icns"
cp "$binary" "$app/Contents/MacOS/HoldStill"
codesign --force --sign - "$app"

echo "Built $app. Start it with ./hold-still. After each build, macOS asks for Photos access again."
