#!/bin/bash
# Open Siri Remote Mic for N seconds and print per-second levels. No sudo.
set -euo pipefail
seconds=${1:-15}
here=$(cd "$(dirname "$0")" && pwd)
probe=""
for candidate in \
    "$here/SiriRemoteMicCaptureTest.app/Contents/MacOS/SiriRemoteMicCaptureTest" \
    "$here/../Resources/SiriRemoteMicCaptureTest.app/Contents/MacOS/SiriRemoteMicCaptureTest"
do
    if [[ -x $candidate ]]; then probe=$candidate; break; fi
done
[[ -n $probe ]] || { echo "SiriRemoteMicCaptureTest is missing from this download." >&2; exit 1; }
if (( EUID == 0 )); then
    echo "Run this as the logged-in user, without sudo." >&2
    exit 1
fi
echo "Hold the Siri button and speak. Allow Microphone for Siri Remote Mic Capture Test if macOS asks."
echo "A silent result here does not mean Dictation failed. Check /tmp/srm-last.wav after the capture ends."
exec "$probe" "$seconds"
