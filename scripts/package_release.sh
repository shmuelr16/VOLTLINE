#!/bin/bash
# Builds the universal app and packages it for a GitHub release:
#   dist/VOLTLINE-macOS.dmg  (drag-to-Applications disk image)
#   dist/VOLTLINE-macOS.zip  (zipped .app)
#   dist/SHA256SUMS.txt
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build_app.sh --no-install --no-open
APP=build/VOLTLINE.app
ARCHS=$(lipo -archs "$APP/Contents/MacOS/Voltline")
case "$ARCHS" in
    *arm64*x86_64*|*x86_64*arm64*) ;;
    *) echo "Release needs a universal binary, got: $ARCHS"; exit 1 ;;
esac

mkdir -p dist
rm -f dist/VOLTLINE-macOS.dmg dist/VOLTLINE-macOS.zip dist/SHA256SUMS.txt
ditto -c -k --keepParent "$APP" dist/VOLTLINE-macOS.zip

STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname VOLTLINE -srcfolder "$STAGE" -ov -format UDZO dist/VOLTLINE-macOS.dmg >/dev/null
rm -rf "$STAGE"

(cd dist && shasum -a 256 VOLTLINE-macOS.dmg VOLTLINE-macOS.zip > SHA256SUMS.txt)
echo "==> Packaged ($ARCHS):"
ls -lh dist
