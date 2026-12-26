#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${1:-1.0.0}"
RELEASE_DIR="$ROOT/dist/release"
APP="$RELEASE_DIR/TarganBar.app"
DMG_STAGE="$RELEASE_DIR/dmg_stage"
DMG_PATH="$RELEASE_DIR/TarganBar-${VERSION}-universal.dmg"
ZIP_PATH="$RELEASE_DIR/TarganBar-${VERSION}-universal.zip"

echo "[1/6] Building Universal binary (arm64 + x86_64, Release, dead-code stripped)..."
swift build -c release \
  --arch arm64 \
  --arch x86_64 \
  -Xswiftc -O \
  -Xlinker -dead_strip

BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
BIN="$BIN_DIR/TarganBar"

if [[ ! -f "$BIN" ]]; then
  echo "Error: Universal binary not found at $BIN" >&2
  exit 1
fi

echo "Binary architectures: $(lipo -info "$BIN")"

echo "[2/6] Assembling TarganBar.app bundle..."
rm -rf "$RELEASE_DIR"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/TarganBar"
strip -x "$APP/Contents/MacOS/TarganBar" || true
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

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

if [[ -d "$BIN_DIR/SwiftTerm_SwiftTerm.bundle" ]]; then
  ditto "$BIN_DIR/SwiftTerm_SwiftTerm.bundle" "$APP/Contents/Resources/SwiftTerm_SwiftTerm.bundle"
fi

echo "[3/6] Code signing..."
if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  echo "Signing with Developer ID: ${DEVELOPER_ID_APP} (Hardened Runtime)"
  codesign --force --deep --options runtime --timestamp \
    --sign "$DEVELOPER_ID_APP" \
    --entitlements "$ROOT/Resources/TarganBar.entitlements" \
    "$APP"
else
  echo "Signing with clean ad-hoc signature (no Developer ID configured)"
  codesign --force --deep --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"

echo "[4/6] Creating Universal ZIP..."
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP_PATH"

echo "[5/6] Creating standard drag-to-Applications DMG..."
mkdir -p "$DMG_STAGE"
ditto "$APP" "$DMG_STAGE/TarganBar.app"
ln -s /Applications "$DMG_STAGE/Applications"

cat > "$DMG_STAGE/安装说明-README.txt" <<'EOF'
TarganBar 安装说明（macOS 14.0+，支持 Apple Silicon 与 Intel）
============================================================

1. 将 TarganBar.app 拖入旁边的 Applications（应用程序）文件夹。
2. 由于本开源版本未使用付费 Apple 开发者账号公证，首次从浏览器下载打开时，
   macOS 可能会提示“已损坏，无法打开”或“无法验证开发者”。
   请在「终端」中执行下面一行命令解除系统隔离标记，之后即可正常打开：

   xattr -cr /Applications/TarganBar.app && open -a /Applications/TarganBar.app

也可以直接复制以下一键安装命令到终端（自动下载、校验、安装并启动）：

   curl -fsSL https://raw.githubusercontent.com/shitaojian-creator/TarganBar/main/install.sh | bash
EOF

hdiutil create \
  -volname "TarganBar ${VERSION}" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

rm -rf "$DMG_STAGE"

if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  codesign --force --timestamp --sign "$DEVELOPER_ID_APP" "$DMG_PATH"
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    echo "Submitting DMG to Apple Notary Service..."
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
    xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  fi
fi

echo "[6/6] Generating SHA256SUMS.txt..."
(cd "$RELEASE_DIR" && shasum -a 256 "$(basename "$DMG_PATH")" "$(basename "$ZIP_PATH")" > SHA256SUMS.txt)
cat "$RELEASE_DIR/SHA256SUMS.txt"
du -sh "$APP" "$DMG_PATH" "$ZIP_PATH"
