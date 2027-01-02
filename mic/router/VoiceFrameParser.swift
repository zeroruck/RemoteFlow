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
    // Newer macOS can omit the address. Without one, require three consecutive voice frames on
    // one link before trusting it. The caller allows only a single connected remote.
    private var unaddressed = false
    private var probation: (handle: Int, attribute: UInt16, sequence: UInt16, count: Int)?
    private var foreignLinks = Set<Substring>()
    private(set) var matchedRows = 0
    private(set) var ignoredRows = 0
    private(set) var lastIgnored = ""
    private(set) var fragmentRows = 0
    private(set) var lastFragment = ""
    private(set) var lastLayout = ""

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
                    let address = Self.address(columns[1])
                    unaddressed = columns[1].allSatisfy(\.isWhitespace) || address == 0
                    if unaddressed {
                        guard !foreignLinks.contains(columns[3]) else { return nil }
                    } else {
                        guard let remoteAddress, address == remoteAddress else {
                            foreignLinks.insert(columns[3])
                            return nil
                        }
                        matchedRows += 1
                    }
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
        let prefix = payload.prefix(16).joined(separator: " ")
        // A first ACL fragment returns nil until its continuation arrives. That is
        // reassembly, not a dropped voice packet.
        if payload.count >= 4, let flag = UInt8(payload.dropFirst().prefix(1).joined(), radix: 16),
           flag >> 4 == 2, pending.values.contains(where: { _ in true }) {
            fragmentRows += 1
            lastFragment = "handle=\(handle) bytes=\(payload.count) prefix=\(prefix)"
            return
        }
        ignoredRows += 1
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
        // PacketLogger can join a whole notification but keep the first fragment's length.
        let joined = header >> 12 != 1 && bytes[2] == 27 && bytes[3] == 0 && bytes.count > 31
            && bytes.count == 8 + Int(bytes[4]) + (Int(bytes[5]) << 8)
        guard joined || bytes.count == 4 + Int(bytes[2]) + (Int(bytes[3]) << 8) else { return nil }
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
        // A 2nd-generation value starts with report byte 0x10. Check that before the
        // 3rd-generation layout, whose length byte can otherwise accept the same packet.
        let gen2Value = data.count > 7 && data[7] == 0x10
        if gen2Value, let frame = gen2Frame(data, size: size, handle: handle, attribute: attribute) {
            guard acceptLiveFrame(handle: handle, attribute: attribute, sequence: frame.sequence) else { return nil }
            lastLayout = "gen2"
            return frame
        }
        if let frame = gen3Frame(data, size: size, handle: handle, attribute: attribute) {
            guard acceptLiveFrame(handle: handle, attribute: attribute, sequence: frame.sequence) else { return nil }
            lastLayout = "gen3"
            return frame
        }
        if !gen2Value, let frame = gen2Frame(data, size: size, handle: handle, attribute: attribute) {
            guard acceptLiveFrame(handle: handle, attribute: attribute, sequence: frame.sequence) else { return nil }
            lastLayout = "gen2"
            return frame
        }
        return nil
    }

    /// Bind the live handle only after a real voice frame. An unaddressed row must repeat first.
    private mutating func acceptLiveFrame(handle: Int, attribute: UInt16, sequence: UInt16) -> Bool {
        if allowedNames != nil && unaddressed && liveHandle == nil {
            var count = 1
            if let last = probation, last.handle == handle, last.attribute == attribute,
               sequence == last.sequence &+ 1 { count += last.count }
            probation = (handle, attribute, sequence, count)
            guard count >= 3 else { return false }
        }
        if allowedNames != nil { liveHandle = handle; voiceAttribute = attribute }
        return true
    }

    /// Gen-3 ATT value: marker, sequence, Opus length, then TOC 0xB8.
    private mutating func gen3Frame(_ data: [UInt8], size: Int, handle: Int, attribute: UInt16) -> RemoteVoiceFrame? {
        guard data.count > 12 else { return nil }
        let payloadSize = Int(data[11])
        if payloadSize >= 2 && 12 + payloadSize <= size { candidates += 1 }
        guard payloadSize >= 2, 12 + payloadSize <= size, data[12] == 0xB8 else { return nil }
        return RemoteVoiceFrame(connectionHandle: String(format: "0x%04X", handle),
                                attributeHandle: attribute,
                                sequence: UInt16(data[9]) | UInt16(data[10]) << 8,
                                opusPayload: Data(data[12..<(12 + payloadSize)]))
    }

    /// Gen-2 ATT value starts with 0x10. The byte before TOC 0xB8 is the Opus length.
    /// Jack-R1 and open-appleremote both decode that length-prefixed packet.
    private func gen2Frame(_ data: [UInt8], size: Int, handle: Int, attribute: UInt16) -> RemoteVoiceFrame? {
        guard data.count > 14, data[7] == 0x10 else { return nil }
        let value = Array(data[7..<min(data.count, size)])
        guard let toc = value.firstIndex(of: 0xB8), toc >= 1, toc <= 12 else { return nil }
        let payloadSize = Int(value[toc - 1])
        guard payloadSize >= 2, toc + payloadSize <= value.count else { return nil }
        let sequence = value.count > 4 ? UInt16(value[4]) : 0
        return RemoteVoiceFrame(connectionHandle: String(format: "0x%04X", handle),
                                attributeHandle: attribute,
                                sequence: sequence,
                                opusPayload: Data(value[toc..<(toc + payloadSize)]))
    }
}
