Ad-hoc signed Apple silicon builds from this fork, with clickpad Siri Remote support for:

- 2nd generation Lightning (A2540, product 0x0314)
- 3rd generation USB-C (A2854, product 0x0315)
- 4th generation USB-C (A3592; USB product 0x0316, Bluetooth HID treated as the same ID with a capability fallback)

These zips are not Developer ID signed or notarized. After download:

1. Remove quarantine: `xattr -dr com.apple.quarantine /path/to/RemoteFlow.app` and the same for the unzipped RemoteFlow Mic.app.
2. Move RemoteFlow.app to Applications, open it, then re-grant Accessibility and Input Monitoring.
3. Optional mic: install Apple PacketLogger from Additional Tools for Xcode into Applications, then open RemoteFlow Mic.app and choose Install.

The microphone path is verified on 3rd-generation hardware upstream. 2nd- and 4th-generation voice frames are expected to match but have not been hardware-tested in this fork. The 4th-generation remote needs macOS 27.2.1 or later.
