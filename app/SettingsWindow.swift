//
//  SettingsWindow.swift
//  HyperVibe (settings UI)
//
//  Hosts the SwiftUI SettingsView in a clean, borderless-title window from the menu-bar app.
//

import AppKit
import SwiftUI

final class SettingsWindowController {
    private var window: NSWindow?
    private let model: SettingsModel
    private var closeObserver: NSObjectProtocol?

    init(model: SettingsModel) { self.model = model }

    deinit {
        if let obs = closeObserver { NotificationCenter.default.removeObserver(obs) }
    }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: model))
            hosting.sizingOptions = []
            let win = NSWindow(contentViewController: hosting)
            win.title = "RemoteFlow"
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden
            win.isMovableByWindowBackground = true
            win.isReleasedWhenClosed = false
            win.appearance = NSAppearance(named: .darkAqua)
            let visible = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            let height = min(780, (visible?.height ?? 804) - 24)
            win.setContentSize(NSSize(width: 760, height: height))
            win.minSize = NSSize(width: 680, height: 640)
            win.center()
            // Discard transient selection and popovers together with the closed window.
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: win, queue: .main
            ) { [weak self] _ in
                RemoteLearning.active = false
                self?.model.device.stop()
                self?.window = nil
                if let observer = self?.closeObserver { NotificationCenter.default.removeObserver(observer) }
                self?.closeObserver = nil
            }

            window = win
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
