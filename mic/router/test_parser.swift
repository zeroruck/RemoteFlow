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
        // A gen-2 value starts with 0x10. It must stay gen-2 even if a later byte looks like a gen-3 TOC.
        var gen2First = VoiceFrameParser(remoteProduct: "Siri Remote")
        guard gen2First.parse(gen2Line)?.opusPayload.first == 0xB8, gen2First.lastLayout == "gen2"
        else { fail("gen-2 layout lost to the gen-3 detector") }

        var unaddressed = VoiceFrameParser(remoteProduct: "TESTREMOTE01",
                                           remoteAddress: VoiceFrameParser.address("02-12-34-56-78-AB"))
        let bare = row.replacingOccurrences(of: "02:12:34:56:78:ab", with: "")
        func numbered(_ n: String) -> String { bare.replacingOccurrences(of: "34 12 03", with: n + " 12 03") }
        guard unaddressed.parse(numbered("34")) == nil, unaddressed.parse(numbered("35")) == nil,
              unaddressed.parse(numbered("37")) == nil, unaddressed.parse(numbered("38")) == nil,
              unaddressed.parse(numbered("39")) != nil, unaddressed.parse(numbered("3A")) != nil
        else { fail("a row without an address needs three consecutive frames") }
        var foreign = VoiceFrameParser(remoteProduct: "TESTREMOTE01",
                                       remoteAddress: VoiceFrameParser.address("02-12-34-56-78-AB"))
        _ = foreign.parse(row.replacingOccurrences(of: "78:ab", with: "78:00"))
        for n in ["34", "35", "36", "37"] {
            guard foreign.parse(numbered(n)) == nil else { fail("accepted another device's link") }
        }

        let opus = ["B8"] + Array(repeating: "11", count: 29)
        let joined = label + (["A2", "24", "1B", "00", "26", "00", "04", "00", "1B", "35", "00", "CA", "5B",
                               "34", "12", "1E"] + opus).joined(separator: " ")
        var whole = VoiceFrameParser(remoteProduct: "TESTREMOTE01")
        guard whole.parse(joined)?.opusPayload.count == 30 else { fail("joined notification rejected") }

        var gen2Bare = VoiceFrameParser(remoteProduct: "Siri Remote",
                                        remoteAddress: VoiceFrameParser.address("02-12-34-56-78-AB"))
        let gen2Row = "Jul 23 15:45:23.502\t\tSiri Remote\t0x0056\tRECV\t"
            + "56 20 11 00 0D 00 04 00 1B 23 00 10 20 00 00 07 00 03 B8 AA BB\t"
        func gen2Numbered(_ seq: String) -> String {
            gen2Row.replacingOccurrences(of: "10 20 00 00 07", with: "10 20 00 00 " + seq)
        }
        guard gen2Bare.parse(gen2Numbered("01")) == nil, gen2Bare.parse(gen2Numbered("02")) == nil,
              gen2Bare.parse(gen2Numbered("03"))?.opusPayload.first == 0xB8
        else { fail("an unaddressed gen-2 row needs three consecutive frames") }

        func peak(_ input: Double, packets: Int = 150) -> Double {
            var level = VoiceLevel()
            var out: [Int16] = []
            for packet in 0..<packets {
                out = level.apply((0..<960).map {
                    Int16(sin(Double(packet * 960 + $0) * 0.03) * input * 32767)
                })
            }
            return out.map { abs(Double($0)) / 32767 }.max() ?? 0
        }
        // Real quiet speech peaked near 0.0035. Loud speech must stay clean, and silence stay silent.
        guard peak(0.0035) > 0.12, (0.25...0.45).contains(peak(0.02)), (0.25...0.45).contains(peak(0.9)),
              peak(0.0001) < 0.01, peak(0) == 0 else { fail("voice level out of range") }
        var sudden = VoiceLevel()
        _ = sudden.apply([Int16](repeating: 60, count: 960))
        guard sudden.apply([Int16](repeating: 32000, count: 960)).allSatisfy({ abs(Int($0)) < 15000 })
        else { fail("a sudden loud word distorted") }
        print("parser test: PASS")
    }
}
