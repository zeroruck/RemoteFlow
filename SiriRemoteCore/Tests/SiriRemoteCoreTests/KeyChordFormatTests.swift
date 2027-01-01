import XCTest
@testable import SiriRemoteCore

final class KeyChordFormatTests: XCTestCase {
    func testFormatsModifiedKeys() {
        XCTAssertEqual(KeyChordFormat.combo(keyCode: 126, modifiers: [.control]), "ctrl+up")
        XCTAssertEqual(KeyChordFormat.combo(keyCode: 125, modifiers: [.control]), "ctrl+down")
        XCTAssertEqual(KeyChordFormat.combo(keyCode: 123, modifiers: [.control]), "ctrl+left")
        XCTAssertEqual(KeyChordFormat.combo(keyCode: 124, modifiers: [.control]), "ctrl+right")
        XCTAssertEqual(KeyChordFormat.combo(keyCode: 49, modifiers: [.command]), "cmd+space")
        XCTAssertEqual(
            KeyChordFormat.combo(keyCode: 0, modifiers: [.command, .shift]),
            "shift+cmd+a"
        )
        XCTAssertEqual(KeyChordFormat.combo(keyCode: 8, modifiers: []), "c")
    }

    func testFormatsModifierOnlyChords() {
        XCTAssertEqual(KeyChordFormat.modifierChord([.control]), "ctrl")
        XCTAssertEqual(KeyChordFormat.modifierChord([.function]), "fn")
        XCTAssertEqual(KeyChordFormat.modifierChord([.control, .option]), "ctrl+opt")
        XCTAssertEqual(KeyChordFormat.modifierChord([.command, .function]), "cmd+fn")
        XCTAssertNil(KeyChordFormat.modifierChord([]))
    }

    func testUnknownKeyCodeIsRejected() {
        XCTAssertNil(KeyChordFormat.combo(keyCode: 200, modifiers: [.control]))
        XCTAssertNil(KeyChordFormat.combo(keyCode: KeyChordFormat.escapeKeyCode, modifiers: []))
        XCTAssertTrue(KeyChordFormat.modifierKeyCodes.contains(59))
        XCTAssertTrue(KeyChordFormat.modifierKeyCodes.contains(63))
    }
}
