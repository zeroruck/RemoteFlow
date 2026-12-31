import XCTest
@testable import SiriRemoteCore

final class SiriRemoteIdentityTests: XCTestCase {
    func testAluminumProductIDsIncludeLightningAndUSBC() {
        XCTAssertTrue(SiriRemoteIdentity.isAluminumProductID(0x0314))
        XCTAssertTrue(SiriRemoteIdentity.isAluminumProductID(788))
        XCTAssertTrue(SiriRemoteIdentity.isAluminumProductID(0x0315))
        XCTAssertTrue(SiriRemoteIdentity.isAluminumProductID(789))
        XCTAssertFalse(SiriRemoteIdentity.isAluminumProductID(0x0269))
    }

    func testGen2SerialNameMatchesByProductID() {
        // Gen-2 HID product name is the unit serial, not "Siri Remote".
        XCTAssertTrue(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x0314,
                productName: "DL2HL1LR17FC"
            )
        )
        XCTAssertFalse(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x9999,
                productName: "DL2HL1LR17FC"
            )
        )
    }

    func testGen3StillMatchesAndNameFallbackRemains() {
        XCTAssertTrue(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x0315,
                productName: "C08RQGMC2330"
            )
        )
        XCTAssertTrue(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x0001,
                productName: "Siri Remote"
            )
        )
        XCTAssertFalse(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x1234,
                productID: 0x0314,
                productName: "Siri Remote"
            )
        )
    }

    func testParsesProfilerAndRegistryProductIDs() {
        XCTAssertEqual(SiriRemoteIdentity.parseProductID("0x0314"), 0x0314)
        XCTAssertEqual(SiriRemoteIdentity.parseProductID("0x314"), 0x0314)
        XCTAssertEqual(SiriRemoteIdentity.parseProductID("788"), 788)
        XCTAssertEqual(SiriRemoteIdentity.parseProductID("0x0315"), 0x0315)
        XCTAssertTrue(SiriRemoteIdentity.isAluminumProductID("0x0314"))
        XCTAssertTrue(SiriRemoteIdentity.isAluminumProductID("0x0315"))
        XCTAssertFalse(SiriRemoteIdentity.isAluminumProductID("0x0266"))
    }
}
