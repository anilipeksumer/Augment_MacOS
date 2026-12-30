#!/bin/bash
# Archives and exports the Developer ID signed app: archive.sh <version>
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1:?Usage: archive.sh <version>}"
rm -rf "build/Augment-$version.xcarchive" "build/export-$version"
xcodebuild -project Augment.xcodeproj -scheme Augment -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "build/Augment-$version.xcarchive" archive \
  > "build/release-$version.log" 2>&1 || { tail -20 "build/release-$version.log"; exit 1; }
xcodebuild -exportArchive -archivePath "build/Augment-$version.xcarchive" \
  -exportPath "build/export-$version" -exportOptionsPlist ExportOptions.plist \
  > "build/export-$version.log" 2>&1 || { cat "build/export-$version.log"; exit 1; }
app="build/export-$version/Augment.app"
codesign --verify --deep --strict "$app"
[[ "$(defaults read "$PWD/$app/Contents/Info" CFBundleShortVersionString)" == "$version" ]] || { echo 'Version mismatch' >&2; exit 1; }
echo "Exported $app"
