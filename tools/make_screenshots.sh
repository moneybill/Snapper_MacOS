#!/bin/bash
# Draws the App Store screenshots into store/screenshots. Snapper's windows show for a moment while it runs.
set -euo pipefail
cd "$(dirname "$0")/.."
unset SDKROOT
# An app rather than a bare program, because macOS only lets an app become the active one.
app=build/Screenshots.app
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Screenshots</string>
<key>CFBundleIdentifier</key><string>com.raineystreetsoftware.snapper.screenshots</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
xcrun --sdk macosx swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macosx15.0" \
    tools/make_screenshots.swift Snapper/Viewer.swift Snapper/Video.swift Snapper/Preferences.swift Snapper/Tips.swift -o "$app/Contents/MacOS/Screenshots"
codesign --force --sign - "$app" 2>/dev/null
log=$(mktemp)
open -W -n --stdout "$log" --stderr "$log" "$app" --args "$PWD"
cat "$log"
