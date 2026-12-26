#!/bin/bash
# Builds build/Snapper.app, the same sandboxed app that goes to the App Store. For the store itself, open
# Snapper.xcodeproj in Xcode and choose Product > Archive.
set -euo pipefail
cd "$(dirname "$0")"
unset SDKROOT
xcodebuild -project Snapper.xcodeproj -scheme Snapper -configuration Release -derivedDataPath build/derived -quiet build
rm -rf build/Snapper.app
ditto build/derived/Build/Products/Release/Snapper.app build/Snapper.app
echo "Built $PWD/build/Snapper.app"
