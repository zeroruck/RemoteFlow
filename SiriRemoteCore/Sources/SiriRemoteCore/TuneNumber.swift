import Foundation

/// Parsing and range checks for the tuning fields beside each Settings slider.
///
/// The slider covers the comfortable range. A typed value may sit a little outside that
/// range when it is still inside `typed`. Values already stored in the config are not
/// rewritten just because the Settings pane opened.
public enum TuneNumber {
    /// Format a stored value with at least `decimals` places, and with more when that is
    /// required to show the value exactly. Trailing zeros past `decimals` are kept only
    /// when they are significant for the shorter form.
    public static func format(_ value: Double, decimals: Int) -> String {
        let places = max(decimals, 0)
        var text = String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), value)
        if let parsed = Double(text), parsed != value {
            for extra in (places + 1)...8 {
                text = String(format: "%.\(extra)f", locale: Locale(identifier: "en_US_POSIX"), value)
                if let wider = Double(text), wider == value { break }
            }
        }
        return text
    }

    /// Accept `0.15`, `0,15`, and surrounding whitespace. Reject empty or non-numeric text.
    public static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite else { return nil }
        return value
    }

    /// Keep a typed value inside the safe typed range. A value already inside that range,
    /// including one outside the slider, is returned unchanged.
    public static func accept(_ value: Double, typed: ClosedRange<Double>) -> Double? {
        guard value.isFinite else { return nil }
        return min(typed.upperBound, max(typed.lowerBound, value))
    }

    /// Nearest slider step, used only to recognize a slider echo. Typed commits are not snapped.
    public static func snapped(_ value: Double, step: Double, range: ClosedRange<Double>) -> Double {
        guard step > 0 else { return min(range.upperBound, max(range.lowerBound, value)) }
        let steps = ((value - range.lowerBound) / step).rounded()
        let snapped = range.lowerBound + steps * step
        return min(range.upperBound, max(range.lowerBound, snapped))
    }
}
