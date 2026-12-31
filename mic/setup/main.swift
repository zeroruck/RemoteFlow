import AppKit

let zh = Locale.preferredLanguages.first?.hasPrefix("zh") == true
func tr(_ english: String, _ chinese: String) -> String { zh ? chinese : english }

func alert(_ title: String, _ body: String, _ choices: [String] = ["OK"]) -> Int {
    let dialog = NSAlert()
    dialog.messageText = title
    dialog.informativeText = body
    choices.forEach { dialog.addButton(withTitle: $0) }
    return dialog.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
}

func quote(_ path: String) -> String {
    "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

func apply(_ operation: String) throws {
    guard operation == "install" || operation == "remove" else { throw CocoaError(.executableLoad) }
    let path = Bundle.main.bundlePath
    let team = try String(contentsOf: Bundle.main.url(forResource: "Team", withExtension: "txt")!,
                          encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    let adhoc = team == "ADHOCBUILD"
    guard adhoc || team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let requirement = adhoc
        ? "identifier \"io.github.josssphzhou.RemoteFlow.Mic\""
        : "identifier \"io.github.josssphzhou.RemoteFlow.Mic\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
    let shell = """
        set -eu
        umask 077
        stage=$(/usr/bin/mktemp -d /private/tmp/RemoteFlowMic-install.XXXXXXXX)
        trap '/bin/rm -rf "$stage"' EXIT
        /usr/bin/ditto \(quote(path)) "$stage/Setup.app"
        cd "$stage/Setup.app"
        /usr/bin/codesign --verify --deep --strict -R='\(requirement)' .
        /bin/bash Contents/Resources/apply.sh \(operation)
        """
    let command = "/bin/bash -c " + quote(shell)
    let escaped = command.replacingOccurrences(of: "\\", with: "\\\\")
                            .replacingOccurrences(of: "\"", with: "\\\"")
    let message = operation == "install" ?
        tr("Install Siri Remote Mic with on-demand Bluetooth diagnostics and restart Core Audio.", "安装 Siri Remote Mic，按需临时开启蓝牙实时诊断，并重启系统音频。") :
        tr("Remove Siri Remote Mic and restart Core Audio.", "卸载 Siri Remote Mic 并重启系统音频。")
    let script = NSAppleScript(source: """
        with timeout of 300 seconds
            do shell script "\(escaped)" with administrator privileges with prompt "\(message)"
        end timeout
        """)
    var error: NSDictionary?
    guard let result = script?.executeAndReturnError(&error), error == nil else {
        let description = error?[NSAppleScript.errorMessage] as? String ?? "Setup failed"
        throw NSError(domain: "RemoteFlow Mic", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
    }
    print(result.stringValue ?? "")
}

let cli = CommandLine.arguments.count > 1
let installed = FileManager.default.fileExists(atPath: "/Library/Application Support/SiriRemoteMic/io.github.josssphzhou.RemoteFlow.Mic")
let operation: String
if cli {
    operation = CommandLine.arguments[1]
    if operation != "--install" && operation != "--remove" { exit(64) }
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.activate(ignoringOtherApps: true)
    var options = [installed ? tr("Update", "更新") : tr("Install", "安装"), tr("Cancel", "取消")]
    if installed { options.append(tr("Uninstall", "卸载")) }
    let choice = alert("Siri Remote Mic", tr(
        "Adds a Mac audio input for the Lightning or USB-C Siri Remote. While an app uses this input, a system service temporarily enables live Bluetooth diagnostics and runs Apple PacketLogger. It can see other Bluetooth traffic. RemoteFlow keeps no raw logs. Audio will briefly pause during setup.",
        "为 Lightning 或 USB-C 遥控器添加音频输入。应用使用此输入期间，系统服务临时开启蓝牙实时诊断并运行 Apple PacketLogger，可能读到其他蓝牙通信。RemoteFlow 不保存原始记录。安装和卸载会短暂中断音频。"), options)
    if choice == 1 { exit(0) }
    operation = choice == 2 ? "--remove" : "--install"
}

if operation == "--install" && !FileManager.default.isExecutableFile(atPath: "/Applications/PacketLogger.app/Contents/Resources/packetlogger") {
    if !cli && alert(tr("Install Apple PacketLogger first", "请先安装 Apple PacketLogger"), tr(
        "Download Additional Tools for Xcode and drag Hardware/PacketLogger.app into Applications.",
        "下载 Additional Tools for Xcode，把 Hardware 文件夹里的 PacketLogger 拖入「应用程序」。"),
        [tr("Apple Downloads", "前往 Apple 下载"), tr("Cancel", "取消")]) == 0 {
        NSWorkspace.shared.open(URL(string: "https://developer.apple.com/download/all/?q=Additional%20Tools%20for%20Xcode")!)
    }
    fputs("Missing /Applications/PacketLogger.app\n", stderr)
    exit(1)
}
do {
    try apply(String(operation.dropFirst(2)))
    if !cli {
        _ = alert("Siri Remote Mic", operation == "--install" ? tr(
            "Select Siri Remote Mic in your recording app, then hold the Siri button to speak. Bluetooth diagnostics may require a current Apple profile.",
            "在录音应用里选择 Siri Remote Mic，按住语音键说话。蓝牙诊断可能需要有效的 Apple 描述文件。") :
            tr("The microphone and service have been removed.", "麦克风和后台服务已卸载。"))
    }
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    if !cli { _ = alert(tr("Setup failed", "安装或卸载失败"), error.localizedDescription) }
    exit(1)
}
