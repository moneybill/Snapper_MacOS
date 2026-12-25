#!/bin/bash
# Builds build/Snapper.app and signs it. Signing with a real certificate (when there is one) lets macOS remember the
# screen recording permission from one build to the next; an ad hoc signature loses it on every build.
set -euo pipefail
cd "$(dirname "$0")"
unset SDKROOT
app=build/Snapper.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
xcrun --sdk macosx swiftc -O -swift-version 6 -target "$(uname -m)-apple-macosx15.0" main.swift Viewer.swift Video.swift Preferences.swift -o "$app/Contents/MacOS/Snapper"
identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --sign "${identity:--}" "$app"
echo "Built $PWD/$app"
