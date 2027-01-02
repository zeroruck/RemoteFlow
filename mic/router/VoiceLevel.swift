import Foundation

/// The remote's microphone is far quieter than a desk microphone, so dictation apps can discard it
/// as silence. Follow the recent peak and bring speech to a normal level without amplifying a quiet
/// room without limit. Each hold starts fresh at a level that suits normal speech.
struct VoiceLevel {
    private static let target: Float = 0.35
    private static let maximumGain: Float = 45
    private static let quietest = target / maximumGain
    // About 1.5 s to fall by two thirds at 48 kHz, so gain holds steady between words.
    private static let release = Float(exp(-1.0 / (1.5 * 48000)))
    private var peak: Float = 0.012

    mutating func apply(_ samples: [Int16]) -> [Int16] {
        // Look across the whole packet first so a sudden loud word is not boosted into distortion.
        let loudest = samples.reduce(Float(0)) { max($0, abs(Float($1)) / 32768) }
        peak = max(peak, loudest)
        return samples.map { sample in
            peak = max(peak * Self.release, Self.quietest)
            let value = Float(sample) / 32768 * (Self.target / max(peak, loudest))
            return Int16(max(-32767, min(32767, value * 32767)))
        }
    }
}
