#!/bin/bash
# Runs from a private, signature-verified staging copy, never from the download.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 022
cd "$(dirname "$0")"
[[ $EUID -eq 0 ]] || { echo "Please use RemoteFlow Mic.app"; exit 1; }
case "${1:-}" in install|remove) ;; *) exit 64 ;; esac

label=au.holodata.SiriRemoteMic.captured
service=/Library/LaunchDaemons/$label.plist
support='/Library/Application Support/SiriRemoteMic'
driver=/Library/Audio/Plug-Ins/HAL/SiriRemoteMic.driver
apple=/Applications/PacketLogger.app
marker=io.github.josssphzhou.RemoteFlow.Mic
for target in "$service" "$support" "$driver"; do
    if [[ -L "$target" || ( -e "$target" && ! -f "$support/$marker" ) ]]; then
        echo "Existing third-party microphone installation found. Remove it with its own uninstaller first." >&2
        exit 1
    fi
done
if [[ $1 == remove && ! -f "$support/$marker" ]]; then exit 0; fi
backup=$(mktemp -d /private/var/tmp/RemoteFlowMic-backup.XXXXXXXX)
chmod 700 "$backup"
if [[ $1 == install ]]; then
    mkdir "$backup/new"
    cp srm_router srm_captured "$backup/new/"
    ditto "$apple" "$backup/new/PacketLogger.app"
    chown -R root:wheel "$backup/new"
    chmod -RN "$backup/new"
    chmod -R go-w "$backup/new"
    codesign --verify --deep --strict -R='anchor apple and identifier "com.apple.PacketLogger"' "$backup/new/PacketLogger.app"
    codesign --verify --strict -R='anchor apple and identifier "com.apple.packetlogger"' "$backup/new/PacketLogger.app/Contents/Resources/packetlogger"
    touch "$backup/new/$marker"
    "$backup/new/srm_captured" --prepare
fi

replaceDriver=1
if [[ $1 == install && -d "$driver" ]] && codesign --verify --deep --strict "$driver"; then
    old=$(codesign -dvvv "$driver" 2>&1 | sed -n 's/^CDHash=//p')
    new=$(codesign -dvvv SiriRemoteMic.driver 2>&1 | sed -n 's/^CDHash=//p')
    echo "driver cdhash installed=${old:-none} package=${new:-none}"
    if [[ -n "$new" && $new == "$old" ]] && "$backup/new/srm_captured" --device; then
        replaceDriver=0
        echo "driver unchanged; leaving the installed copy in place"
    fi
fi
wasRunning=0
if launchctl print "system/$label" >/dev/null 2>&1; then
    [[ -f "$support/$marker" ]] || exit 1
    wasRunning=1
fi
for target in "$service" "$support" "$driver"; do
    if [[ -e "$target" ]]; then ditto "$target" "$backup/${target##*/}"; fi
done

restart_audio() {
    if (( replaceDriver )); then
        echo "restarting coreaudiod"
        killall -TERM coreaudiod 2>/dev/null || true
    fi
}
rollback() {
    trap - EXIT INT TERM HUP
    set +e
    launchctl bootout "system/$label" 2>/dev/null
    for target in "$service" "$support" "$driver"; do
        if [[ "$target" == "$driver" && "$replaceDriver" == 0 ]]; then continue; fi
        rm -rf "$target"
        if [[ -e "$backup/${target##*/}" ]]; then ditto "$backup/${target##*/}" "$target"; fi
    done
    restart_audio
    if (( wasRunning )); then launchctl bootstrap system "$service"; fi
    echo "Installation failed. Restored previous components. Backup: $backup" >&2
    exit 1
}
if [[ -e "$support/.live-session" ]]; then echo "Close apps using Siri Remote Mic before setup." >&2; exit 1; fi
if (( wasRunning )); then launchctl bootout "system/$label"; fi
trap rollback EXIT
trap 'exit 1' HUP INT TERM
rm -rf "$service" "$support"
if (( replaceDriver )); then rm -rf "$driver"; fi
if [[ $1 == install ]]; then
    mv "$backup/new" "$support"
    if (( replaceDriver )); then
        ditto SiriRemoteMic.driver "$driver"
        chown -R root:wheel "$driver"
        chmod -R go-w "$driver"
    fi
    install -m 644 -o root -g wheel "$label.plist" "$service"
    codesign --verify --deep --strict "$driver"
    launchctl bootstrap system "$service"
fi
restart_audio
if [[ $1 == install ]]; then
    high=0
    duration=25
    if (( ! replaceDriver )); then duration=2; fi
    for ((sec=1; sec<=duration; sec++)); do
        sleep 1
        cpu=$(ps -Ao %cpu=,comm= | awk '$2 ~ /coreaudiod$/ {sum+=$1} END {print int(sum)}')
        if (( cpu >= 85 )); then high=$((high+1)); else high=0; fi
        if (( high >= 4 )); then echo "Core Audio CPU threshold reached." >&2; exit 1; fi
    done
    launchctl print "system/$label" | grep -F "state = running" > /dev/null
    "$support/srm_captured" --device || { echo "Core Audio did not register Siri Remote Mic." >&2; exit 1; }
fi
trap - EXIT INT TERM HUP
if (( ! wasRunning )) && [[ $1 == install ]]; then rmdir "$backup" 2>/dev/null || true; fi
if [[ $1 == install ]]; then
    mkdir -p /Library/Logs/SiriRemoteMic
    chmod 755 /Library/Logs/SiriRemoteMic
    {
        echo "$(date '+%Y-%m-%d %H:%M:%S') install complete"
        echo "driver=$(stat -f '%Sm %N' -t '%Y-%m-%d %H:%M:%S' "$driver/Contents/MacOS/SiriRemoteMic")"
        codesign -dvvv "$driver" 2>&1 | sed -n 's/^CDHash=/cdhash=/p'
        echo "driver_replaced=$replaceDriver"
        if (( replaceDriver )); then echo "coreaudiod_restarted=1"; else echo "coreaudiod_restarted=0"; fi
    } >> /Library/Logs/SiriRemoteMic/install.log
    installed=$(codesign -dvvv "$driver" 2>&1 | sed -n 's/^CDHash=//p')
    packaged=$(codesign -dvvv SiriRemoteMic.driver 2>&1 | sed -n 's/^CDHash=//p')
    if [[ -z "$installed" || "$installed" != "$packaged" ]]; then
        echo "installed driver does not match the package" >&2
        exit 1
    fi
    echo "installed driver matches the package"
    chmod 644 /Library/Logs/SiriRemoteMic/install.log
    : > /Library/Logs/SiriRemoteMic/driver.log
    chmod 666 /Library/Logs/SiriRemoteMic/driver.log
fi
echo "RemoteFlow Mic $1 complete"
