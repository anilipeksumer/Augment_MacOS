#!/bin/bash
# Writes the signed appcast.xml that installed copies of Augment read:
#   make-appcast.sh <version>
# Run after stapling: the signature covers the DMG's final bytes. The private
# key lives in the login keychain (Sparkle account "augment").
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1:?Usage: make-appcast.sh <version>}"
dmg="build/Augment-$version.dmg"
notes="docs/releases/$version.md"
[[ -f "$dmg" && -f "$notes" ]] || { echo "Missing $dmg or $notes" >&2; exit 1; }
xcrun stapler validate "$dmg" >/dev/null
tools="${SPARKLE_BIN:-$(ls -dt ~/Library/Developer/Xcode/DerivedData/Augment-*/SourcePackages/artifacts/sparkle/Sparkle/bin 2>/dev/null | head -1)}"
[[ -x "$tools/generate_appcast" ]] || { echo 'Sparkle tools not found; build once in Xcode or set SPARKLE_BIN' >&2; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp "$dmg" "$work/"
cp "$notes" "$work/Augment-$version.md"
"$tools/generate_appcast" --account augment --embed-release-notes --maximum-deltas 0 \
  --download-url-prefix "https://github.com/anilipeksumer/Augment_MacOS/releases/download/v$version/" \
  --link "https://augment.ipeksumer.com" -o "$work/appcast.xml" "$work"
grep -q 'sparkle:edSignature=' "$work/appcast.xml" || { echo 'The appcast is not signed' >&2; exit 1; }
mv "$work/appcast.xml" build/appcast.xml
echo 'Wrote build/appcast.xml'
