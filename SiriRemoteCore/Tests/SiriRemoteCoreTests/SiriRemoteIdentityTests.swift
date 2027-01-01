import XCTest
@testable import SiriRemoteCore

final class SiriRemoteIdentityTests: XCTestCase {
    func testClickpadProductIDsIncludeGen2Gen3AndGen4() {
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(0x0314))
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(788))
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(0x0315))
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(789))
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(0x0316))
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(790))
        XCTAssertFalse(SiriRemoteIdentity.isClickpadProductID(0x0269))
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

    func testGen3AndGen4MatchAndNameFallbackRemains() {
        XCTAssertTrue(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x0315,
                productName: "C08RQGMC2330"
            )
        )
        XCTAssertTrue(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x05AC,
                productID: 0x0316,
                productName: "A3592SERIAL"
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

    func testUnknownProductIDMatchesDistinctiveRemoteUsages() {
        XCTAssertTrue(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x0320,
                productName: "NEWSERIAL01",
                primaryUsagePage: 0x0C,
                primaryUsage: 0x04
            )
        )
        XCTAssertTrue(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x0320,
                productName: "NEWSERIAL01",
                primaryUsagePage: 0xFF00,
                primaryUsage: 0x0B
            )
        )
        XCTAssertFalse(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x0265,
                productName: "Magic Trackpad",
                primaryUsagePage: 0x0D,
                primaryUsage: 0x01
            )
        )
        XCTAssertFalse(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x029C,
                productName: "Magic Keyboard",
                primaryUsagePage: 0x01,
                primaryUsage: 0x06
            )
        )
    }

    func testParsesProfilerAndRegistryProductIDs() {
        XCTAssertEqual(SiriRemoteIdentity.parseProductID("0x0314"), 0x0314)
        XCTAssertEqual(SiriRemoteIdentity.parseProductID("0x314"), 0x0314)
        XCTAssertEqual(SiriRemoteIdentity.parseProductID("788"), 788)
        XCTAssertEqual(SiriRemoteIdentity.parseProductID("0x0315"), 0x0315)
        XCTAssertEqual(SiriRemoteIdentity.parseProductID("0x0316"), 0x0316)
        XCTAssertTrue(SiriRemoteIdentity.isAluminumProductID("0x0314"))
        XCTAssertTrue(SiriRemoteIdentity.isAluminumProductID("0x0315"))
        XCTAssertTrue(SiriRemoteIdentity.isAluminumProductID("0x0316"))
        XCTAssertFalse(SiriRemoteIdentity.isAluminumProductID("0x0266"))
    }

    func testVirtualKarabinerDeviceIsNeverARemote() {
        XCTAssertTrue(
            SiriRemoteIdentity.isVirtualHIDDevice(
                productName: "Karabiner DriverKit VirtualHIDKeyboard 1.8.0",
                manufacturer: "pqrs.org",
                transport: "Virtual"
            )
        )
        XCTAssertFalse(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x0314,
                productName: "Karabiner DriverKit VirtualHIDKeyboard 1.8.0",
                primaryUsagePage: 0xFF00,
                primaryUsage: 0x0B,
                manufacturer: "pqrs.org",
                transport: "Virtual"
            )
        )
        XCTAssertTrue(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x0314,
                productName: "DL2HL1LR17FC",
                transport: "Bluetooth Low Energy"
            )
        )
    }

    func testOnlyPermissionErrorsAbortHIDDetection() {
        XCTAssertTrue(
            SiriRemoteIdentity.hidManagerOpenIsFatal(
                result: SiriRemoteIdentity.ioReturnNotPermitted,
                inputMonitoringGranted: true
            )
        )
        XCTAssertTrue(
            SiriRemoteIdentity.hidManagerOpenIsFatal(result: 0, inputMonitoringGranted: false)
        )
        // 0xE00002C7 kIOReturnUnsupported from an unrelated matched device.
        XCTAssertFalse(
            SiriRemoteIdentity.hidManagerOpenIsFatal(
                result: -536870201,
                inputMonitoringGranted: true
            )
        )
        XCTAssertFalse(
            SiriRemoteIdentity.hidManagerOpenIsFatal(result: 0, inputMonitoringGranted: true)
        )
    }
}
