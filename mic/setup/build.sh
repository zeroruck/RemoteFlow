#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
identity=${REMOTE_FLOW_SIGN_IDENTITY:?Set the Developer ID Application signing identity, or - for an ad-hoc CI build}
# Shipping artifacts are arm64. An Intel Mac may cross-compile them for CI.
export HYPERVIBE_ARCH="${HYPERVIBE_ARCH:-arm64}"
[[ "$HYPERVIBE_ARCH" == arm64 ]] || exit 1
adhoc=0
if [[ "$identity" == "-" || "${REMOTE_FLOW_ADHOC:-}" == "1" ]]; then
    adhoc=1
    identity="-"
fi
stage=$(mktemp -d /private/tmp/RemoteFlowMic.XXXXXXXX)
app="$stage/RemoteFlow Mic.app"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res"
if [[ -n "${1:-}" ]]; then
    src=$1
else
    src="$stage/src"
    mkdir -p "$src/SiriRemoteCore/Sources/SiriRemoteCore"
    find mic -type f \( -name '*.swift' -o -name '*.c' -o -name '*.m' -o -name '*.h' -o -name '*.sh' -o -name '*.plist' \) \
        -print0 | tar -cf - --null -T - | tar -xf - -C "$src"
    cp SiriRemoteCore/Sources/SiriRemoteCore/SiriRemoteIdentity.swift \
        "$src/SiriRemoteCore/Sources/SiriRemoteCore/"
    export HYPERVIBE_OPUS_PREFIX
    export HYPERVIBE_BUILD_NUMBER="${HYPERVIBE_BUILD_NUMBER:-4}"
    HYPERVIBE_OPUS_PREFIX=$(bash dist/build-opus.sh)
    (cd "$src" && bash mic/captured/build.sh --test && bash mic/router/build.sh --test-stream && bash mic/driver/build.sh)
fi
swiftc -O -target arm64-apple-macosx13.0 mic/setup/main.swift -o "$app/Contents/MacOS/RemoteFlowMic"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>RemoteFlow Mic</string>
<key>CFBundleIdentifier</key><string>io.github.josssphzhou.RemoteFlow.Mic</string>
<key>CFBundleExecutable</key><string>RemoteFlowMic</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
</dict></plist>
PLIST
cp "$src/mic/captured/srm_captured" "$src/mic/router/srm_router" mic/setup/apply.sh \
    mic/captured/au.holodata.SiriRemoteMic.captured.plist LICENSE NOTICE \
    mic/driver/vendor/BlackHole-LICENSE.txt mic/router/Opus-LICENSE.txt "$res/"
ditto "$src/mic/driver/SiriRemoteMic.driver" "$res/SiriRemoteMic.driver"
ditto "$src/mic/driver/SiriRemoteMicCaptureTest.app" "$res/SiriRemoteMicCaptureTest.app"
cp mic/setup/measure-mic.sh "$res/measure-mic.sh"
chmod 755 "$res/measure-mic.sh"
sign_component() {
    if (( adhoc )); then
        codesign --force --options runtime --sign - "$1"
    else
        codesign --force --timestamp --options runtime --sign "$identity" "$1"
    fi
    codesign --verify --strict --deep "$1"
}
for component in "$res/srm_captured" "$res/srm_router" "$res/SiriRemoteMic.driver" "$res/SiriRemoteMicCaptureTest.app"; do
    sign_component "$component"
done
if (( adhoc )); then
    printf 'ADHOCBUILD\n' > "$res/Team.txt"
else
    codesign -dv "$res/srm_captured" 2>&1 | sed -n 's/^TeamIdentifier=//p' > "$res/Team.txt"
    grep -Eq '^[A-Z0-9]{10}$' "$res/Team.txt"
fi
for binary in "$res/srm_captured" "$res/srm_router" "$res/SiriRemoteMic.driver/Contents/MacOS/SiriRemoteMic"; do
    if otool -L "$binary" | grep -Eq '(/opt/|/usr/local/|/Users/)'; then exit 1; fi
done
if (( adhoc )); then
    codesign --force --options runtime --sign - "$app"
else
    codesign --force --timestamp --options runtime --sign "$identity" "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/RemoteFlow-Mic-arm64.zip"
echo "$stage"
