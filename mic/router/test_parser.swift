import Foundation

private func fail(_ message: String) -> Never {
    fputs("parser test: \(message)\n", stderr)
    exit(1)
}

@main
enum VoiceFrameParserTest {
    static func main() {
        let label = "Jul 23 15:45:23.502  Siri Remote  0x04A2  RECV  "
        let valid = label + "A2 24 0F 00 0B 00 04 00 1B 35 00 CA 5B 34 12 03 B8 AA BB"
        var parser = VoiceFrameParser(remoteProduct: "TESTREMOTE01")
        guard let frame = parser.parse(valid) else { fail("valid frame rejected") }
        guard frame.connectionHandle == "0x04A2" else { fail("dynamic handle not retained") }
        guard frame.sequence == 0x1234 else { fail("sequence decoded as \(frame.sequence)") }
        guard Array(frame.opusPayload) == [0xB8, 0xAA, 0xBB] else { fail("payload mismatch") }

        for (source, replacement) in [
            ("RECV", "SEND"), ("1B 35 00", "1B 00 00"), ("1B 35 00", "1D 35 00"), ("B8 AA BB", "78 AA BB"),
            ("Siri Remote", "Fake: Siri Remote"), ("Siri Remote", "Headphones"), ("Siri Remote", "Fake Siri Remote"),
            ("A2 24", "A1 24"), ("0x04A2", "0xZ4A2"), ("0B 00", "0A 00"),
            ("A2 24 0F", "A2 24 FF"), ("B8 AA BB", "B8 AA")
        ] {
            guard parser.parse(valid.replacingOccurrences(of: source, with: replacement)) == nil
            else { fail("accepted invalid \(replacement)") }
        }
        for handle in ["36 00", "52 00", "09 01"] {
            var variant = VoiceFrameParser(remoteProduct: "TESTREMOTE01")
            let notification = valid.replacingOccurrences(of: "1B 35 00", with: "1B " + handle)
            guard variant.parse(notification)?.opusPayload == frame.opusPayload,
                  variant.parse(valid) == nil else { fail("firmware voice attribute " + handle) }
        }
        let otherHandle = valid.replacingOccurrences(of: "04A2", with: "04A3")
                               .replacingOccurrences(of: "A2 24", with: "A3 24")
        guard parser.parse(otherHandle) == nil else { fail("session changed handles") }
        for device in ["Apple TV Remote", "TESTREMOTE01", "Siri Remote"] {
            var fragments = VoiceFrameParser(remoteProduct: "TESTREMOTE01")
            let prefix = label.replacingOccurrences(of: "Siri Remote", with: device)
            let first = prefix + "A2 24 08 00 0B 00 04 00 1B 35 00 CA"
            let rest = prefix + "A2 14 07 00 5B 34 12 03 B8 AA BB"
            guard fragments.parse(rest) == nil, fragments.parse(first) == nil,
                  fragments.parse(rest)?.opusPayload == frame.opusPayload,
                  fragments.parse(rest) == nil else { fail("fragment reassembly failed") }
        }

        var addressed = VoiceFrameParser(remoteProduct: "TESTREMOTE01",
                                           remoteAddress: VoiceFrameParser.address("02-12-34-56-78-AB"))
        let row = "Jul 23 15:45:23.502\t02:12:34:56:78:ab\tSiri Remote\t0x04A2\tRECV\t"
            + valid.dropFirst(label.count) + "\t"
        guard addressed.parse(row.replacingOccurrences(of: "78:ab", with: "78:00")) == nil,
              addressed.parse(row.replacingOccurrences(of: "78:ab", with: "78:zz")) == nil,
              addressed.parse(row.replacingOccurrences(of: "Siri Remote", with: "")) != nil,
              addressed.parse(row.replacingOccurrences(of: "Siri Remote", with: "02:12:34:56:78:ab")) != nil,
              addressed.matchedRows == 2
        else { fail("paired address must take precedence over name") }

        let binary = PklgVoiceExtractor()
        func record(_ acl: [UInt8]) -> Data {
            Data([0, 0, 0, UInt8(9 + acl.count)] + Array(repeating: 0, count: 8) + [3] + acl)
        }
        let start = record([0xA2, 0x24, 8, 0, 11, 0, 4, 0, 0x1B, 0x35, 0, 0xCA])
        let end = record([0xA2, 0x14, 7, 0, 0x5B, 0x34, 0x12, 3, 0xB8, 0xAA, 0xBB])
        guard binary.ingest(Data([255, 255, 255, 255])).isEmpty,
              binary.ingest(start.prefix(7)).isEmpty,
              binary.ingest(start.dropFirst(7)).isEmpty,
              binary.ingest(end).first?.opusPayload == frame.opusPayload
        else { fail("binary and text reassembly disagree") }
        var unknown = VoiceFrameParser(remoteProduct: "Siri Remote")
        let odd = label + "A2 24 04 00 11 22 33 44"
        guard unknown.parse(odd) == nil, unknown.ignoredRows == 1,
              unknown.lastIgnored.contains("bytes=8") else { fail("unknown payload must be recorded") }
        // Gen-2 value starts with 0x10; Opus length sits immediately before TOC 0xB8.
        var gen2 = VoiceFrameParser(remoteProduct: "Siri Remote")
        let gen2Line = "Jul 23 15:45:23.502  Siri Remote  0x0056  RECV  "
            + "56 20 11 00 0D 00 04 00 1B 23 00 10 20 00 00 07 00 03 B8 AA BB"
        guard let gen2Frame = gen2.parse(gen2Line),
              Array(gen2Frame.opusPayload) == [0xB8, 0xAA, 0xBB],
              gen2Frame.attributeHandle == 0x0023,
              gen2.lastLayout == "gen2"
        else { fail("gen-2 length-prefixed Opus frame rejected") }
        print("parser test: PASS")
    }
}
