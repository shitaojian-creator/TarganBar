#!/usr/bin/env bash
set -euo pipefail

REPO="shitaojian-creator/TarganBar"
VERSION="${TARGANBAR_VERSION:-1.0.0}"
TAG="v${VERSION}"
ZIP_NAME="TarganBar-${VERSION}-universal.zip"
BASE_URL="https://github.com/${REPO}/releases/download/${TAG}"
INSTALL_DIR="/Applications"
APP_PATH="${INSTALL_DIR}/TarganBar.app"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: TarganBar only supports macOS 14.0 or later." >&2
  exit 1
fi

OS_MAJOR="$(sw_vers -productVersion | awk -F. '{print $1}')"
if [[ "${OS_MAJOR:-0}" -lt 14 ]]; then
  echo "Error: TarganBar requires macOS 14.0 (Sonoma) or later. Detected: $(sw_vers -productVersion)" >&2
  exit 1
fi

TMP_DIR="$(mktemp -d /tmp/targanbar-install.XXXXXX)"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "[1/4] Downloading ${ZIP_NAME} (${TAG})..."
curl -fL --progress-bar "${BASE_URL}/${ZIP_NAME}" -o "${TMP_DIR}/${ZIP_NAME}"
curl -fsSL "${BASE_URL}/SHA256SUMS.txt" -o "${TMP_DIR}/SHA256SUMS.txt"

echo "[2/4] Verifying SHA-256 checksum..."
EXPECTED_SHA="$(awk -v name="$ZIP_NAME" '$2 == name {print $1}' "${TMP_DIR}/SHA256SUMS.txt")"
ACTUAL_SHA="$(shasum -a 256 "${TMP_DIR}/${ZIP_NAME}" | awk '{print $1}')"
if [[ -n "$EXPECTED_SHA" && "$EXPECTED_SHA" != "$ACTUAL_SHA" ]]; then
  echo "Error: Checksum mismatch for ${ZIP_NAME}." >&2
  echo "Expected: ${EXPECTED_SHA}" >&2
  echo "Actual:   ${ACTUAL_SHA}" >&2
  exit 1
fi

echo "[3/4] Installing TarganBar.app to ${INSTALL_DIR}..."
pkill -x TarganBar >/dev/null 2>&1 || true
sleep 0.4

mkdir -p "${TMP_DIR}/extract"
ditto -x -k "${TMP_DIR}/${ZIP_NAME}" "${TMP_DIR}/extract"

if [[ ! -d "${TMP_DIR}/extract/TarganBar.app" ]]; then
  echo "Error: TarganBar.app not found in archive." >&2
  exit 1
fi

if [[ -w "$INSTALL_DIR" ]]; then
  rm -rf "$APP_PATH"
  ditto "${TMP_DIR}/extract/TarganBar.app" "$APP_PATH"
  xattr -cr "$APP_PATH" 2>/dev/null || true
else
  echo "Requesting administrator permission to install to ${INSTALL_DIR}..."
  sudo rm -rf "$APP_PATH"
  sudo ditto "${TMP_DIR}/extract/TarganBar.app" "$APP_PATH"
  sudo xattr -cr "$APP_PATH" 2>/dev/null || true
fi

echo "[4/4] Launching TarganBar..."
open -a "$APP_PATH"
echo "Done. TarganBar ${VERSION} is installed at ${APP_PATH}."
