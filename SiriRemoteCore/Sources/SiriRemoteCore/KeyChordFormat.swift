import Foundation

/// Turns a recorded key event into the combo string `KeyMap` already parses.
/// Kept free of AppKit so the mapping editor and the unit tests share one formatter.
public enum KeyChordFormat {
    public struct Modifiers: OptionSet, Equatable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
        public static let function = Modifiers(rawValue: 1 << 4)
    }

    /// Virtual key codes for the modifier keys themselves. A flags-changed event for one of
    /// these is a modifier press or release, not a main key.
    public static let modifierKeyCodes: Set<UInt16> = [
        54, 55, // command
        56, 60, // shift
        58, 61, // option
        59, 62, // control
        63,     // fn
    ]

    public static let escapeKeyCode: UInt16 = 53

    /// `ctrl+up`, `cmd+space`, or a bare key such as `a`. Nil when the key code is unknown.
    public static func combo(keyCode: UInt16, modifiers: Modifiers) -> String? {
        guard let key = names[keyCode] else { return nil }
        var tokens = modifierTokens(modifiers)
        tokens.append(key)
        return tokens.joined(separator: "+")
    }

    /// Modifier-only chord, finished when the modifiers are released. Nil when nothing is held.
    public static func modifierChord(_ modifiers: Modifiers) -> String? {
        let tokens = modifierTokens(modifiers)
        return tokens.isEmpty ? nil : tokens.joined(separator: "+")
    }

    public static func modifierTokens(_ modifiers: Modifiers) -> [String] {
        var tokens: [String] = []
        if modifiers.contains(.control) { tokens.append("ctrl") }
        if modifiers.contains(.option) { tokens.append("opt") }
        if modifiers.contains(.shift) { tokens.append("shift") }
        if modifiers.contains(.command) { tokens.append("cmd") }
        if modifiers.contains(.function) { tokens.append("fn") }
        return tokens
    }

    /// Same physical key codes as the app's key map, independent of input language.
    public static let names: [UInt16: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x",
        8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r",
        16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 37: "l",
        38: "j", 39: "'", 40: "k", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "n", 46: "m", 47: ".", 50: "`",
        36: "return", 48: "tab", 49: "space", 51: "delete",
        115: "home", 119: "end", 116: "pageup", 121: "pagedown",
        123: "left", 124: "right", 125: "down", 126: "up",
    ]
}
