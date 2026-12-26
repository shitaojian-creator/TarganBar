#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "[1/5] Building TarganBar (Release, dead-code stripped)..."
swift build -c release \
  -Xswiftc -O \
  -Xlinker -dead_strip

BIN="$ROOT/.build/release/TarganBar"
APP="$ROOT/dist/TarganBar.app"

echo "[2/5] Assembling TarganBar.app bundle & MIT license notices..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/TarganBar"
strip -x "$APP/Contents/MacOS/TarganBar" || true
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Bundle MIT third-party notices for commercial compliance
{
  echo "TarganBar Third-Party Open-Source Notices"
  echo "=========================================="
  echo ""
  echo "1. SwiftTerm (MIT License)"
  echo "--------------------------"
  cat "$ROOT/Vendor/SwiftTerm/LICENSE"
  echo ""
  echo "2. NotchKit (MIT License)"
  echo "-------------------------"
  cat "$ROOT/Vendor/NotchKit/LICENSE"
} > "$APP/Contents/Resources/THIRD_PARTY_LICENSES.txt"

# Copy SwiftTerm resource bundle if emitted alongside binary
if [ -d "$ROOT/.build/release/SwiftTerm_SwiftTerm.bundle" ]; then
  ditto "$ROOT/.build/release/SwiftTerm_SwiftTerm.bundle" "$APP/Contents/Resources/SwiftTerm_SwiftTerm.bundle"
fi

SIGN_ID=$(security find-identity -v -p codesigning 2>/dev/null | grep "Apple Development" | head -n 1 | awk -F'"' '{print $2}' || true)
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="-"
  echo "[3/5] Ad-hoc code signing (no Apple Development cert found)..."
else
  echo "[3/5] Code signing with stable identity: $SIGN_ID"
fi

codesign --force --deep --sign "$SIGN_ID" --entitlements "$ROOT/Resources/TarganBar.entitlements" "$APP"
codesign --verify --deep --strict "$APP"

echo "[4/5] Installing to /Applications/TarganBar.app..."
rm -rf "/Applications/TarganBar.app"
ditto "$APP" "/Applications/TarganBar.app"
codesign --verify --deep --strict "/Applications/TarganBar.app"

echo "[5/5] Done:"
du -sh "/Applications/TarganBar.app" "$APP/Contents/MacOS/TarganBar"
