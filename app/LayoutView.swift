import SwiftUI
import AppKit
import CoreGraphics
import UniformTypeIdentifiers

struct LayoutView: View {
    let config: Config
    private let onSave: ((Config) -> Void)?
    private let openWheel: () -> Void
    @Binding private var learning: Bool
    @State private var selectedKey: String?
    @State private var selectedMode: String?
    @State private var editLayer: String?

    init(config: Config, onSave: ((Config) -> Void)? = nil,
         learning: Binding<Bool> = .constant(false),
         openWheel: @escaping () -> Void = {}) {
        self.config = config
        self.onSave = onSave
        self.openWheel = openWheel
        _learning = learning
    }

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            RemoteView(highlightedKey: .constant(selectedKey == "button.select" ? "select" : selectedKey),
                       onSelect: select)
                .frame(width: 184, height: 628)
            if let key = selectedKey, let save = onSave {
                MappingPanel(config: config, key: key, selectedMode: $selectedMode,
                             editLayer: $editLayer, save: save, openWheel: openWheel,
                             close: { selectedKey = nil })
                    .id(key)
                    .frame(maxHeight: .infinity)
            } else if onSave != nil {
                Text(rf("Click a button to customize it.", "点按遥控器上的按键即可自定义。"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color(hex: 0xA3A7AE))
                    .frame(width: 344)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { RemoteLearning.active = learning }
            .onChange(of: learning) { active in
                if active { selectedKey = nil }
                RemoteLearning.active = active
            }
            .onReceive(NotificationCenter.default.publisher(for: RemoteLearning.picked)) { note in
                guard learning, let key = note.object as? String else { return }
                select(key)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                guard let window = note.object as? NSWindow, window.title == "RemoteFlow" else { return }
                stopLearning()
                selectedKey = nil
            }
            .onDisappear { stopLearning() }
    }

    private func stopLearning() {
        RemoteLearning.active = false
        learning = false
    }

    private func select(_ key: String) {
        stopLearning()
        selectedKey = key == "select" ? "button.select" : key
    }

    private var anchorY: CGFloat {
        switch selectedKey {
        case "button.power": return 32.5
        case "button.siri": return 228
        case "button.tv", "button.menu": return 244.5
        case "button.playPause": return 324.5
        case "button.volumeUp": return 330.25
        case "button.mute": return 404.5
        case "button.volumeDown": return 398.75
        case "ring.up": return 62
        case "ring.down": return 176
        default: return 119
        }
    }
}

private struct MappingPanel: View {
    let config: Config
    let key: String
    @Binding var selectedMode: String?
    @Binding var editLayer: String?
    let save: (Config) -> Void
    let openWheel: () -> Void
    let close: () -> Void

    @State private var more = false
    @State private var editing: Slot?
    @State private var showAdd = false
    @State private var addIsMode = false
    @State private var addName = ""
    @State private var addTargetMode = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Slot {
        let key: String
        let label: String
    }

    private static let names = [
        "ring.up": "Ring ↑", "ring.down": "Ring ↓", "ring.left": "Ring ←", "ring.right": "Ring →",
        "button.select": "Center click", "button.siri": "Siri / voice", "button.playPause": "Play / Pause",
        "button.mute": "Mute", "button.volumeUp": "Volume +", "button.volumeDown": "Volume −",
        "button.tv": "TV", "button.menu": "Back", "button.power": "Power", "touch": "Gestures",
        "swipe.up": "Swipe ↑", "swipe.down": "Swipe ↓", "swipe.left": "Swipe ←",
        "swipe.right": "Swipe →", "tap.two": "Two-finger tap"
    ]
    private static let gestures = ["swipe.up", "swipe.down", "swipe.left", "swipe.right", "tap.two"]

    private var slots: [Slot] {
        if key == "touch" { return Self.gestures.map { Slot(key: $0, label: Self.names[$0]!) } }
        if Self.gestures.contains(key) { return [Slot(key: key, label: "Action")] }
        var items = [Slot(key: key, label: "Tap"), Slot(key: key + ".double", label: "Double-tap"),
                     Slot(key: key + ".hold", label: "Hold")]
        if more {
            items += [Slot(key: key + ".triple", label: "Triple-tap"),
                      Slot(key: key + ".hold2", label: rf("Long hold", "长按第二段")),
                      Slot(key: key + ".hold3", label: rf("Extra-long hold", "长按第三段"))]
        }
        return items
    }

    private var mode: String {
        if let selectedMode, config.modes[selectedMode] != nil { return selectedMode }
        return config.defaultModeName
    }

    private var sortedModeNames: [String] { config.modes.keys.sorted() }
    private var layerNames: [String] {
        var names = Set<String>()
        for m in config.modes.values {
            for action in m.bindings.values {
                if case .layer(let name) = action { names.insert(name) }
            }
        }
        return names.sorted()
    }

    private var layer: String? {
        editLayer.flatMap { layerNames.contains($0) ? $0 : nil }
    }

    private func keyFor(_ raw: String) -> String {
        layer.map { "\($0).\(raw)" } ?? raw
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showAdd {
                addPopover
            } else if let slot = editing {
                let binding = keyFor(slot.key)
                HStack {
                    Button { editing = nil } label: {
                        Label(tr(Self.names[key] ?? key), systemImage: "chevron.left")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(hex: 0x7CC9FF))
                    Spacer()
                    Text(tr(slot.label)).fontWeight(.semibold)
                }
                .padding(.bottom, 18)
                ActionSlotEditor(action: config.modes[mode]?.bindings[binding],
                                 modeNames: sortedModeNames) { action in
                    save(config.setBinding(binding, to: action, inMode: mode))
                    editing = nil
                }
                .id("\(mode)/\(binding)")
            } else {
                HStack(spacing: 8) {
                    Text(tr(Self.names[key] ?? key))
                        .font(.system(size: 18, weight: .semibold))
                        .lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 0)
                    profileMenu
                }
                .padding(.bottom, 12)
                let controller = previewController()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(slots, id: \.key) { slot in
                            slotRow(slot, controller)
                            Rectangle().fill(Color(hex: 0x303237)).frame(height: 1)
                        }
                    }
                }
                footer.padding(.top, 14)
            }
        }
        .padding(20)
        .frame(width: 360)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(hex: 0x141517))
        .foregroundStyle(Color(hex: 0xF5F6F8))
        .environment(\.colorScheme, .dark)
        .onExitCommand(perform: close)
    }

    // Ask the live mapping engine which binding wins, including per-app layer overrides.
    private final class Preview: ActionExecutor {
        func execute(_ action: Action, payload: EventPayload?) {}
    }

    private func previewController() -> Controller {
        let engine = MappingEngine(config: config)
        engine.switchMode(to: mode)
        let controller = Controller(engine: engine, executor: Preview())
        if let layer { controller.pushLayer(layer) }
        return controller
    }

    private func slotRow(_ slot: Slot, _ controller: Controller) -> some View {
        let action = controller.resolvedAction(for: slot.key)
        let inherited = action != nil && config.modes[mode]?.bindings[keyFor(slot.key)] == nil
        let caption = action.map(label) ?? rf("Not set", "未设置")
        return Button { editing = slot } label: {
            HStack {
                Text(tr(slot.label)).font(.system(size: 14, weight: .medium))
                Spacer()
                if inherited { Text(tr("Inherited")).font(.caption).foregroundStyle(.secondary) }
                Text(verbatim: caption)
                    .lineLimit(1).minimumScaleFactor(0.83)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(action == nil ? Color(hex: 0xA3A7AE) : .white)
                    .padding(.horizontal, 5)
                    .frame(width: 112, height: 32)
                    .background(LinearGradient(colors: action == nil ? [Color(hex: 0x202125)] : [Color(hex: 0x36383D), Color(hex: 0x28292E)],
                                               startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(action == nil ? 0.045 : 0.19)))
            }
            .frame(height: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mapping." + slot.key)
        .help(caption)
    }

    private func label(_ action: Action) -> String {
        switch action {
        case .shell(let command):
            return tr(command.hasPrefix("# RemoteFlow keys: ") ? "Key sequence" : "Shell")
        case .applescript: return "AppleScript"
        case .launch(nil, let url?) where url.hasPrefix("shortcuts://run-shortcut?"):
            return URLComponents(string: url)?.queryItems?.first { $0.name == "name" }?.value ?? tr("Shortcut")
        case .workflow(let intent): return rf(action.displayLabel, tr(intent.rawValue))
        case .media(let key), .mouse(let key): return rf(action.displayLabel, tr(key))
        case .mode(let name), .layer(let name): return name
        case .brightness(let level): return "\(Int(level * 100))%"
        default: return tr(action.displayLabel)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if key != "touch", !Self.gestures.contains(key) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { more.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Text(more ? rf("Less", "收起") : rf("More gestures", "更多手势"))
                        Image(systemName: more ? "chevron.up" : "chevron.down").font(.system(size: 10))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color(hex: 0xA3A7AE))
            }
            if key == "button.select" || key.hasPrefix("ring.") {
                Menu(tr("Gestures")) {
                    ForEach(Self.gestures, id: \.self) { gesture in
                        Button(tr(Self.names[gesture]!)) { editing = Slot(key: gesture, label: Self.names[gesture]!) }
                    }
                }
                .fixedSize()
            }
            Spacer(minLength: 0)
            if key == "button.tv" {
                Button(rf("Edit wheel", "编辑轮盘")) {
                    close()
                    DispatchQueue.main.async { openWheel() }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color(hex: 0x7CC9FF))
                .accessibilityIdentifier("mapping.wheel")
            } else {
                Button(rf("Done", "完成"), action: close)
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(hex: 0x7CC9FF))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 12, weight: .medium))
    }

    private func title(for name: String) -> String {
        if name == config.defaultModeName { return rf("All apps", "所有应用") }
        if let id = config.appsByMode[name]?.sorted().first { return Self.friendlyApp(id) }
        return name
    }

    private var profileMenu: some View {
        Menu {
            Picker(tr("App profile"), selection: Binding(get: { mode }, set: { selectedMode = $0 })) {
                Text(title(for: config.defaultModeName)).tag(config.defaultModeName)
                ForEach(sortedModeNames.filter { $0 != config.defaultModeName }, id: \.self) { m in
                    Text(verbatim: title(for: m)).tag(m)
                }
            }
            .pickerStyle(.inline)
            if !layerNames.isEmpty {
                Picker(tr("Layer"), selection: $editLayer) {
                    Text(rf("Base", "基本按键")).tag(String?.none)
                    ForEach(layerNames, id: \.self) { name in Text(verbatim: name).tag(String?.some(name)) }
                }
            }
            Divider()
            Button(tr("Add…")) {
                addName = ""
                addIsMode = false
                addTargetMode = config.defaultModeName
                showAdd = true
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: layer == nil ? "globe" : "square.stack.3d.up")
                Text(verbatim: [title(for: mode), layer].compactMap { $0 }.joined(separator: " / "))
                    .lineLimit(1).truncationMode(.middle)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .frame(maxWidth: 136)
        .fixedSize(horizontal: true, vertical: true)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("mapping.profile")
    }

    private var addPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $addIsMode) {
                Text(tr("App profile")).tag(false)
                Text(tr("Mode")).tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if addIsMode {
                TextField(rf("Mode name", "模式名称"), text: $addName).textFieldStyle(.roundedBorder)
                Text(rf("Assign a Mode action to switch to this profile.", "将按键动作设为「模式」即可切换到此配置。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 6) {
                    TextField(rf("App bundle ID","应用标识符"), text: $addName)
                        .textFieldStyle(.roundedBorder)
                    Button { chooseApp() } label: { Image(systemName: "folder") }
                        .help(tr("Choose app"))
                }
                HStack(spacing: 6) {
                    Text(tr("uses mode")).font(.system(size: 11)).foregroundStyle(.secondary)
                    Picker("", selection: $addTargetMode) {
                        ForEach(sortedModeNames, id: \.self) { Text($0 == config.defaultModeName ? rf("New profile","新建配置") : $0).tag($0) }
                    }.labelsHidden().frame(width: 130)
                }
            }
            HStack {
                Spacer()
                Button(tr("Cancel")) { showAdd = false }
                Button(tr("Create")) { createAdd() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(addName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Open an app-picker (scoped to /Applications) and fill the bundle-id field from the chosen app.
    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = tr("Choose")
        if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier {
            addName = id
        }
    }

    private func createAdd() {
        let name = addName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { showAdd = false; return }
        if addIsMode {
            save(config.addMode(name, inherits: config.defaultModeName))
            selectedMode = name
        } else {
            let own = addTargetMode == config.defaultModeName
            let target = own ? name : addTargetMode
            let base = own && config.modes[target] == nil ? config.addMode(target, inherits: config.defaultModeName) : config
            save(base.setAppProfile(bundleID: name, mode: target))
            selectedMode = target
        }
        editLayer = nil
        showAdd = false
    }

    private static func friendlyApp(_ id: String) -> String {
        let known: [String: String] = [
            "com.apple.Music": "Apple Music",
            "com.apple.Safari": "Safari",
            "com.apple.TV": "Apple TV",
            "com.apple.finder": "Finder",
            "com.apple.mail": "Mail",
            "com.microsoft.VSCode": "VS Code",
            "com.google.Chrome": "Chrome",
            "com.apple.iWork.Keynote": "Keynote",
            "com.apple.Preview": "Preview",
            "com.apple.systempreferences": "System Settings",
        ]
        if let n = known[id] { return n }
        let last = id.split(separator: ".").last.map(String.init) ?? id
        return last.prefix(1).uppercased() + last.dropFirst()
    }

}

/// Edits are local to the selected slot until Return or Save confirms them.
private struct ActionSlotEditor: View {
    let action: Action?
    let modeNames: [String]
    let onChange: (Action?) -> Void

    enum Kind: String, CaseIterable, Identifiable {
        case none = "None", keystroke = "Keystroke", pushToTalk = "Push to talk",
             workflow = "Workflow",
             media = "Media", mouse = "Mouse",
             launchApp = "Launch app", openURL = "Open URL", shell = "Shell", shortcut = "Shortcut", sequence = "Key sequence",
             applescript = "AppleScript", space = "Switch space", brightness = "Brightness",
             layer = "Layer", mode = "Mode", repeatKey = "Repeat key",
             fullscreen = "Full screen", minimize = "Minimise",
             closeWindow = "Close window", appWheel = "App wheel",
             missionControl = "Mission Control", appExpose = "App windows",
             showDesktop = "Show desktop"
        var id: String { rawValue }
    }

    @State private var kind: Kind = .none
    @State private var text: String = ""
    @State private var pick: String = ""
    @State private var value: Double = 0
    // Preserved so editing one field of a multi-field action doesn't reset the others (#8):
    @State private var repDelay: Double = 0.3       // repeatKey timing, kept from the loaded action
    @State private var repInterval: Double = 0.045
    @State private var altLaunch: String = ""       // the launch field NOT being edited (url ↔ app)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker(tr("Action"), selection: Binding(get: { kind }, set: { newKind in
                guard newKind != kind else { return }
                kind = newKind
                resetParamsForKind()
            })) {
                Text(tr(Kind.none.rawValue)).tag(Kind.none)
                Section(tr("Keys & media")) {
                    Text(tr(Kind.keystroke.rawValue)).tag(Kind.keystroke)
                    Text(tr(Kind.workflow.rawValue)).tag(Kind.workflow)
                    Text(tr(Kind.pushToTalk.rawValue)).tag(Kind.pushToTalk)
                    Text(tr(Kind.repeatKey.rawValue)).tag(Kind.repeatKey)
                    Text(tr(Kind.media.rawValue)).tag(Kind.media)
                    Text(tr(Kind.mouse.rawValue)).tag(Kind.mouse)
                    Text(tr(Kind.brightness.rawValue)).tag(Kind.brightness)
                }
                Section(tr("Apps & web")) {
                    Text(tr(Kind.appWheel.rawValue)).tag(Kind.appWheel)
                    Text(tr(Kind.missionControl.rawValue)).tag(Kind.missionControl)
                    Text(tr(Kind.appExpose.rawValue)).tag(Kind.appExpose)
                    Text(tr(Kind.showDesktop.rawValue)).tag(Kind.showDesktop)
                    Text(tr(Kind.fullscreen.rawValue)).tag(Kind.fullscreen)
                    Text(tr(Kind.minimize.rawValue)).tag(Kind.minimize)
                    Text(tr(Kind.closeWindow.rawValue)).tag(Kind.closeWindow)
                    Text(tr(Kind.launchApp.rawValue)).tag(Kind.launchApp)
                    Text(tr(Kind.openURL.rawValue)).tag(Kind.openURL)
                }
                Section(tr("Scripting")) {
                    Text(tr(Kind.shortcut.rawValue)).tag(Kind.shortcut)
                    Text(tr(Kind.sequence.rawValue)).tag(Kind.sequence)
                    Text(tr(Kind.shell.rawValue)).tag(Kind.shell)
                    Text(tr(Kind.applescript.rawValue)).tag(Kind.applescript)
                }
                Section(tr("Modes & layers")) {
                    Text(tr(Kind.mode.rawValue)).tag(Kind.mode)
                    Text(tr(Kind.layer.rawValue)).tag(Kind.layer)
                    Text(tr(Kind.space.rawValue)).tag(Kind.space)
                }
            }

            param
            HStack {
                Spacer()
                Button(tr("Save"), action: commit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(kind != .none && build() == nil)
            }
        }
        .onAppear(perform: load)
    }

    @ViewBuilder private var param: some View {
        switch kind {
        case .none:
            Text(rf("Inherit or use default", "继承上级或默认操作")).foregroundStyle(.secondary).font(.system(size: 12))
        case .fullscreen, .minimize, .closeWindow, .appWheel,
             .missionControl, .appExpose, .showDesktop:
            EmptyView()
        case .keystroke, .repeatKey, .pushToTalk:
            HStack {
                TextField("cmd+shift+t", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(commit)
                KeyCapture(value: $text).frame(width: 112, height: 32)
            }
            if !text.isEmpty && KeyMap.parse(text) == nil {
                Text(rf("Unknown key combination", "无法识别此快捷键")).foregroundStyle(.orange)
            } else if kind == .pushToTalk {
                Text(tr("fires on press AND on release")).font(.caption).foregroundStyle(.secondary)
            }
        case .shortcut:
            TextField(rf("Shortcut name", "快捷指令名称"), text: $text).textFieldStyle(.roundedBorder).onSubmit(commit)
        case .sequence:
            TextField("cmd+c, cmd+v", text: $text).textFieldStyle(.roundedBorder).onSubmit(commit)
            if !text.isEmpty && build() == nil {
                Text(rf("Enter up to 32 comma-separated shortcuts.", "用英文逗号分隔，最多 32 组快捷键。"))
                    .font(.caption).foregroundStyle(.orange)
            }
        case .shell:
            TextField(rf("Shell command", "Shell 命令"), text: $text).textFieldStyle(.roundedBorder).onSubmit(commit)
        case .applescript:
            TextField(rf("AppleScript source", "AppleScript 脚本"), text: $text).textFieldStyle(.roundedBorder).onSubmit(commit)
        case .launchApp:
            TextField(rf("App name", "应用名称"), text: $text).textFieldStyle(.roundedBorder).onSubmit(commit)
        case .openURL:
            TextField("https://…", text: $text).textFieldStyle(.roundedBorder).onSubmit(commit)
        case .workflow:
            enumPicker(WorkflowIntent.allCases.map(\.rawValue))
        case .media:  enumPicker(["playpause","next","previous","volup","voldown","mute"])
        case .mouse:  enumPicker(["click","rightclick","back","forward","scroll","move"])
        case .space:  enumPicker(["left","right"])
        case .mode:   enumPicker(modeNames.isEmpty ? ["global"] : modeNames)
        case .layer:
            HStack(spacing: 8) {
                enumPicker(modeNames.isEmpty ? ["global"] : modeNames)
                Text(rf("Tap to toggle, hold to switch briefly", "轻按切换，按住临时启用"))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }

        case .brightness:
            HStack {
                Slider(value: $value, in: 0...1)
                Text("\(Int(value * 100))%").monospacedDigit()
            }
        }
    }

    private func enumPicker(_ options: [String]) -> some View {
        Picker(tr(kind.rawValue), selection: $pick) {
            ForEach(options, id: \.self) { Text(tr($0)).tag($0) }
        }
    }

    private func load() {
        guard let a = action else { kind = .none; return }
        switch a {
        case .keystroke(let k):       kind = .keystroke; text = k
        case .workflow(let intent):   kind = .workflow; pick = intent.rawValue
        case .pushToTalk(let k):      kind = .pushToTalk; text = k
        case .media(let k):           kind = .media; pick = k
        case .mouse(let op):          kind = .mouse; pick = op
        case .launch(nil, let url?) where url.hasPrefix("shortcuts://run-shortcut?"):
            kind = .shortcut; text = URLComponents(string:url)?.queryItems?.first(where: { $0.name == "name" })?.value ?? ""
        case .launch(let app, let url):
            if let app = app { kind = .launchApp; text = app; altLaunch = url ?? "" }
            else { kind = .openURL; text = url ?? ""; altLaunch = "" }
        case .shell(let c):
            if c.hasPrefix("# RemoteFlow keys: ") { kind = .sequence; text = String(c.dropFirst("# RemoteFlow keys: ".count)) }
            else { kind = .shell; text = c }
        case .applescript(let s):     kind = .applescript; text = s
        case .mode(let to):           kind = .mode; pick = to
        case .layer(let n):           kind = .layer; pick = n
        case .space(let d):           kind = .space; pick = d < 0 ? "left" : "right"
        case .fullscreen:             kind = .fullscreen
        case .minimize:               kind = .minimize
        case .closeWindow:            kind = .closeWindow
        case .appWheel:               kind = .appWheel
        case .missionControl:         kind = .missionControl
        case .appExpose:              kind = .appExpose
        case .showDesktop:            kind = .showDesktop
        case .repeatKey(let k, let d, let i): kind = .repeatKey; text = k; repDelay = d; repInterval = i
        case .brightness(let v):      kind = .brightness; value = v
        }
    }

    /// On a type change, clear params so a leftover value from the previous type is never written as
    /// the new type; seed sensible defaults for the picker-based types.
    private func resetParamsForKind() {
        text = ""; altLaunch = ""; repDelay = 0.3; repInterval = 0.045; value = 0
        switch kind {
        case .workflow:     pick = WorkflowIntent.primary.rawValue
        case .media:        pick = "playpause"
        case .mouse:        pick = "click"
        case .space:        pick = "left"
        case .layer, .mode: pick = modeNames.first ?? "global"
        default:            pick = ""
        }
    }


    private func commit() {
        let result = build()
        guard kind == .none || result != nil else { NSSound.beep(); return }
        onChange(result)
    }

    private func build() -> Action? {
        switch kind {
        case .none:        return nil
        case .keystroke:   return KeyMap.parse(text) == nil ? nil : .keystroke(keys: text)
        case .workflow:    return WorkflowIntent(rawValue: pick).map(Action.workflow)
        case .pushToTalk:  return KeyMap.parse(text) == nil ? nil : .pushToTalk(keys: text)
        case .repeatKey:   return KeyMap.parse(text) == nil ? nil : .repeatKey(keys: text, delay: repDelay, interval: repInterval)
        case .media:       return .media(key: pick.isEmpty ? "playpause" : pick)
        case .mouse:       return .mouse(op: pick.isEmpty ? "click" : pick)
        case .launchApp:   return text.isEmpty ? nil : .launch(app: text, url: altLaunch.isEmpty ? nil : altLaunch)
        case .openURL:     return text.isEmpty ? nil : .launch(app: altLaunch.isEmpty ? nil : altLaunch, url: text)
        case .shortcut:
            guard !text.isEmpty, var url = URLComponents(string:"shortcuts://run-shortcut") else { return nil }
            url.queryItems = [URLQueryItem(name:"name",value:text)]
            return .launch(app:nil,url:url.string)
        case .sequence:
            let keys = text.split(separator:",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in:.whitespaces) }
            guard !keys.isEmpty, keys.count <= 32, keys.allSatisfy({ KeyMap.parse($0) != nil }) else { return nil }
            return .shell(command: "# RemoteFlow keys: " + keys.joined(separator:","))
        case .shell:       return text.isEmpty ? nil : .shell(command: text)
        case .applescript: return text.isEmpty ? nil : .applescript(script: text)
        case .space:       return .space(direction: pick == "left" ? -1 : 1)
        case .fullscreen:  return .fullscreen
        case .minimize:    return .minimize
        case .closeWindow: return .closeWindow
        case .appWheel:    return .appWheel
        case .missionControl: return .missionControl
        case .appExpose:   return .appExpose
        case .showDesktop: return .showDesktop
        case .layer:       return pick.isEmpty ? nil : .layer(pick)
        case .mode:        return pick.isEmpty ? nil : .mode(to: pick)
        case .brightness:  return .brightness(value)
        }
    }
}

/// Records one combination. The mapping editor sits in the settings window of a menu-bar
/// app, so Record activates the app, makes that window key, and listens with a local
/// monitor plus an event tap while recording.
private struct KeyCapture: NSViewRepresentable {
    @Binding var value: String

    func makeNSView(context: Context) -> CaptureButton {
        let button = CaptureButton(frame: .zero)
        button.bezelStyle = .rounded
        button.target = button
        button.action = #selector(CaptureButton.toggle)
        button.setAccessibilityIdentifier("mapping.record")
        button.refresh()
        return button
    }

    func updateNSView(_ button: CaptureButton, context: Context) {
        button.assign = { value = $0 }
    }

    static func dismantleNSView(_ button: CaptureButton, coordinator: ()) {
        button.stopRecording(commit: nil)
    }

    final class CaptureButton: NSButton {
        var assign: ((String) -> Void)?
        private var recording = false
        private var heldModifiers: KeyChordFormat.Modifiers = []
        private var monitor: Any?
        private var tap: CFMachPort?
        private var tapSource: CFRunLoopSource?
        override var acceptsFirstResponder: Bool { true }

        deinit { stopCapture() }

        func refresh() {
            title = recording ? rf("Press keys…", "请按键…") : rf("Record", "录制")
            toolTip = rf("Press Esc to cancel", "按 Esc 取消")
        }

        @objc func toggle() {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
            _ = window?.makeFirstResponder(self)
            if recording {
                stopRecording(commit: nil)
            } else {
                recording = true
                heldModifiers = []
                refresh()
                startCapture()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { stopRecording(commit: nil) }
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if recording, event.type == .keyDown {
                handleKeyDown(keyCode: event.keyCode, flags: event.modifierFlags, isRepeat: event.isARepeat)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        override func keyDown(with event: NSEvent) {
            if recording {
                handleKeyDown(keyCode: event.keyCode, flags: event.modifierFlags, isRepeat: event.isARepeat)
            } else {
                super.keyDown(with: event)
            }
        }

        override func flagsChanged(with event: NSEvent) {
            if recording {
                handleFlags(event.modifierFlags)
            } else {
                super.flagsChanged(with: event)
            }
        }

        fileprivate func handleTap(type: CGEventType, keyCode: UInt16, flags: CGEventFlags, isRepeat: Bool) {
            guard recording else { return }
            if type == .flagsChanged {
                handleFlags(Self.modifierFlags(from: flags))
            } else if type == .keyDown {
                handleKeyDown(keyCode: keyCode, flags: Self.modifierFlags(from: flags), isRepeat: isRepeat)
            }
        }

        fileprivate var eventTap: CFMachPort? { tap }

        private func startCapture() {
            stopCapture()
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                guard let self, self.recording else { return event }
                if event.type == .flagsChanged {
                    self.handleFlags(event.modifierFlags)
                } else {
                    self.handleKeyDown(keyCode: event.keyCode, flags: event.modifierFlags, isRepeat: event.isARepeat)
                }
                return nil
            }
            startTap()
        }

        private func startTap() {
            let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
            guard let created = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(mask),
                callback: { _, type, event, refcon in
                    guard let refcon else { return Unmanaged.passUnretained(event) }
                    let button = Unmanaged<CaptureButton>.fromOpaque(refcon).takeUnretainedValue()
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        if let tap = button.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                        return Unmanaged.passUnretained(event)
                    }
                    guard button.recording else { return Unmanaged.passUnretained(event) }
                    let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                    let flags = event.flags
                    let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                    DispatchQueue.main.async {
                        button.handleTap(type: type, keyCode: keyCode, flags: flags, isRepeat: isRepeat)
                    }
                    return nil
                },
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else {
                rmDebug("⌨️ Record: event tap unavailable — system shortcuts may not be captured")
                return
            }
            tap = created
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
            tapSource = source
            if let source {
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            }
            CGEvent.tapEnable(tap: created, enable: true)
        }

        private func stopCapture() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: false)
            }
            if let tapSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes)
            }
            tap = nil
            tapSource = nil
        }

        fileprivate func stopRecording(commit combo: String?) {
            guard recording || combo != nil else {
                stopCapture()
                return
            }
            recording = false
            heldModifiers = []
            stopCapture()
            refresh()
            if let combo { assign?(combo) }
        }

        private func handleKeyDown(keyCode: UInt16, flags: NSEvent.ModifierFlags, isRepeat: Bool) {
            guard recording, !isRepeat else { return }
            if keyCode == KeyChordFormat.escapeKeyCode {
                stopRecording(commit: nil)
                return
            }
            if KeyChordFormat.modifierKeyCodes.contains(keyCode) { return }
            guard let combo = KeyChordFormat.combo(keyCode: keyCode, modifiers: Self.modifiers(from: flags)) else {
                NSSound.beep()
                return
            }
            stopRecording(commit: combo)
        }

        private func handleFlags(_ flags: NSEvent.ModifierFlags) {
            guard recording else { return }
            let current = Self.modifiers(from: flags)
            if !current.isEmpty {
                heldModifiers.formUnion(current)
                return
            }
            // All modifiers are up. A modifier-only chord finishes here; a chord that already
            // included a main key was committed on key-down.
            if let combo = KeyChordFormat.modifierChord(heldModifiers) {
                stopRecording(commit: combo)
            }
        }

        private static func modifiers(from flags: NSEvent.ModifierFlags) -> KeyChordFormat.Modifiers {
            var modifiers: KeyChordFormat.Modifiers = []
            if flags.contains(.control) { modifiers.insert(.control) }
            if flags.contains(.option) { modifiers.insert(.option) }
            if flags.contains(.shift) { modifiers.insert(.shift) }
            if flags.contains(.command) { modifiers.insert(.command) }
            if flags.contains(.function) { modifiers.insert(.function) }
            return modifiers
        }

        private static func modifierFlags(from flags: CGEventFlags) -> NSEvent.ModifierFlags {
            var result: NSEvent.ModifierFlags = []
            if flags.contains(.maskControl) { result.insert(.control) }
            if flags.contains(.maskAlternate) { result.insert(.option) }
            if flags.contains(.maskShift) { result.insert(.shift) }
            if flags.contains(.maskCommand) { result.insert(.command) }
            if flags.contains(.maskSecondaryFn) { result.insert(.function) }
            return result
        }
    }
}

@MainActor
enum LayoutSnapshot {
    static func renderAndExit(to path: String) {
        let config = ConfigStore.loadConfig()
        let renderer = ImageRenderer(
            content: LayoutView(config: config)
                .frame(width: 352, height: 704)
                .background(Color(hex: 0x0B0C0E))
        )
        renderer.scale = 2.0
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("snapshot: render failed\n".utf8))
            exit(1)
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            print("📸 wrote layout snapshot → \(path)")
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("snapshot: write failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
