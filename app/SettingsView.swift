import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var device: DeviceInfo

    init(model: SettingsModel) {
        self.model = model
        self.device = model.device
    }

    /// Read the SMAppService registration after each change.
    @State private var launchAtLogin = false
    @State private var launchAtLoginError: String?

    private enum Panel: String, Identifiable {
        case wheel, tuning
        var id: String { rawValue }
    }
    @State private var panel: Panel?
    @State private var learning = false
    @State private var setup = !FileManager.default.fileExists(atPath: ConfigStore.path.path)
    @State private var problem: String?
    @AppStorage("autoSend") private var autoSend = false
    private var legacy: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/siriremote/config.jsonc")
    }
    private func start(_ source: URL?) {
        do {
            let text = try source.map { try String(contentsOf: $0, encoding: .utf8) } ?? ConfigStore.minimalFallback
            let config = try ConfigLoader.load(text)
            try Data(text.utf8).write(to: ConfigStore.path, options: .withoutOverwriting)
            model.config = config
            model.tune = TuneSettings(seed: config.settings)
            problem = nil
            setup = false
        } catch { problem = error.localizedDescription }
    }

    var body: some View {
        GeometryReader { bounds in
            let scale = min(1, (bounds.size.height - 68) / 628)
            ZStack {
                RadialGradient(colors: [Color(hex: 0x34393E), Color(hex: 0x1E2125), Color(hex: 0x0B0C0E)],
                               center: UnitPoint(x: 0.45, y: 0.54), startRadius: 0, endRadius: 300)
                if setup {
                    RemoteView(highlightedKey: .constant(nil))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .disabled(true)
                        .scaleEffect(scale)
                    welcome
                } else if let config = model.config {
                    LayoutView(config: config, onSave: save, learning: $learning, openWheel: { present(.wheel) })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    moreMenu
                        .frame(width: 32, height: 30)
                        .padding(.top, 7).padding(.trailing, 9)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    if learning {
                        Button(rf("Press a button or click to cancel", "按下实体键，点此取消")) { learning = false }
                            .buttonStyle(.plain)
                            .padding(.vertical, 6).padding(.horizontal, 12)
                            .background(.regularMaterial, in: Capsule())
                            .keyboardShortcut(.cancelAction)
                            .padding(.bottom, 9)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                } else {
                    ProgressView(tr("Loading config…"))
                }
            }
            .frame(width: bounds.size.width, height: bounds.size.height)
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .sheet(item: $panel) { page in
            switch page {
            case .wheel:
                if let config = model.config {
                    AppWheelSettingsView(items: config.settings.appWheel) { items in
                        model.config = try ConfigStore.saveAppWheel(items)
                    }
                }
            case .tuning:
                tuning
                    .onAppear { if model.connected { device.start() } }
                    .onChange(of: model.connected) { connected in
                        if connected { device.start() } else { device.stop() }
                    }
                    .onDisappear { device.stop() }
            }
        }
        .alert(rf("Couldn’t save settings", "无法保存设置"),
               isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button(rf("OK", "好")) { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }

    private func save(_ newConfig: Config) {
        do {
            try ConfigStore.save(newConfig)
            model.config = newConfig
        } catch {
            problem = error.localizedDescription
        }
    }

    private func present(_ page: Panel) {
        learning = false
        if page == .tuning {
            launchAtLogin = LaunchAtLogin.state.isOn
        }
        panel = page
    }

    private var moreMenu: some View {
        Menu {
            Button {
                learning.toggle()
            } label: {
                Label(learning ? rf("Cancel learning", "取消识别") : rf("Learn buttons", "识别遥控器按键"),
                      systemImage: "appletvremote.gen4")
            }
            Button { present(.wheel) } label: {
                Label(tr("Wheel"), systemImage: "circle.hexagongrid")
            }
            Divider()
            Button { present(.tuning) } label: {
                Label(tr("Tuning"), systemImage: "slider.horizontal.3")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(hex: 0xBCC1C7))
                .frame(width: 32, height: 30)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityIdentifier("remote.more")
        .fixedSize()
        .accessibilityLabel(rf("More", "更多"))
        .help(rf("Learn buttons, wheel and tuning", "识别按键、轮盘与调校"))
    }

    private var welcome: some View {
        let migrate = FileManager.default.fileExists(atPath: legacy.path)
        return VStack(spacing: 14) {
            Text("RemoteFlow").font(.system(size: 23, weight: .semibold))
            Text(rf("Click a button to customize it.", "点按遥控器上的按键即可自定义。"))
                .foregroundStyle(Color(hex: 0xB7BCC2))
                .padding(.bottom, 12)
            if let url = Bundle.main.url(forResource: "wheel", withExtension: "jsonc") {
                setupButton(rf("Use recommended controls", "使用推荐配置"), primary: true) { start(url) }
            }
            setupButton(rf("Start with no bindings", "从空白配置开始")) { start(nil) }
            if migrate {
                Button(rf("Copy my HyperVibe settings", "复制原 HyperVibe 配置")) { start(legacy) }
                    .buttonStyle(.link)
                Text(rf("Only import trusted settings. They may run scripts.", "请只导入可信配置，其中可能包含脚本。"))
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, migrate ? 28 : 52)
        .padding(.top, 146)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(stops: [.init(color: Color(hex: 0x141517, opacity: 0), location: 0),
                                           .init(color: Color(hex: 0x141517, opacity: 0.97), location: 0.36),
                                           .init(color: Color(hex: 0x141517), location: 0.68)],
                                   startPoint: .top, endPoint: .bottom))
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func setupButton(_ title: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: primary ? .semibold : .medium))
                .foregroundStyle(primary ? Color(hex: 0x141517) : .white)
                .frame(width: 232, height: 38)
                .background(primary ? Color(hex: 0xF5F6F8) : .white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var tuning: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tr("Tuning")).font(.title2.bold())
                Spacer()
                Button(rf("Done", "完成")) { panel = nil }.keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Form {
                deviceSection
                cursorSection
                accelerationSection
                clickSection
                circularSection
                buttonsSection
                Section {
                    Toggle(rf("Send after Typeless dictation", "Typeless 听写后自动发送"), isOn: $autoSend)
                } footer: {
                    Text(rf("Presses Return in a recognized Codex input after a remote dictation paste.", "遥控听写内容粘贴到已识别的 Codex 输入框后，自动按回车。"))
                }
                startupSection
                footerSection
            }
            .formStyle(.grouped)
        }
        .frame(width: 490, height: 540)
    }

    private func batterySymbol(_ pct: Int) -> String {
        switch pct {
        case ..<13:  return "battery.0percent"
        case ..<38:  return "battery.25percent"
        case ..<63:  return "battery.50percent"
        case ..<88:  return "battery.75percent"
        default:     return "battery.100percent"
        }
    }

    private func batteryTint(_ pct: Int) -> Color {
        pct < 20 ? .red : (pct < 40 ? .orange : .secondary)
    }

    // MARK: - Device

    private var deviceSection: some View {
        Section {
            if model.connected {
                if let pct = device.battery {
                    LabeledContent {
                        HStack(spacing: 6) {
                            Image(systemName: batterySymbol(pct)).foregroundStyle(batteryTint(pct))
                            Text("\(pct)%").monospacedDigit()
                        }
                    } label: { rowLabel(tr("Battery"), "bolt.fill") }
                }
                if let fw = device.firmware {
                    LabeledContent {
                        Text(fw).monospacedDigit().foregroundStyle(.secondary)
                    } label: { rowLabel(tr("Firmware"), "cpu") }
                }
                if let addr = device.address {
                    LabeledContent {
                        Text(addr)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    } label: { rowLabel(tr("Bluetooth address"), "dot.radiowaves.left.and.right") }
                }
                if let name = device.name {
                    LabeledContent {
                        Text(name)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    } label: { rowLabel(tr("Serial"), "number") }
                }
                if let vid = device.vendorID, let pid = device.productID {
                    LabeledContent {
                        Text("\(vid) / \(pid)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } label: { rowLabel(tr("Vendor / Product"), "tag") }
                }
                if !device.interfaces.isEmpty {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(device.interfaces) { i in
                                HStack(spacing: 8) {
                                    Text(i.usageDescription)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 92, alignment: .leading)
                                    Text(i.label).font(.system(size: 11))
                                    Spacer()
                                    Text("in \(i.maxInput) / feat \(i.maxFeature)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(.top, 4)
                    } label: {
                        rowLabel("HID interfaces (\(device.interfaces.count))", "list.bullet.indent")
                    }
                }
            } else {
                Text(tr("Remote not connected"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text(tr("Device"))
                Spacer()
                Button {
                    device.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .disabled(device.refreshing)
                .help(rf("Refresh device information", "刷新设备信息"))
            }
        } footer: {
            Text(rf("Use a Mac microphone for dictation.", "请使用 Mac 的麦克风听写。"))
                .font(.system(size: 11))
        }
    }

    // MARK: - Sections

    private var cursorSection: some View {
        Section {
            slider(icon: "cursorarrow.motionlines", title: tr("Speed"),
                   value: $model.tune.cursorSpeed, range: 0.1...3.0,
                   minIcon: "tortoise.fill", maxIcon: "hare.fill",
                   display: { String(format: "%.2f×", $0) })
            slider(icon: "hand.raised.fill", title: tr("Steadiness"),
                   value: $model.tune.cursorDeadzone, range: 0.0...0.02,
                   minIcon: "scribble.variable", maxIcon: "hand.raised.fill",
                   display: { String(format: "%.0f", $0 * 1000) })
            Toggle(isOn: $model.tune.findCursorEnabled) {
                rowLabel(tr("Find cursor on shake"), "cursorarrow.rays")
            }
            Toggle(isOn: $model.tune.focusFollowsCursor) {
                rowLabel(tr("Focus app under cursor"), "macwindow.on.rectangle")
            }
        } header: {
            Text(tr("Cursor"))
        } footer: {
            Text(rf("Increase steadiness to filter small finger movements. Shake the remote to locate the pointer.\n\nFocus app under cursor brings a full-screen or maximized app to the front when you point at it on another display.", "提高稳定性可减少手指抖动。晃动可定位指针，悬停聚焦适用于占满另一块屏幕的应用。"))
        }
    }

    private var accelerationSection: some View {
        Section {
            slider(icon: "tortoise.fill", title: tr("Slow-move factor"),
                   value: $model.tune.accelMin, range: 0.2...1.0,
                   minIcon: "tortoise.fill", maxIcon: "cursorarrow.motionlines",
                   display: { String(format: "%.2f×", $0) })
            slider(icon: "hare.fill", title: tr("Fast-move factor"),
                   value: $model.tune.accelMax, range: 1.0...4.0,
                   minIcon: "cursorarrow.motionlines", maxIcon: "hare.fill",
                   display: { String(format: "%.2f×", $0) })
            slider(icon: "arrow.down.forward", title: tr("Slow threshold"),
                   value: $model.tune.accelLowSpeed, range: 0.002...0.03,
                   minIcon: "tortoise.fill", maxIcon: "hare.fill",
                   display: { String(format: "%.0f", $0 * 1000) })
            slider(icon: "arrow.up.forward", title: tr("Fast threshold"),
                   value: $model.tune.accelHighSpeed, range: 0.02...0.12,
                   minIcon: "tortoise.fill", maxIcon: "hare.fill",
                   display: { String(format: "%.0f", $0 * 1000) })
        } header: {
            Text(tr("Pointer Acceleration"))
        } footer: {
            Text(rf("Move slowly for precision or quickly to cover more distance. The speed increases gradually between the two thresholds.", "轻移手指可精确定位，快速滑动可跨越更远距离。"))
        }
    }

    private var clickSection: some View {
        Section {
            slider(icon: "hand.tap.fill", title: tr("Press sensitivity"),
                   value: $model.tune.clickRiseThreshold, range: 0.04...0.25,
                   minIcon: "hare.fill", maxIcon: "tortoise.fill",
                   display: { String(format: "%.2f", $0) })
            slider(icon: "arrow.up.and.down.and.arrow.left.and.right", title: tr("Move tolerance"),
                   value: $model.tune.pressMoveMax, range: 0.01...0.06,
                   minIcon: "smallcircle.filled.circle.fill", maxIcon: "circle",
                   display: { String(format: "%.3f", $0) })
        } header: {
            Text(tr("Click"))
        } footer: {
            Text(rf("Pressing to click freezes the cursor so it doesn't drift. Lower sensitivity freezes more readily; higher move tolerance keeps it from feeling stuck.", "按下时暂时固定指针，避免漂移。"))
        }
    }

    private var buttonsSection: some View {
        Section {
            slider(icon: "clock", title: tr("Long-press time"),
                   value: holdThresholdBinding, range: 0.1...1.2, step: 0.05,
                   minIcon: "hare.fill", maxIcon: "tortoise.fill",
                   display: { String(format: "%.2fs", $0) })
            slider(icon: "hand.tap.fill", title: tr("Double-tap speed"),
                   value: $model.tune.doubleTapWindow, range: 0.15...0.6,
                   minIcon: "hare.fill", maxIcon: "tortoise.fill",
                   display: { String(format: "%.2fs", $0) })
            slider(icon: "rectangle.on.rectangle", title: tr("Spaces Mode timeout"),
                   value: $model.tune.spacesModeWindow, range: 2.0...15.0,
                   minIcon: "hare.fill", maxIcon: "tortoise.fill",
                   display: { String(format: "%.0fs", $0) })
        } header: {
            Text(tr("Buttons"))
        } footer: {
            Text(rf("Long-press time: how long to hold a button before its \u{201C}.hold\u{201D} fires. Double-tap speed: the window for a second tap to trigger a \u{201C}.double\u{201D} binding instead of a second single press. Spaces Mode timeout: after long-pressing ring-up to arm desktop switching, how long without a left/right switch before it disarms.", "调整长按、连按识别时间及切换桌面的等待时间。"))
        }
    }

    private var circularSection: some View {
        Section {
            Toggle(isOn: $model.tune.circularEnabled) {
                rowLabel(tr("Circular scroll"), "arrow.clockwise")
            }
            if model.tune.circularEnabled {
                slider(icon: "circle.dashed", title: tr("Outer ring only"),
                       value: $model.tune.circularMinRadius, range: 0.15...0.45,
                       minIcon: "smallcircle.filled.circle.fill", maxIcon: "circle",
                       display: { String(format: "%.0f%%", $0 * 100) })
                slider(icon: "timer", title: tr("Start resistance"),
                       value: $model.tune.circularStartThreshold, range: 0.1...1.5,
                       minIcon: "hare.fill", maxIcon: "tortoise.fill",
                       display: { String(format: "%.0f°", $0 * 180 / .pi) })
                slider(icon: "speedometer", title: tr("Scroll speed"),
                       value: $model.tune.circularPixelsPerRadian, range: 40...400,
                       minIcon: "tortoise.fill", maxIcon: "hare.fill",
                       display: { String(format: "%.0f", $0) })
                slider(icon: "wind", title: tr("Smoothness"),
                       value: $model.tune.circularScrollEase, range: 0.1...0.6,
                       minIcon: "tortoise.fill", maxIcon: "hare.fill",
                       display: { String(format: "%.2f", $0) })

                // Show velocity gain as a curve, because four numbers do not tell you what the
                // wheel will feel like, and the shape does.
                VStack(alignment: .leading, spacing: 10) {
                    rowLabel(tr("Speed response"), "chart.xyaxis.line")
                    AccelCurveView(accelMin: model.tune.circularAccelMin,
                                   accelMax: model.tune.circularAccelMax,
                                   lowSpeed: model.tune.circularAccelLowSpeed,
                                   highSpeed: model.tune.circularAccelHighSpeed,
                                   curve: model.tune.circularAccelCurve)
                }
                .padding(.vertical, 2)

                slider(icon: "tortoise.fill", title: tr("Slow gain"),
                       value: $model.tune.circularAccelMin, range: 0.1...1.5,
                       minIcon: "minus", maxIcon: "plus",
                       display: { String(format: "%.2f×", $0) })
                slider(icon: "hare.fill", title: tr("Fast gain"),
                       value: $model.tune.circularAccelMax, range: 1.0...5.0,
                       minIcon: "minus", maxIcon: "plus",
                       display: { String(format: "%.2f×", $0) })
                slider(icon: "point.topleft.down.curvedto.point.bottomright.up", title: tr("Curve shape"),
                       value: $model.tune.circularAccelCurve, range: 0.4...4.0,
                       minIcon: "arrow.up.right", maxIcon: "arrow.turn.up.right",
                       display: { String(format: "%.1f", $0) })

                Toggle(isOn: $model.tune.circularInvert) {
                    rowLabel(tr("Reverse direction"), "arrow.left.arrow.right")
                }
            }
        } header: {
            Text(tr("Circular Scroll"))
        } footer: {
            Text(rf("Slide a finger around the outer ring to scroll.", "沿触控板外环滑动即可滚动。"))
        }
        .animation(.easeInOut(duration: 0.22), value: model.tune.circularEnabled)
    }

    private var startupSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { launchAtLogin },
                set: { wanted in
                    do {
                        try LaunchAtLogin.setEnabled(wanted)
                        launchAtLoginError = nil
                    } catch {
                        launchAtLoginError = error.localizedDescription
                    }
                    // Always re-read the real registration rather than trusting `wanted`, so the
                    // switch cannot sit in a position macOS did not actually accept.
                    launchAtLogin = LaunchAtLogin.state.isOn
                }
            )) {
                rowLabel(tr("Start at login"), "arrow.up.forward.app")
            }
            .disabled(LaunchAtLogin.state == .unavailable)
        } header: {
            Text(tr("Startup"))
        } footer: {
            Text(launchAtLoginError.map { "Couldn't change it: \($0)" }
                 ?? LaunchAtLogin.note
                 ?? rf("Start RemoteFlow when you log in.", "登录 Mac 后自动启动 RemoteFlow。"))
                .font(.system(size: 11))
                .foregroundStyle(launchAtLoginError == nil ? Color.secondary : Color.red)
        }
    }

    private var footerSection: some View {
        Section {
            Button(role: .destructive) {
                withAnimation { model.resetToDefaults() }
            } label: {
                rowLabel(tr("Reset to defaults"), "arrow.counterclockwise")
            }
        } footer: {
            Text(rf("Button, ring, and swipe mappings live in ~/.config/remoteflow/config.jsonc", "按键与手势保存在 ~/.config/remoteflow/config.jsonc"))
                .font(.system(size: 11))
        }
    }

    // MARK: - Reusable rows

    private func rowLabel(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(.tint).frame(width: 18)
            Text(tr(title)).font(.system(size: 13))
        }
    }

    /// Show the configured hold time as-is. A SwiftUI slider writes its range minimum back
    /// when the stored value sits below that minimum, which used to turn 0.15 into 0.2 as
    /// soon as Settings opened. Values already inside 0.1...1.2 are left untouched.
    private var holdThresholdBinding: Binding<Double> {
        Binding(
            get: { model.tune.holdThreshold },
            set: { proposed in
                let current = model.tune.holdThreshold
                if current >= 0.1, current <= 1.2, abs(proposed - current) < 0.000_5 {
                    return
                }
                // A hand-edited value outside the slider stays until the thumb actually moves.
                if current < 0.1 || current > 1.2 {
                    let thumb = min(1.2, max(0.1, current))
                    if abs(proposed - thumb) < 0.000_5 { return }
                }
                model.tune.holdThreshold = min(1.2, max(0.1, proposed))
            }
        )
    }

    private func slider(icon: String, title: String, value: Binding<Double>,
                        range: ClosedRange<Double>, step: Double? = nil,
                        minIcon: String, maxIcon: String,
                        display: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                rowLabel(title, icon)
                Spacer()
                Text(display(value.wrappedValue))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 9) {
                Image(systemName: minIcon).font(.system(size: 11)).foregroundStyle(.tertiary)
                if let step {
                    Slider(value: value, in: range, step: step)
                } else {
                    Slider(value: value, in: range)
                }
                Image(systemName: maxIcon).font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
    }
}
