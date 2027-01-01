//
//  MissionControl.swift
//  HyperVibe
//
//  Mission Control, App Exposé, and Show Desktop.
//
//  A synthesized Ctrl+Up does not open Mission Control: WindowServer reads the real
//  hardware modifier state, the same reason synthesized Ctrl+Arrow does not switch
//  Spaces. Mission Control is opened by launching the system app. App Exposé and
//  Show Desktop are not separate apps, so they are sent to the Dock with
//  CoreDockSendNotification — the notification names the Mission Control binary
//  itself handles. No key events are posted.
//

import AppKit
import Darwin

enum MissionControl {
    private static let missionControlPaths = [
        "/System/Applications/Mission Control.app",
        "/Applications/Mission Control.app",
    ]

    static func openMissionControl() {
        if let url = missionControlURL() {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error {
                    rmDebug("🖥 Mission Control launch failed: \(error.localizedDescription)")
                    _ = DockNotification.send("com.apple.expose.awake")
                } else {
                    rmDebug("🖥 Mission Control launched")
                }
            }
            return
        }
        if DockNotification.send("com.apple.expose.awake") {
            rmDebug("🖥 Mission Control toggled through the Dock")
        } else {
            rmDebug("🖥 Mission Control is unavailable")
        }
    }

    static func openAppExpose() {
        if DockNotification.send("com.apple.expose.front.awake") {
            rmDebug("🖥 App Exposé toggled through the Dock")
        } else {
            rmDebug("🖥 App Exposé is unavailable")
        }
    }

    static func showDesktop() {
        if DockNotification.send("com.apple.showdesktop.awake") {
            rmDebug("🖥 Show Desktop toggled through the Dock")
        } else {
            rmDebug("🖥 Show Desktop is unavailable")
        }
    }

    private static func missionControlURL() -> URL? {
        for path in missionControlPaths where FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.exposelauncher")
    }
}

/// Private Dock entry point. Loaded at runtime so a missing symbol fails closed
/// instead of refusing to launch the app.
private enum DockNotification {
    private typealias Send = @convention(c) (CFString, Int32) -> Void

    private static let sendFunction: Send? = {
        let path = "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/HIServices.framework/Versions/A/HIServices"
        guard let handle = dlopen(path, RTLD_LAZY),
              let symbol = dlsym(handle, "CoreDockSendNotification") else {
            return nil
        }
        return unsafeBitCast(symbol, to: Send.self)
    }()

    static func send(_ name: String) -> Bool {
        guard let sendFunction else { return false }
        sendFunction(name as CFString, 0)
        return true
    }
}
