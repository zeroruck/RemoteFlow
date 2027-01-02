<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/remoteflow-still.webp">
    <img src="docs/images/remoteflow-hero.webp" width="100%" alt="RemoteFlow demo. Choose an item on the wheel, then map a remote button.">
  </picture>
</p>

<h3 align="center">Control your Mac with a Siri Remote.</h3>

This is a community fork of [JosssphZhou/RemoteFlow](https://github.com/JosssphZhou/RemoteFlow), shared under the same [GPL-3.0-or-later](LICENSE) license. It keeps the original menu bar app, app wheel, and button mappings, and adds support for the 2nd-generation Lightning Siri Remote (A2540, product `0x0314`). It also recognizes the 3rd-generation USB-C remote (A2854, `0x0315`) and the 4th-generation USB-C remote (A3592, `0x0316`, macOS 27.2.1 or later). An unknown clickpad remote can still match when it connects over Bluetooth Low Energy and exposes the remote’s Consumer, Digitizer, and Management interfaces.

<p align="center">
  <a href="https://github.com/zeroruck/RemoteFlow/releases/download/gen2-preview/RemoteFlow-0.1.0-gen2-arm64.zip"><img src="docs/images/download-mac.svg" width="216" height="46" alt="Download RemoteFlow for Mac"></a><br>
  <sub>Apple silicon · unsigned preview build from this fork</sub><br>
  <a href="https://github.com/zeroruck/RemoteFlow/releases/download/gen2-preview/RemoteFlow-0.1.0-gen2-arm64.zip">RemoteFlow app</a>
  ·
  <a href="https://github.com/zeroruck/RemoteFlow/releases/download/gen2-preview/RemoteFlow-Mic-arm64.zip">RemoteFlow Mic add-on</a>
  ·
  <a href="https://github.com/zeroruck/RemoteFlow/releases/tag/gen2-preview">gen2-preview release</a>
</p>

<p align="center">
  <a href="https://github.com/zeroruck/RemoteFlow/actions/workflows/ci.yml"><img src="https://github.com/zeroruck/RemoteFlow/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI on main"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-blue" alt="GPL-3.0-or-later"></a>
</p>

The [Chinese README](README.zh-CN.md) is the upstream translation. It has not been updated for this fork, and its download links still point at the upstream release.

The picture above is the upstream demo art. The [upstream film](https://github.com/JosssphZhou/RemoteFlow/releases/download/v0.1.0-beta.2/RemoteFlow-Wheel-EN.mp4) still plays, and it shows the original app rather than this fork’s builds.

## Compatibility

| Remote | Status in this fork |
| --- | --- |
| 2nd generation, Lightning, A2540, `0x0314` | Tested on real hardware: buttons, touch, and the app wheel. |
| 3rd generation, USB-C, A2854, `0x0315` | Supported. Upstream proved this remote. It has not been tested in this fork. |
| 4th generation, USB-C, A3592, `0x0316` | Recognized, including the capability fallback. Untested on hardware. Needs macOS 27.2.1 or later. |
| Microphone add-on | Experimental. On the 2nd-generation remote, frames decode, but Dictation producing text is not yet confirmed. |

## What’s changed from upstream

These changes are the ones on this fork’s `main`, checked against the git history after pull requests [#1](https://github.com/zeroruck/RemoteFlow/pull/1) through [#9](https://github.com/zeroruck/RemoteFlow/pull/9) and the detection commits that landed before those pull requests.

- Detect 2nd-, 3rd-, and 4th-generation clickpad remotes by product ID, with a Bluetooth Low Energy capability fallback for an unknown future remote.
- Keep detection running when `IOHIDManagerOpen` fails because an unrelated device, such as a Karabiner virtual keyboard, is present. Virtual devices are ignored.
- Do not seize a Magic Keyboard, Magic Trackpad, or Magic Mouse. Classic Bluetooth keyboards and trackpads stay with macOS.
- Show the app wheel and touch monitor in English when the Mac is not using Chinese. The hard-coded Chinese wheel strings now go through the same bilingual helper as the rest of the app.
- Add one-click actions for Mission Control, App Exposé, and Show Desktop. These do not depend on a synthesized `ctrl+arrow` shortcut.
- Make **Record** in the mapping editor capture shortcuts, including system chords such as `ctrl+up` and `cmd+space`, and modifier-only chords.
- Add mouse **Back** and **Forward** actions, using mouse button numbers 3 and 4.
- Keep the app-wheel selection when a center click lands off the middle of the pad. A new touch has to travel before it can change the highlighted item.
- Keep wheel icons with their items when the list is reordered. Rows can be dragged in the list, and icons can be dragged around the wheel preview.
- Show each button’s extra gestures in the settings window, beside the remote, instead of in a cramped popover. The window is larger so those rows can scroll.
- Allow a hold time down to 0.1 seconds, in 0.05 second steps. A configured `holdThreshold` of 0.15 stays 0.15 when Settings opens.
- Put an editable number beside every tuning slider. The field and the slider stay in sync, and the field commits on Return or when focus leaves.
- Start microphone capture when a system client such as `corespeechd` opens the virtual input, and write capture logs that can be read without root.
- Decode 2nd-generation length-prefixed Opus frames, and log decoded level, frame rate, and packet handles once a second.
- Raise quiet remote speech to a normal level before Dictation hears it, and log the level both before and after that gain. This gain, the PacketLogger shutdown order, the `bluetoothd` readiness check, and optional hold-to-talk capture were ported from [jjsessa/RemoteFlow](https://github.com/jjsessa/RemoteFlow). The Bluetooth checks follow Glide; the MIT notice is in [NOTICE](NOTICE).
- Leave the touch interface unseized so the pointer can keep receiving input. Hold-to-talk capture stays off unless `/Library/Application Support/SiriRemoteMic/hold-to-talk` exists, so Dictation can still open the microphone the way push-to-talk already does.

## Install the preview build

These zips are ad-hoc signed. They are not notarized, so macOS will refuse a normal double-click until you clear the download quarantine.

1. Pair the remote. On the Mac, open **System Settings → Bluetooth**. Hold **Back + Volume Up** on the remote, near the Mac, then select the remote in the Bluetooth list.
2. Download the [app zip](https://github.com/zeroruck/RemoteFlow/releases/download/gen2-preview/RemoteFlow-0.1.0-gen2-arm64.zip) and unzip it.
3. Move **RemoteFlow.app** to **Applications**.
4. Clear quarantine, then open the app:

```sh
xattr -dr com.apple.quarantine /Applications/RemoteFlow.app
open /Applications/RemoteFlow.app
```

   You can also right-click **RemoteFlow.app** and choose **Open**.
5. Allow **Accessibility** and **Input Monitoring** for RemoteFlow in **System Settings → Privacy & Security**. Relaunch RemoteFlow after granting them.
6. Each update needs those permissions removed and added again. Quit RemoteFlow, then run:

```sh
tccutil reset Accessibility io.github.josssphzhou.RemoteFlow
tccutil reset ListenEvent io.github.josssphzhou.RemoteFlow
```

   Open the new build and grant both permissions again.

Quit other remote utilities before you start. RemoteFlow pauses the macOS remote service so Music does not open, and restores it when RemoteFlow quits normally.

## Microphone add-on

The add-on is optional and experimental. It asks for your administrator password.

1. Install Apple PacketLogger. Download [Additional Tools for Xcode](https://developer.apple.com/download/all/?q=Additional%20Tools%20for%20Xcode), then copy `Hardware/PacketLogger.app` into **Applications**.
2. Download the [mic zip](https://github.com/zeroruck/RemoteFlow/releases/download/gen2-preview/RemoteFlow-Mic-arm64.zip) and unzip it.
3. Clear quarantine if macOS blocks the setup app:

```sh
xattr -dr com.apple.quarantine "$HOME/Downloads/RemoteFlow Mic.app"
```

   Use the folder where you unzipped it.
4. Open **RemoteFlow Mic.app**, choose **Install**, and approve the administrator prompt.
5. In the dictation or recording app, select **Siri Remote Mic** and allow microphone access. Hold the Siri button while you speak.

More detail is in the [mic setup guide](mic/setup/README.md). That guide’s download link still points at the upstream notarized build. Use the fork zip above for this preview.

## Known issues

- Volume Up, Volume Down, and Mute are always sent to macOS as native volume keys. The default layout leaves them unbound, and macOS still changes the volume or mute state.
- The preview builds are unsigned. Gatekeeper needs the quarantine step above, and an update needs the privacy permissions granted again.
- The microphone path is experimental. On the 2nd-generation remote, audio frames decode, but Dictation text is not yet confirmed.
- 4th-generation hardware has not been tested in this fork.

## Build from source

With Xcode and the macOS SDK installed, run these commands from the repository root.

```sh
cd app
./build.sh
HYPERVIBE_VERSION=0.1.0 HYPERVIBE_SIGN_MODE=adhoc ./create_app_bundle.sh
open RemoteFlow.app
```

Local builds use ad hoc signing. RemoteFlow uses private macOS frameworks, so a macOS update can affect compatibility.

## Credits

RemoteFlow was created by [JosssphZhou](https://github.com/JosssphZhou/RemoteFlow). This fork does not replace that project. Please send upstream bugs and feature ideas to the [original repository](https://github.com/JosssphZhou/RemoteFlow/issues).

Based on [codex-siri-remote](https://github.com/luobosibing2/codex-siri-remote) and [SiriRemoteForge](https://github.com/HOLODATA-COM/SiriRemoteForge). See [NOTICE](NOTICE) and the [GPL-3.0-or-later license](LICENSE).
