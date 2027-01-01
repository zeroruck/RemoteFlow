import Foundation

struct RemoteVoiceFrame {
    let connectionHandle: String
    let attributeHandle: UInt16
    let sequence: UInt16
    let opusPayload: Data
}

struct VoiceFrameParser {
    private static let signature: [UInt8] = [0x04, 0x00, 0x1B]
    private var pending: [Int: (size: Int, data: [UInt8], name: String)] = [:]
    private let allowedNames: Set<String>?
    private var liveHandle: Int?
    private var voiceAttribute: UInt16?
    private(set) var notifications = 0
    private(set) var largeNotifications = 0
    private(set) var reassembled = 0
    private(set) var candidates = 0

    private let remoteAddress: UInt64?
    private(set) var matchedRows = 0
    private(set) var ignoredRows = 0
    private(set) var lastIgnored = ""

    init(remoteProduct: String? = nil, remoteAddress: UInt64? = nil) {
        self.remoteAddress = remoteAddress
        if let product = remoteProduct {
            allowedNames = [product.lowercased(), "siri remote", "apple tv remote",
                            "siriremote", "appletvremote", "siri 遥控器", "apple tv 遥控器"]
        } else {
            allowedNames = nil   // Offline fixtures and binary replay.
        }
    }

    static func address<S: StringProtocol>(_ field: S) -> UInt64? {
        var value: UInt64 = 0
        let bytes = field.utf8
        guard bytes.count == 17 || bytes.count == 12 else { return nil }
        for (index, byte) in bytes.enumerated() {
            if bytes.count == 17 && index % 3 == 2 {
                guard byte == 58 || byte == 45 else { return nil }
                continue
            }
            let digit: UInt8
            switch byte {
            case 48...57: digit = byte - 48
            case 65...70: digit = byte - 55
            case 97...102: digit = byte - 87
            default: return nil
            }
            value = (value << 4) | UInt64(digit)
        }
        return value
    }

    mutating func parse(_ line: String) -> RemoteVoiceFrame? {
        // PacketLogger anhdtr contains a device address before the display name.
        // Match that column even when PacketLogger omits or changes the name.
        if line.contains("\t") {
            var columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            while let last = columns.last, last.isEmpty || last == "\r" { columns.removeLast() }
            if columns.count == 6 {
                if allowedNames != nil {
                    guard let remoteAddress, Self.address(columns[1]) == remoteAddress else { return nil }
                    matchedRows += 1
                }
                guard columns[4] == "RECV" else { return nil }
                let payload = columns[5].split(whereSeparator: { $0.isWhitespace })
                let frame = parsePayload(payload, handleField: columns[3], name: "")
                if frame == nil { noteIgnored(handle: columns[3], payload: payload) }
                return frame
            }
            guard columns.count == 5 else { return nil }
        }

        let fields = line.split(whereSeparator: { $0.isWhitespace })
        guard let index = fields.firstIndex(of: "RECV"), index >= 1 else { return nil }
        var name = ""
        if let allowedNames {
            guard let time = fields[..<(index - 1)].firstIndex(where: {
                let parts = $0.split(separator: ":")
                return parts.count == 3 && parts[1].count == 2 && parts[1].allSatisfy(\.isNumber)
            }) else { return nil }
            name = fields[(time + 1)..<(index - 1)].joined(separator: " ").lowercased()
            guard allowedNames.contains(name)
                    || (remoteAddress != nil && Self.address(name) == remoteAddress) else { return nil }
            matchedRows += 1
        }
        let payload = fields[(index + 1)...]
        let frame = parsePayload(payload, handleField: fields[index - 1], name: name)
        if frame == nil { noteIgnored(handle: fields[index - 1], payload: payload) }
        return frame
    }

    private mutating func noteIgnored<C: Collection>(handle: Substring, payload: C) where C.Element == Substring {
        ignoredRows += 1
        let prefix = payload.prefix(8).joined(separator: " ")
        lastIgnored = "handle=\(handle) bytes=\(payload.count) prefix=\(prefix)"
    }

    private mutating func parsePayload<C: Collection>(_ hex: C, handleField: Substring, name: String)
    -> RemoteVoiceFrame? where C.Element == Substring {
        guard handleField.count == 6, handleField.hasPrefix("0x"),
              let handle = Int(handleField.dropFirst(2), radix: 16),
              handle <= 0x0EFF, liveHandle == nil || liveHandle == handle else { return nil }
        guard (5...271).contains(hex.count) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count)
        for field in hex {
            guard field.count == 2, let byte = UInt8(field, radix: 16) else { return nil }
            bytes.append(byte)
        }
        return parseACL(bytes, expectedHandle: handle, name: name)
    }

    // Reassemble only possible voice PDUs. The 1-byte Opus length caps each at 267 bytes.
    mutating func parseACL(_ bytes: [UInt8], expectedHandle: Int? = nil, name: String = "") -> RemoteVoiceFrame? {
        guard bytes.count >= 5 else { return nil }
        let header = Int(bytes[0]) | Int(bytes[1]) << 8
        let handle = header & 0x0FFF
        guard expectedHandle == nil || expectedHandle == handle else { return nil }
        let previous = pending.removeValue(forKey: handle)
        guard bytes.count == 4 + Int(bytes[2]) + (Int(bytes[3]) << 8) else { return nil }
        let fragment = bytes.dropFirst(4)
        var size: Int
        var data: [UInt8]
        switch header >> 12 {
        case 0, 2:
            guard fragment.count >= 4 else { return nil }
            size = 4 + Int(bytes[4]) + (Int(bytes[5]) << 8)
            guard (14...267).contains(size), fragment.count <= size else { return nil }
            data = Array(fragment)
        case 1:
            guard let previous, previous.name == name,
                  previous.data.count + fragment.count <= previous.size else { return nil }
            size = previous.size
            data = previous.data
            data.append(contentsOf: fragment)
        default:
            return nil
        }
        guard Self.signature.starts(with: data.dropFirst(2).prefix(Self.signature.count)) else { return nil }
        if header >> 12 != 1 {
            notifications += 1
            if size >= 30 { largeNotifications += 1 }
        }
        if data.count < size {
            pending[handle] = (size, data, name)
            return nil
        }
        reassembled += 1
        // Firmware assigns the GATT value handle. Bind only after a complete Opus notification.
        let attribute = UInt16(data[5]) | UInt16(data[6]) << 8
        guard attribute != 0, voiceAttribute == nil || voiceAttribute == attribute else { return nil }
        let payloadSize = Int(data[11])
        if payloadSize >= 2 && 12 + payloadSize <= size { candidates += 1 }
        guard payloadSize >= 2, 12 + payloadSize <= size, data[12] == 0xB8 else { return nil }
        if allowedNames != nil { liveHandle = handle; voiceAttribute = attribute }
        return RemoteVoiceFrame(connectionHandle: String(format: "0x%04X", handle),
                                attributeHandle: attribute,
                                sequence: UInt16(data[9]) | UInt16(data[10]) << 8,
                                opusPayload: Data(data[12..<(12 + payloadSize)]))
    }
}
