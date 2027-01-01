import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppWheelSettingsView: View {
    let items: [AppWheelItem]
    let onSave: ([AppWheelItem]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var preview = AppWheelModel()
    @State private var editing: Edit?
    @State private var error: String?
    /// Local order so the preview and list move together before the saved config returns.
    @State private var draft: [AppWheelItem] = []
    @State private var dragSource: Int?

    private struct Edit: Identifiable {
        let id = UUID()
        let index: Int?
        let item: AppWheelItem
    }

    var body: some View {
        HStack(spacing: 0) {
            wheel
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(tr("Wheel")).font(.system(size: 20, weight: .semibold))
                    Spacer()
                    Button(rf("Done", "完成")) { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x7CC9FF))
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                }
                .frame(height: 36)
                .padding(.bottom, 16)

                if let error {
                    Text(error).foregroundStyle(.red).textSelection(.enabled).padding(.bottom, 8)
                }
                if draft.isEmpty {
                    Text(tr("Add an app, shortcut or website to the wheel."))
                        .foregroundStyle(Color(hex: 0xA3A7AE))
                } else {
                    List {
                        ForEach(Array(draft.enumerated()), id: \.offset) { index, item in
                            row(index, item)
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                        .onMove(perform: moveRows)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .environment(\.editMode, .constant(.active))
                    .frame(height: CGFloat(min(draft.count, 5)) * 54 - 4)
                    .layoutPriority(-1)
                }

                Button {
                    editing = Edit(index: nil, item: AppWheelItem(name: "", action: .launch(app: "", url: nil)))
                } label: {
                    Label(rf("Add item", "添加项目"), systemImage: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color(hex: 0x7CC9FF))
                .help(tr("Changes apply immediately. Shortcuts go to the active app."))
                .padding(.top, 18)
                Spacer(minLength: 0)
            }
            .font(.system(size: 14))
            .padding(24)
            .frame(width: 352, height: 432, alignment: .topLeading)
        }
        .frame(width: 604, height: 432)
        .foregroundStyle(Color(hex: 0xF5F6F8))
        .background(Color(hex: 0x141517))
        .environment(\.colorScheme, .dark)
        .onAppear { syncDraft(from: items) }
        .onChange(of: items) { updated in syncDraft(from: updated) }
        .sheet(item: $editing) { edit in
            AppWheelItemEditor(item: edit.item) { replacement in
                var changed = draft
                if let index = edit.index {
                    // Do not replace a different row if an external hot reload changed the list.
                    guard changed.indices.contains(index), changed[index] == edit.item else {
                        throw WheelEditError.changed
                    }
                    changed[index] = replacement
                } else { changed.append(replacement) }
                try onSave(changed)
                draft = changed
                loadPreview()
                error = nil
                editing = nil
            }
        }
    }

    private func syncDraft(from items: [AppWheelItem]) {
        if draft != items { draft = items }
        loadPreview()
    }

    private func loadPreview() {
        preview.resetHighlight()
        preview.load(draft)
    }

    private var wheel: some View {
        ZStack {
            Circle().fill(Color(hex: 0x16171B))
                .overlay(Circle().strokeBorder(Color(hex: 0x606773), lineWidth: 1))
            WheelCenter(diameter: 116)
            if !draft.isEmpty {
                let choice = preview.highlighted ?? 0
                Text(draft.indices.contains(choice) ? draft[choice].name : draft[0].name)
                    .font(.system(size: 14))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(width: 96)
                ForEach(Array(draft.enumerated()), id: \.offset) { index, item in
                    let angle = Double(index) * 2 * Double.pi / Double(draft.count)
                    icon(item)
                        .scaleEffect(preview.highlighted == index ? 1.16 : 1)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: preview.highlighted)
                        .offset(x: 84 * sin(angle), y: -84 * cos(angle))
                        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("wheelPreview"))
                            .onChanged { value in
                                if dragSource == nil { dragSource = index }
                                let target = slot(at: value.location)
                                if let source = dragSource, source != target {
                                    moveItem(from: source, to: target)
                                    dragSource = target
                                }
                            }
                            .onEnded { _ in dragSource = nil })
                }
            }
        }
        .frame(width: 220, height: 220)
        .coordinateSpace(name: "wheelPreview")
        .contentShape(Circle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                let offset = CGPoint(x: (point.x - 110) / 220, y: (110 - point.y) / 220)
                if let index = preview.sector(atOffset: offset), preview.highlighted != index {
                    preview.setHighlight(index)
                }
            case .ended: preview.setHighlight(nil)
            }
        }
        .help(tr("Touch the ring to select, press the center to open, or press Back to cancel."))
        .accessibilityHidden(true)
        .frame(width: 252, height: 432)
        .background(RadialGradient(colors: [Color(hex: 0x34393E), Color(hex: 0x1E2125), Color(hex: 0x0B0C0E)],
                                   center: UnitPoint(x: 0.45, y: 0.54), startRadius: 0, endRadius: 271))
    }

    private func icon(_ item: AppWheelItem) -> some View {
        Group {
            switch item.action {
            case .launch(nil, _):
                Image(systemName: "arrow.up.right").frame(width: 26, height: 26)
                    .background(Color(hex: 0x69768A), in: RoundedRectangle(cornerRadius: 7))
            case .keystroke:
                Image(systemName: "command").frame(width: 26, height: 26)
                    .background(Color(hex: 0x9269F4), in: RoundedRectangle(cornerRadius: 7))
            default:
                if let image = preview.icon(for: item) {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "app.dashed")
                }
            }
        }
        .font(.system(size: 14))
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)
    }

    private func row(_ index: Int, _ item: AppWheelItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(hex: 0xA3A7AE))
                .frame(width: 18, height: 32)
                .accessibilityLabel(rf("Reorder ", "重新排序 ") + item.name)
            Button {
                editing = Edit(index: index, item: item)
            } label: {
                HStack(spacing: 12) {
                    icon(item)
                    Text(item.name).lineLimit(1)
                        .foregroundStyle(Color(hex: preview.highlighted == index ? 0x7CC9FF : 0xF5F6F8))
                    if case .launch(let app?, _) = item.action, ActionVisual.applicationURL(named: app) == nil {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                            .help(tr("App not found. Choose another app."))
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(detail(item))

            Menu {
                Button(tr("Edit")) { editing = Edit(index: index, item: item) }
                Divider()
                Button(tr("Move up")) { move(index, -1) }.disabled(index == 0)
                Button(tr("Move down")) { move(index, 1) }.disabled(index == draft.count - 1)
                Divider()
                Button(tr("Delete"), role: .destructive) {
                    var changed = draft
                    changed.remove(at: index)
                    draft = changed
                    loadPreview()
                    save(changed)
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color(hex: 0xA3A7AE))
                    .frame(width: 37, height: 32)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(rf("More actions for ", "更多操作，") + item.name)
        }
        .overlay(alignment: .bottom) { Color(hex: 0x303237).frame(height: 1) }
        .onHover { inside in
            if inside { preview.setHighlight(index) }
            else if preview.highlighted == index { preview.setHighlight(nil) }
        }
    }

    private func save(_ changed: [AppWheelItem]) {
        do { try onSave(changed); error = nil }
        catch { self.error = rf("Save failed: ", "保存失败：") + error.localizedDescription }
    }

    private func move(_ index: Int, _ offset: Int) {
        moveItem(from: index, to: index + offset)
    }

    private func moveRows(from offsets: IndexSet, to destination: Int) {
        var changed = draft
        changed.move(fromOffsets: offsets, toOffset: destination)
        draft = changed
        loadPreview()
        save(changed)
    }

    private func moveItem(from source: Int, to destination: Int) {
        guard draft.indices.contains(source), draft.indices.contains(destination), source != destination else { return }
        var changed = draft
        let item = changed.remove(at: source)
        changed.insert(item, at: destination)
        draft = changed
        loadPreview()
        save(changed)
    }

    /// Slot nearest the drop angle. Sector 0 is at the top, matching the preview icons.
    private func slot(at point: CGPoint) -> Int {
        guard draft.count > 1 else { return 0 }
        let dx = point.x - 110
        let dy = 110 - point.y
        var angle = atan2(dx, dy)
        if angle < 0 { angle += 2 * .pi }
        let step = 2 * Double.pi / Double(draft.count)
        return Int((angle / step).rounded()) % draft.count
    }

    private func detail(_ item: AppWheelItem) -> String {
        switch item.action {
        case .launch(let app?, _): return app
        case .launch(_, let url?): return url
        default: return item.action.displayLabel
        }
    }
}

private enum WheelEditError: LocalizedError {
    case changed
    var errorDescription: String? { rf("The wheel changed. Reopen the editor.", "轮盘已在其他地方更新，请关闭编辑窗口后重试。") }
}

private struct AppWheelItemEditor: View {
    let onSave: (AppWheelItem) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var kind: Kind
    @State private var value: String
    @State private var error: String?
    private enum Kind: String, CaseIterable { case app = "Application", keys = "Keyboard shortcut", url = "Website" }

    init(item: AppWheelItem, onSave: @escaping (AppWheelItem) throws -> Void) {
        self.onSave = onSave
        _name = State(initialValue: item.name)
        switch item.action {
        case .launch(let app?, _): _kind = State(initialValue: .app); _value = State(initialValue: app)
        case .launch(_, let url?): _kind = State(initialValue: .url); _value = State(initialValue: url)
        case .keystroke(let keys): _kind = State(initialValue: .keys); _value = State(initialValue: keys)
        default: _kind = State(initialValue: .app); _value = State(initialValue: "")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Edit wheel item")).font(.title2.bold())
            TextField(tr("Name"), text: $name)
            Picker(tr("Type"), selection: $kind) {
                ForEach(Kind.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
            }
            .onChange(of: kind) { _ in value = ""; error = nil }
            switch kind {
            case .app:
                HStack {
                    TextField(tr("App path or bundle ID"), text: $value)
                    Button(tr("Choose app…"), action: chooseApplication)
                }
                if !value.isEmpty && ActionVisual.applicationURL(named: value) == nil {
                    Text(tr("App not found. Install it later or choose another app."))
                        .font(.caption).foregroundStyle(.orange)
                }
            case .keys:
                TextField(tr("Example: cmd+shift+p or return"), text: $value)
                Text(tr("Join keys with +. The wheel closes after running the shortcut."))
                    .font(.caption).foregroundStyle(.secondary)
            case .url:
                TextField("https://example.com", text: $value)
            }
            if let error = error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save"), action: save).keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(24).frame(width: 510)
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.title = tr("Choose app")
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        value = url.path
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
    }

    private func save() {
        let target = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let action: Action
        switch kind {
        case .app: action = .launch(app: target, url: nil)
        case .url: action = .launch(app: nil, url: target)
        case .keys:
            guard let parsed = KeyMap.parse(target), parsed.mainKey != nil else {
                error = rf("Use a key with optional modifiers, such as cmd+c.", "请输入有效快捷键，例如 cmd+c。")
                return
            }
            action = .keystroke(keys: target)
        }
        let item = AppWheelItem(name: name.trimmingCharacters(in: .whitespacesAndNewlines), action: action)
        if let message = item.validationMessage {
            if item.name.isEmpty { error = rf("Enter an item name.", message) }
            else if kind == .url { error = rf("Enter a full http or https URL.", message) }
            else { error = rf("Choose an app.", message) }
            return
        }
        do { try onSave(item) }
        catch { self.error = rf("Save failed: ", "保存失败：") + error.localizedDescription }
    }
}
