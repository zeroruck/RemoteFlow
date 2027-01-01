import XCTest
@testable import SiriRemoteCore

final class TuneNumberTests: XCTestCase {
    func testParseAcceptsDotCommaAndWhitespace() {
        XCTAssertEqual(TuneNumber.parse("0.15"), 0.15)
        XCTAssertEqual(TuneNumber.parse(" 0,15 "), 0.15)
        XCTAssertEqual(TuneNumber.parse("1.250"), 1.25)
        XCTAssertNil(TuneNumber.parse(""))
        XCTAssertNil(TuneNumber.parse("fast"))
        XCTAssertNil(TuneNumber.parse("nan"))
    }

    func testTypedValueMaySitJustOutsideTheSlider() {
        let slider = 0.1...1.2
        let typed = 0.05...3.0
        XCTAssertEqual(TuneNumber.accept(0.15, typed: typed), 0.15)
        XCTAssertEqual(TuneNumber.accept(0.08, typed: typed), 0.08)
        XCTAssertFalse(slider.contains(0.08))
        XCTAssertEqual(TuneNumber.accept(0.01, typed: typed), 0.05)
        XCTAssertEqual(TuneNumber.accept(4.0, typed: typed), 3.0)
    }

    func testFormatKeepsSmallValuesAndDoesNotRewriteFifteenHundredths() {
        XCTAssertEqual(TuneNumber.format(0.15, decimals: 3), "0.150")
        XCTAssertEqual(TuneNumber.parse(TuneNumber.format(0.15, decimals: 3)), 0.15)
        XCTAssertEqual(TuneNumber.parse(TuneNumber.format(0.006, decimals: 3)), 0.006)
        XCTAssertEqual(TuneNumber.parse(TuneNumber.format(0.1234, decimals: 3)), 0.1234)
    }

    func testSnapIsOnlyForRecognizingSliderSteps() {
        XCTAssertEqual(TuneNumber.snapped(0.12, step: 0.05, range: 0.1...1.2), 0.10, accuracy: 1e-12)
        XCTAssertEqual(TuneNumber.snapped(0.15, step: 0.05, range: 0.1...1.2), 0.15, accuracy: 1e-12)
    }
}
