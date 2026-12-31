#!/bin/bash
# Build the "Siri Remote Mic" capture daemon (srm_captured). Pure libSystem — libnotify and
# libdispatch need no extra link flags.
set -e
cd "$(dirname "$0")"
SDK_PATH="$(xcrun --show-sdk-path --sdk macosx)"
MACOS_MIN="${HYPERVIBE_MACOS_MIN:-13.0}"
ARCH="${HYPERVIBE_ARCH:-$(uname -m)}"
clang -O2 -Wall -Wextra -Werror \
    -arch "$ARCH" \
    -isysroot "$SDK_PATH" \
    -mmacosx-version-min="$MACOS_MIN" \
    -framework CoreFoundation -framework CoreAudio srm_captured.c -o srm_captured
echo "✓ built srm_captured"
if [[ ${1:-} == --test && "$ARCH" == "$(uname -m)" ]]; then
    tmp=$(mktemp -d /private/tmp/RemoteFlowTrace.XXXXXXXX)
    trap 'rm -f "$tmp/test"; rmdir "$tmp"' EXIT
    clang -O2 -Wall -Wextra -Werror -arch "$ARCH" test_trace_session.c -framework CoreFoundation -o "$tmp/test"
    (cd "$tmp" && ./test)
fi
