#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

OPUS_PREFIX="${HYPERVIBE_OPUS_PREFIX:-$(brew --prefix opus 2>/dev/null || echo /opt/homebrew)}"
OPUS_STATIC="$OPUS_PREFIX/lib/libopus.a"
SDK_PATH="$(xcrun --show-sdk-path --sdk macosx)"
MACOS_MIN="${HYPERVIBE_MACOS_MIN:-13.0}"
ARCH="${HYPERVIBE_ARCH:-$(uname -m)}"
TARGET="$ARCH-apple-macosx$MACOS_MIN"
HOST_ARCH="$(uname -m)"
MODULE_CACHE="/private/tmp/srm-router-module-cache"
mkdir -p "$MODULE_CACHE"
export CLANG_MODULE_CACHE_PATH="$MODULE_CACHE"

[ -f "$OPUS_STATIC" ] || {
    echo "static libopus not found: $OPUS_STATIC" >&2
    echo "install it first: brew install opus" >&2
    exit 1
}

clang -c -O2 -Wall -Wextra -Werror \
    -arch "$ARCH" \
    -isysroot "$SDK_PATH" \
    -mmacosx-version-min="$MACOS_MIN" \
    SiriRemoteMicRingWriter.c \
    -o SiriRemoteMicRingWriter.o

clang -c -O2 -Wall -Wextra -Werror \
    -arch "$ARCH" \
    -isysroot "$SDK_PATH" \
    -mmacosx-version-min="$MACOS_MIN" \
    MonitorAudioRing.c \
    -o MonitorAudioRing.o

build_router() {
    local output=$1 writer=$2
    shift 2
    swiftc -O "$@" \
        -sdk "$SDK_PATH" \
        -target "$TARGET" \
        -import-objc-header router_shim.h \
        -I"$OPUS_PREFIX/include" \
        "$OPUS_STATIC" \
        -framework AVFoundation -framework IOKit \
        ../OpusVoiceDecoder.swift VoiceFrameParser.swift VoiceLevel.swift PklgTailReader.swift \
        MonitorPlayer.swift SiriRemoteMicRouter.swift \
        ../../SiriRemoteCore/Sources/SiriRemoteCore/SiriRemoteIdentity.swift \
        "$writer" MonitorAudioRing.o \
        -o "$output"
}

build_router srm_router SiriRemoteMicRingWriter.o

if [[ "$ARCH" == "$HOST_ARCH" ]]; then
    swiftc \
        -sdk "$SDK_PATH" \
        -target "$TARGET" \
        VoiceFrameParser.swift VoiceLevel.swift PklgTailReader.swift test_parser.swift \
        -o test_parser

    # Jitter-buffer render logic: the one live-audio-only path we can validate offline.
    clang -O2 -Wall -Wextra -Werror \
        -arch "$ARCH" \
        -isysroot "$SDK_PATH" \
        -mmacosx-version-min="$MACOS_MIN" \
        test_monitor_ring.c MonitorAudioRing.c \
        -o test_monitor_ring

    ./test_parser
    ./test_monitor_ring
    if [[ "${1:-}" == "--test-stream" ]]; then
        workspace=$(mktemp -d "${TMPDIR:-/private/tmp}/srm-test.XXXXXXXX")
        trap 'rm -f "$workspace"/{writer.o,router,stream}; rmdir "$workspace"' EXIT
        clang -O2 -Wall -Wextra -Werror -arch "$ARCH" -DSRM_OFFLINE_TEST -mmacosx-version-min="$MACOS_MIN" \
            -c SiriRemoteMicRingWriter.c -o "$workspace/writer.o"
        build_router "$workspace/router" "$workspace/writer.o" -D SRM_OFFLINE_TEST
        clang -O2 -Wall -Wextra -Werror -arch "$ARCH" -DSRM_OFFLINE_TEST -I"$OPUS_PREFIX/include" \
            test_stream.c "$OPUS_STATIC" -o "$workspace/stream"
        "$workspace/stream" "$workspace/router"
    fi
else
    echo "skipping router runtime tests while cross-compiling $ARCH on $HOST_ARCH"
fi
echo "router build: PASS"
