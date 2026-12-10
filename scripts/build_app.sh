#!/bin/bash
# Builds VOLTLINE.app (universal: Apple Silicon + Intel), installs it to /Applications and launches it.
# Usage: scripts/build_app.sh [--no-install] [--no-open]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
INSTALL=1
OPEN=1
for a in "$@"; do
    case "$a" in
        --no-install) INSTALL=0 ;;
        --no-open) OPEN=0 ;;
    esac
done

APP="build/VOLTLINE.app"
echo "==> Building release binaries"
ARCHS=()
for arch in arm64 x86_64; do
    if swift build -c release --arch "$arch" --product Voltline >/dev/null 2>"build-$arch.log"; then
        ARCHS+=("$arch")
    else
        echo "    (skipping $arch, see build-$arch.log)"
    fi
done
if [ ${#ARCHS[@]} -eq 0 ]; then
    echo "Build failed"; exit 1
fi
rm -f build-*.log

echo "==> Assembling $APP (${ARCHS[*]})"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BINS=()
for arch in "${ARCHS[@]}"; do BINS+=(".build/$arch-apple-macosx/release/Voltline"); done
if [ ${#BINS[@]} -gt 1 ]; then
    lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/Voltline"
else
    cp "${BINS[0]}" "$APP/Contents/MacOS/Voltline"
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> App icon"
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
swift Tools/make_icon.swift "$ICONSET" >/dev/null
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> Signing (ad-hoc)"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || echo "    codesign skipped"

if [ "$INSTALL" = 1 ]; then
    echo "==> Installing to /Applications"
    pkill -x Voltline 2>/dev/null || true
    rm -rf "/Applications/VOLTLINE.app"
    cp -R "$APP" /Applications/
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/VOLTLINE.app" || true
    touch "/Applications/VOLTLINE.app"
    if [ "$OPEN" = 1 ]; then
        echo "==> Launching"
        open "/Applications/VOLTLINE.app"
    fi
fi
echo "Done."
