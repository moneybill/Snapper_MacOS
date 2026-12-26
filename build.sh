#!/bin/bash
# Builds build/Snapper.app, the same sandboxed app that goes to the App Store. For the store itself, open
# Snapper.xcodeproj in Xcode and choose Product > Archive.
set -euo pipefail
cd "$(dirname "$0")"
unset SDKROOT
# Straight into build/, with no second copy elsewhere: macOS could open that one instead.
rm -rf build/derived/Build/Products
xcodebuild -project Snapper.xcodeproj -scheme Snapper -configuration Release -derivedDataPath build/derived \
    CONFIGURATION_BUILD_DIR="$PWD/build" -quiet build
echo "Built $PWD/build/Snapper.app"
