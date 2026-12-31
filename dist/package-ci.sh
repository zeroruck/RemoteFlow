#!/bin/bash
# Build ad-hoc arm64 RemoteFlow.app and RemoteFlow Mic.app for GitHub Actions.
set -Eeuo pipefail
cd "$(dirname "$0")/.."

ROOT="$PWD"
OUT="${1:-$ROOT/dist/build/ci}"
APP_VERSION="${HYPERVIBE_VERSION:-0.1.0}"
BUILD_NUMBER="${HYPERVIBE_BUILD_NUMBER:-1}"
ASSET_VERSION="${REMOTE_FLOW_ASSET_VERSION:-0.1.0-gen2}"

export HYPERVIBE_ARCH=arm64

rm -rf "$OUT"
mkdir -p "$OUT"

echo "→ building RemoteFlow.app"
(
    cd "$ROOT/app"
    ./build.sh
    HYPERVIBE_VERSION="$APP_VERSION" \
    HYPERVIBE_BUILD_NUMBER="$BUILD_NUMBER" \
    HYPERVIBE_SIGN_MODE=adhoc \
        ./create_app_bundle.sh
    codesign --verify --strict --deep RemoteFlow.app
    lipo -archs RemoteFlow.app/Contents/MacOS/RemoteFlow | grep -qx arm64
)

APP_ZIP="$OUT/RemoteFlow-${ASSET_VERSION}-arm64.zip"
ditto -c -k --sequesterRsrc --keepParent "$ROOT/app/RemoteFlow.app" "$APP_ZIP"

echo "→ building RemoteFlow Mic.app"
MIC_STAGE=$(REMOTE_FLOW_SIGN_IDENTITY=- REMOTE_FLOW_ADHOC=1 bash "$ROOT/mic/setup/build.sh" | tail -n 1)
[ -d "$MIC_STAGE/RemoteFlow Mic.app" ] || {
    echo "mic setup did not produce a staging directory: $MIC_STAGE" >&2
    exit 1
}
MIC_ZIP="$OUT/RemoteFlow-Mic-arm64.zip"
cp "$MIC_STAGE/RemoteFlow-Mic-arm64.zip" "$MIC_ZIP"

(
    cd "$OUT"
    shasum -a 256 "$(basename "$APP_ZIP")" > "$(basename "$APP_ZIP").sha256"
    shasum -a 256 "$(basename "$MIC_ZIP")" > "$(basename "$MIC_ZIP").sha256"
)

echo "✓ $APP_ZIP"
echo "✓ $MIC_ZIP"
