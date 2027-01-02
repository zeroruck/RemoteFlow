//
//  SiriRemoteMicRouter.swift
//
//  Reads PacketLogger nhdr text, extracts the Siri Remote's GATT voice notifications,
//  decodes Opus, and feeds 48 kHz mono Float32 audio to the HAL plug-in's shared ring.
//
import Darwin
import Foundation
import IOKit

private struct RouterOptions {
    var inputPath: String?
    var pklgPath: String?
    var exitOnEOF = false
    var wavPath: String?
    var writeRing = true
    var replayRealtime = false
    var expectedFrames: Int?
    var quiet = false
    var liveRemote = false
    var monitor = false
    var monitorBufferMs = 100

    static func parse(_ arguments: [String]) throws -> RouterOptions {
        var options = RouterOptions()
        var index = 0
        while index < arguments.count {
            switch arguments[index] {
            case "--input":
                index += 1
                guard index < arguments.count else { throw RouterError.usage("--input needs a path") }
                options.inputPath = arguments[index]
            case "--pklg":
                index += 1
                guard index < arguments.count else { throw RouterError.usage("--pklg needs a path") }
                options.pklgPath = arguments[index]
            case "--exit-on-eof":
                options.exitOnEOF = true
            case "--wav":
                index += 1
                guard index < arguments.count else { throw RouterError.usage("--wav needs a path") }
                options.wavPath = arguments[index]
            case "--no-ring":
                options.writeRing = false
            case "--monitor":
                options.monitor = true
            case "--monitor-buffer-ms":
                index += 1
                guard index < arguments.count, let ms = Int(arguments[index]), ms >= 20, ms <= 1000 else {
                    throw RouterError.usage("--monitor-buffer-ms needs an integer 20…1000")
                }
                options.monitorBufferMs = ms
            case "--replay-realtime":
                options.replayRealtime = true
            case "--expect-frames":
                index += 1
                guard index < arguments.count, let count = Int(arguments[index]), count >= 0 else {
                    throw RouterError.usage("--expect-frames needs a non-negative integer")
                }
                options.expectedFrames = count
            case "--live-remote":
                options.liveRemote = true
                options.quiet = true
                if options.wavPath == nil { options.wavPath = "/tmp/srm-last.wav" }
            case "--quiet":
                options.quiet = true
            case "-h", "--help":
                throw RouterError.help
            default:
                throw RouterError.usage("unknown argument: \(arguments[index])")
            }
            index += 1
        }
        if options.inputPath != nil && options.pklgPath != nil {
            throw RouterError.usage("--input and --pklg are mutually exclusive")
        }
        if options.liveRemote {
            var index = 0
            while index < arguments.count {
                let argument = arguments[index]
                if argument == "--wav" {
                    index += 2
                    continue
                }
                if argument != "--live-remote" && argument != "--quiet" {
                    throw RouterError.usage("--live-remote accepts stdin, --quiet, and --wav")
                }
                index += 1
            }
        }
        return options
    }
}

private enum RouterError: Error, CustomStringConvertible {
    case help
    case usage(String)
    case runtime(String)

    var description: String {
        switch self {
        case .help: return ""
        case .usage(let message), .runtime(let message): return message
        }
    }
}

private enum MicLog {
    static let directory = "/Library/Logs/SiriRemoteMic"
    static let path = directory + "/router.log"

    static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        fputs("srm_router: \(message)\n", stderr)
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o755])
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o644])
        }
        guard let handle = FileHandle(forWritingAtPath: path) else { return }
        defer { try? handle.close() }
        handle.seekToEndOfFile()
        if let data = line.data(using: .utf8) { handle.write(data) }
        chmod(path, 0o644)
    }
}

private func connectedRemoteParser() throws -> VoiceFrameParser {
    #if SRM_OFFLINE_TEST
    return VoiceFrameParser(remoteProduct: "TESTREMOTE01", remoteAddress: 0x0212345678AB)
    #else
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator) == KERN_SUCCESS
    else { throw RouterError.runtime("cannot enumerate connected HID devices") }
    defer { IOObjectRelease(iterator) }

    var grouped: [UInt64: (name: String, productID: Int?, interfaces: [SiriRemoteIdentity.HIDInterfaceDescriptor])] = [:]
    while case let service = IOIteratorNext(iterator), service != 0 {
        defer { IOObjectRelease(service) }
        func property(_ key: String) -> AnyObject? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        func intProperty(_ key: String) -> Int? {
            if let value = property(key) as? Int { return value }
            return (property(key) as? NSNumber)?.intValue
        }
        guard let vendor = intProperty("VendorID"),
              let product = property("Product") as? String, !product.isEmpty,
              let raw = property("DeviceAddress") as? String,
              let address = VoiceFrameParser.address(raw) else { continue }
        let minor = (property("MinorType") as? String) ?? (property("Minor Type") as? String)
        let descriptor = SiriRemoteIdentity.HIDInterfaceDescriptor(
            vendorID: vendor,
            productID: intProperty("ProductID"),
            productName: product,
            manufacturer: property("Manufacturer") as? String,
            transport: property("Transport") as? String,
            minorType: minor,
            usagePage: intProperty("PrimaryUsagePage"),
            usage: intProperty("PrimaryUsage")
        )
        var entry = grouped[address] ?? (product, intProperty("ProductID"), [])
        entry.interfaces.append(descriptor)
        grouped[address] = entry
    }
    var remotes: [UInt64: (name: String, productID: Int?)] = [:]
    for (address, entry) in grouped {
        let accepted = SiriRemoteIdentity.isSiriRemoteProduct(entry.interfaces)
        let product = entry.productID.map { String(format: "0x%04X", $0) } ?? "unknown"
        MicLog.write("remote candidate product=\(product) name=\(entry.name) interfaces=\(entry.interfaces.count) accepted=\(accepted)")
        if accepted { remotes[address] = (entry.name, entry.productID) }
    }
    guard remotes.count == 1, let (address, remote) = remotes.first else {
        MicLog.write("refusing to start: expected exactly one Siri Remote, found \(remotes.count)")
        throw RouterError.runtime("connect exactly one Siri Remote (2nd-, 3rd-, or 4th-generation)")
    }
    let product = remote.productID.map { String(format: "0x%04X (%d)", $0, $0) } ?? "unknown"
    MicLog.write("selected remote product=\(product) name=\(remote.name)")
    return VoiceFrameParser(remoteProduct: remote.name, remoteAddress: address)
    #endif
}

private struct RouterStats {
    var inputLines = 0
    var voiceFrames = 0
    var decodedFrames = 0
    var decodeErrors = 0
    var duplicateFrames = 0
    var concealedFrames = 0
    var discontinuities = 0
    var decodedSamples = 0
    var sumSquares = 0.0
    var peak: Int16 = 0
}

private final class LiveMetrics {
    private var token: Int32 = -1
    private var formatToken: Int32 = -1
    private var lastUpdate: UInt64 = 0
    private var previous: UInt64 = 0

    init() {
        var name = "io.github.josssphzhou.RemoteFlow.Mic.metrics"
        #if SRM_OFFLINE_TEST
        name += ".test" + (ProcessInfo.processInfo.environment["SRM_IPC_SUFFIX"] ?? "")
        #endif
        if notify_register_check(name + ".format", &formatToken) == NOTIFY_STATUS_OK {
            notify_set_state(formatToken, 0)
        }
        if notify_register_check(name, &token) == NOTIFY_STATUS_OK {
            notify_set_state(token, 0)
        }
    }

    deinit {
        if token >= 0 { notify_cancel(token) }
        if formatToken >= 0 { notify_cancel(formatToken) }
    }

    func update(_ stats: RouterStats, parser: VoiceFrameParser, final: Bool = false) {
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC)
        guard token >= 0, final || now - lastUpdate >= 250_000_000 else { return }
        lastUpdate = now
        func field(_ value: Int) -> UInt64 { UInt64(UInt16(clamping: value)) }
        let packed = (field(stats.inputLines) << 48) | (field(parser.matchedRows) << 32)
                   | (field(stats.voiceFrames) << 16) | field(stats.decodedFrames)
        if packed != previous {
            if formatToken >= 0 {
                let counts = field(parser.notifications) << 48 | field(parser.largeNotifications) << 32
                           | field(parser.reassembled) << 16 | field(parser.candidates)
                notify_set_state(formatToken, counts)
            }
            notify_set_state(token, packed)
            previous = packed
        }
    }
}

private final class Router {
    private let metrics: LiveMetrics?
    private let options: RouterOptions
    private let decoder: OpusVoiceDecoder
    private let monitor: MonitorPlayer?
    private var parser: VoiceFrameParser
    private var level = VoiceLevel()
    private var previousSequence: UInt16?
    private var prebufferedSamples = 0
    private var producerPublished = false
    private var wavSamples: [Int16] = []
    private(set) var stats = RouterStats()

    // Three 20 ms packets absorb normal BLE scheduling jitter before CoreAudio begins pulling.
    private let prebufferTarget = 3 * 960

    init(options: RouterOptions) throws {
        self.options = options
        self.metrics = options.liveRemote ? LiveMetrics() : nil
        if options.liveRemote { MicLog.write("router starting live remote capture") }
        self.parser = options.liveRemote ? try connectedRemoteParser() : VoiceFrameParser()
        guard let decoder = OpusVoiceDecoder(sampleRate: 48000) else {
            throw RouterError.runtime("could not create the 48 kHz mono Opus decoder")
        }
        self.decoder = decoder

        if options.monitor {
            // Jitter budget from the CLI (default 100 ms). Re-prime after an underrun costs only
            // one 20 ms frame so a transient dip is a blip, not a full re-prime of silence.
            let primeFrames = UInt32(options.monitorBufferMs * 48)
            guard let player = MonitorPlayer(primeFrames: primeFrames,
                                             reprimeFrames: 960,
                                             maxLatencyFrames: 48000) else {
                throw RouterError.runtime("could not create the monitor audio player")
            }
            try player.start()
            self.monitor = player
        } else {
            self.monitor = nil
        }

        if options.writeRing {
            guard srm_ring_writer_open() == 0 else {
                throw RouterError.runtime(String(cString: srm_ring_writer_last_error()))
            }
            if !options.liveRemote { srm_ring_writer_install_signal_cleanup() }
        }
    }

    deinit {
        if options.writeRing { srm_ring_writer_close() }
    }

    func runText(fd: Int32) throws {
        let capacity = 32 * 1024
        var block = [UInt8](repeating: 0, count: capacity)
        var line = [UInt8]()
        var oversized = false
        var source = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        defer { metrics?.update(stats, parser: parser, final: true) }
        while gInterrupted == 0 {
            if let metrics {
                metrics.update(stats, parser: parser)
                let ready = poll(&source, 1, 250)
                if ready == 0 || (ready < 0 && errno == EINTR) { continue }
                guard ready > 0 else { throw RouterError.runtime("cannot poll PacketLogger stream") }
            }
            let count = block.withUnsafeMutableBytes { read(fd, $0.baseAddress, capacity) }
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                throw RouterError.runtime("cannot read PacketLogger stream")
            }
            for byte in block.prefix(count) {
                if byte == 10 {
                    if !oversized { try consume(String(decoding: line, as: UTF8.self)) }
                    else { stats.inputLines += 1 }
                    line.removeAll(keepingCapacity: true)
                    oversized = false
                } else if line.count < 2048 {
                    line.append(byte)
                } else {
                    oversized = true
                }
            }
        }
        if gInterrupted == 0 && !oversized && !line.isEmpty { try consume(String(decoding: line, as: UTF8.self)) }
    }

    func consume(_ line: String) throws {
        stats.inputLines += 1
        let ignoredBefore = parser.ignoredRows
        let fragmentsBefore = parser.fragmentRows
        guard let frame = parser.parse(line) else {
            if parser.fragmentRows != fragmentsBefore && parser.fragmentRows <= 4 {
                MicLog.write("voice fragment \(parser.fragmentRows): \(parser.lastFragment)")
            }
            if parser.ignoredRows != ignoredBefore && (parser.ignoredRows <= 8 || parser.ignoredRows % 50 == 0) {
                MicLog.write("ignored voice-like row \(parser.ignoredRows): \(parser.lastIgnored)")
            }
            return
        }
        try consume(frame)
    }

    func consume(_ frame: RemoteVoiceFrame) throws {
        stats.voiceFrames += 1

        if let previous = previousSequence {
            let distance = Int(frame.sequence &- previous)
            if distance == 0 {
                stats.duplicateFrames += 1
                return
            }
            if distance > 1 && distance <= 10 {
                for _ in 1..<distance {
                    let concealed = decoder.conceal()
                    guard !concealed.isEmpty else { break }
                    try publish(concealed, applyGain: true)
                    stats.concealedFrames += 1
                }
            } else if distance > 10 {
                // A new Siri hold normally restarts the sequence at zero. Do not synthesize a
                // huge gap; the next real packet establishes the new stream.
                stats.discontinuities += 1
                level = VoiceLevel()
            }
        }
        previousSequence = frame.sequence

        guard let samples = decoder.decode(frame.opusPayload) else {
            stats.decodeErrors += 1
            MicLog.write("decode failed handle=\(frame.connectionHandle) attr=0x\(String(frame.attributeHandle, radix: 16)) layout=\(parser.lastLayout) bytes=\(frame.opusPayload.count)")
            return
        }
        let heard = try publish(samples, applyGain: true)
        stats.decodedFrames += 1
        noteSignal(samples, heard: heard, frame: frame)
        if stats.decodedFrames <= 4 {
            let prefix = frame.opusPayload.prefix(16).map { String(format: "%02X", $0) }.joined(separator: " ")
            MicLog.write("decoded frame \(stats.decodedFrames) handle=\(frame.connectionHandle) attr=0x\(String(frame.attributeHandle, radix: 16)) layout=\(parser.lastLayout) seq=\(frame.sequence) payload=\(prefix)")
        }
        logSignalIfDue()

        if options.replayRealtime {
            let duration = Double(samples.count) / 48000.0
            usleep(useconds_t(duration * 1_000_000.0))
        }
    }

    private var signalStarted = clock_gettime_nsec_np(CLOCK_MONOTONIC)
    private var signalFrames = 0
    private var signalSquares = 0.0
    private var signalSamples = 0
    private var signalPeak: Int16 = 0
    private var signalHeardSquares = 0.0
    private var signalHeardPeak: Int16 = 0
    private var signalHandles: [String: Int] = [:]

    private func noteSignal(_ samples: [Int16], heard: [Int16], frame: RemoteVoiceFrame) {
        signalFrames += 1
        signalHandles[frame.connectionHandle, default: 0] += 1
        for sample in samples {
            let magnitude = sample == Int16.min ? Int16.max : abs(sample)
            if magnitude > signalPeak { signalPeak = magnitude }
            signalSquares += Double(sample) * Double(sample)
            signalSamples += 1
        }
        for sample in heard {
            let magnitude = sample == Int16.min ? Int16.max : abs(sample)
            if magnitude > signalHeardPeak { signalHeardPeak = magnitude }
            signalHeardSquares += Double(sample) * Double(sample)
        }
    }

    func logSignalIfDue(force: Bool = false) {
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC)
        guard force || now - signalStarted >= 1_000_000_000 else { return }
        let rms = signalSamples == 0 ? 0 : sqrt(signalSquares / Double(signalSamples))
        func dbfs(_ value: Double) -> String {
            guard value > 0 else { return "-inf" }
            return String(format: "%.1f", 20 * log10(value / 32768.0))
        }
        let handles = signalHandles.keys.sorted().map { "\($0):\(signalHandles[$0] ?? 0)" }.joined(separator: ",")
        let heardRMS = signalSamples == 0 ? 0 : sqrt(signalHeardSquares / Double(signalSamples))
        MicLog.write("signal fps=\(signalFrames) rms_dbfs=\(dbfs(rms)) peak_dbfs=\(dbfs(Double(signalPeak))) post_gain_rms_dbfs=\(dbfs(heardRMS)) post_gain_peak_dbfs=\(dbfs(Double(signalHeardPeak))) ring_write=\(options.writeRing ? srm_ring_writer_write_index() : 0) layout=\(parser.lastLayout) handles=\(handles)")
        flushLiveWav()
        signalStarted = now
        signalFrames = 0
        signalSquares = 0
        signalSamples = 0
        signalPeak = 0
        signalHeardSquares = 0
        signalHeardPeak = 0
        signalHandles = [:]
    }

    @discardableResult
    private func publish(_ decoded: [Int16], applyGain: Bool = false) throws -> [Int16] {
        // Live capture is what Dictation hears. Replay and fixtures stay at the decoded level.
        let samples = applyGain && options.liveRemote ? level.apply(decoded) : decoded
        monitor?.enqueue(samples)
        stats.decodedSamples += samples.count
        for sample in samples {
            let magnitude = sample == Int16.min ? Int16.max : abs(sample)
            if magnitude > stats.peak { stats.peak = magnitude }
            stats.sumSquares += Double(sample) * Double(sample)
        }
        if options.wavPath != nil {
            wavSamples.append(contentsOf: samples)
            if wavSamples.count > 60 * 48000 {
                wavSamples.removeFirst(wavSamples.count - 60 * 48000)
            }
        }

        if options.writeRing {
            let result = samples.withUnsafeBufferPointer {
                srm_ring_writer_write_int16($0.baseAddress, $0.count)
            }
            guard result == 0 else {
                throw RouterError.runtime(String(cString: srm_ring_writer_last_error()))
            }
            prebufferedSamples += samples.count
            if !producerPublished && prebufferedSamples >= prebufferTarget {
                srm_ring_writer_set_active(1)
                producerPublished = true
            }
        }
        return samples
    }

    /// Legacy binary replay starts at a record boundary and follows the file unless --exit-on-eof is set.
    func runPklg(path: String) throws {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else {
            throw RouterError.runtime("could not open \(path): \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }

        let extractor = PklgVoiceExtractor()
        let bufferSize = 65536
        var buffer = [UInt8](repeating: 0, count: bufferSize)

        while true {
            let n = buffer.withUnsafeMutableBytes { raw in
                read(fd, raw.baseAddress, bufferSize)
            }
            if n > 0 {
                let data = Data(bytes: buffer, count: n)
                for frame in extractor.ingest(data) {
                    try consume(frame)
                }
            } else if n == 0 {
                if options.exitOnEOF { break }
                if gInterrupted != 0 { break }
                usleep(4000)                 // 4 ms: tail -f poll for the next flush
            } else {
                if errno == EINTR { continue }
                throw RouterError.runtime("read(\(path)): \(String(cString: strerror(errno)))")
            }
        }
    }

    var monitorUnderruns: UInt64 { monitor?.underruns ?? 0 }
    var monitorSilenceFrames: UInt64 { monitor?.silenceFrames ?? 0 }

    func finish() throws {
        monitor?.stop()
        if options.writeRing {
            srm_ring_writer_set_active(0)
        }
        flushLiveWav()
    }

    private func flushLiveWav() {
        guard let wavPath = options.wavPath, !wavSamples.isEmpty else { return }
        let data = WavWriter.data(wavSamples, sampleRate: 48000)
        do {
            try data.write(to: URL(fileURLWithPath: wavPath), options: .atomic)
            chmod(wavPath, 0o644)
        } catch {
            MicLog.write("wav dump failed: \(error)")
        }
    }
}

private func printUsage() {
    print("""
    Usage:
      srm_router --live-remote [--quiet]
      srm_router [--input TRACE.txt | --pklg FILE.pklg] [--monitor] [--monitor-buffer-ms N]
                 [--wav OUTPUT.wav] [--no-ring] [--exit-on-eof]
                 [--replay-realtime] [--expect-frames N] [--quiet]

    Sources (pick one; default is stdin):
      --live-remote      Read the connected Siri Remote's voice from stdin, with no recording.
      --pklg FILE.pklg   Replay a binary trace and reassemble its ACL fragments.
      --input TRACE.txt  Decode a saved `-f nhdr` text trace (offline).
      (stdin)            Read `packetlogger convert -s -f anhdtr` or nhdr from a pipe.

      --exit-on-eof      With --pklg, stop at end-of-file instead of tailing (offline replay).
      --monitor          Play decoded audio live to the default output (the ear monitor).
      --monitor-buffer-ms N  Jitter-buffer prime target, 20…1000 (default 100).
    """)
}

// The live router publishes its final counters and clears the ring outside the signal handler.
private var gInterrupted: sig_atomic_t = 0

@main
enum SiriRemoteMicRouterMain {
    static func main() {
        do {
            let options = try RouterOptions.parse(Array(CommandLine.arguments.dropFirst()))
            let router = try Router(options: options)

            if !options.writeRing || options.liveRemote {
                signal(SIGINT) { gInterrupted = $0 }
                siginterrupt(SIGINT, 1)
                signal(SIGTERM) { gInterrupted = $0 }
                siginterrupt(SIGTERM, 1)
            }

            if let path = options.pklgPath {
                try router.runPklg(path: path)
            } else if let path = options.inputPath {
                let input = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
                defer { try? input.close() }
                try router.runText(fd: input.fileDescriptor)
            } else {
                try router.runText(fd: STDIN_FILENO)
            }

            try router.finish()
            if options.liveRemote && gInterrupted != 0 { exit(128 + gInterrupted) }
            let stats = router.stats
            router.logSignalIfDue(force: true)
            MicLog.write("finished lines=\(stats.inputLines) voice=\(stats.voiceFrames) decoded=\(stats.decodedFrames) bad=\(stats.decodeErrors)")
            let rms = stats.decodedSamples == 0
                ? 0.0
                : (stats.sumSquares / Double(stats.decodedSamples)).squareRoot()
            if !options.quiet {
                print("srm_router: lines=\(stats.inputLines) voice=\(stats.voiceFrames) "
                    + "decoded=\(stats.decodedFrames) bad=\(stats.decodeErrors) "
                    + "duplicates=\(stats.duplicateFrames) plc=\(stats.concealedFrames) "
                    + "discontinuities=\(stats.discontinuities)")
                print(String(format: "srm_router: samples=%d rms=%.1f peak=%d ring_write=%llu",
                             stats.decodedSamples, rms, Int(stats.peak),
                             srm_ring_writer_write_index()))
                if options.monitor {
                    print("srm_router: monitor underruns=\(router.monitorUnderruns) "
                        + "silence_frames=\(router.monitorSilenceFrames)")
                }
            }
            if let expected = options.expectedFrames, stats.voiceFrames != expected {
                throw RouterError.runtime("expected \(expected) voice frames, got \(stats.voiceFrames)")
            }
            if stats.decodeErrors != 0 {
                throw RouterError.runtime("\(stats.decodeErrors) Opus frame(s) failed to decode")
            }
        } catch RouterError.help {
            printUsage()
        } catch {
            MicLog.write("refused: \(error)")
            fputs("srm_router: \(error)\n", stderr)
            printUsage()
            exit(2)
        }
    }
}
