import XCTest
@testable import SiriRemoteCore

final class SiriRemoteIdentityTests: XCTestCase {
    private func iface(
        vendor: Int = 0x004C,
        product: Int,
        name: String,
        transport: String,
        page: Int,
        usage: Int,
        minorType: String? = nil
    ) -> SiriRemoteIdentity.HIDInterfaceDescriptor {
        .init(
            vendorID: vendor,
            productID: product,
            productName: name,
            transport: transport,
            minorType: minorType,
            usagePage: page,
            usage: usage
        )
    }

    func testClickpadProductIDsIncludeGen2Gen3AndGen4() {
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(0x0314))
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(788))
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(0x0315))
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(789))
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(0x0316))
        XCTAssertTrue(SiriRemoteIdentity.isClickpadProductID(790))
        XCTAssertFalse(SiriRemoteIdentity.isClickpadProductID(0x0269))
    }

    func testGen2RemoteInterfacesAreAccepted() {
        let interfaces = [
            iface(product: 0x0314, name: "DL2HL1LR17FC", transport: "Bluetooth Low Energy", page: 0x0C, usage: 0x01),
            iface(product: 0x0314, name: "DL2HL1LR17FC", transport: "Bluetooth Low Energy", page: 0x0C, usage: 0x04),
            iface(product: 0x0314, name: "DL2HL1LR17FC", transport: "Bluetooth Low Energy", page: 0x0C, usage: 0x109),
            iface(product: 0x0314, name: "DL2HL1LR17FC", transport: "Bluetooth Low Energy", page: 0x0D, usage: 0x01),
            iface(product: 0x0314, name: "DL2HL1LR17FC", transport: "Bluetooth Low Energy", page: 0xFF00, usage: 0x0B),
        ]
        XCTAssertTrue(SiriRemoteIdentity.isSiriRemoteProduct(interfaces))
        let classicTransport = interfaces.map {
            SiriRemoteIdentity.HIDInterfaceDescriptor(
                vendorID: $0.vendorID,
                productID: $0.productID,
                productName: $0.productName,
                transport: "Bluetooth",
                usagePage: $0.usagePage,
                usage: $0.usage
            )
        }
        XCTAssertTrue(SiriRemoteIdentity.isSiriRemoteProduct(classicTransport),
                      "known gen-2 product ID must still be selected for the microphone")
        XCTAssertTrue(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x0314,
                productName: "DL2HL1LR17FC",
                transport: "Bluetooth Low Energy"
            )
        )
    }

    func testMagicKeyboardAndTrackpadAreRejected() {
        let keyboard = [
            iface(product: 0x029A, name: "⌨️", transport: "Bluetooth", page: 0xFF00, usage: 0x12, minorType: "Keyboard"),
            iface(product: 0x029A, name: "⌨️", transport: "Bluetooth", page: 0xFF00, usage: 0x0B, minorType: "Keyboard"),
            iface(product: 0x029A, name: "⌨️", transport: "Bluetooth", page: 0xFF00, usage: 0x4B, minorType: "Keyboard"),
        ]
        let trackpad = [
            iface(product: 0x0265, name: "⬜️", transport: "Bluetooth", page: 0xFF00, usage: 0x03, minorType: "Trackpad"),
            iface(product: 0x0265, name: "⬜️", transport: "Bluetooth", page: 0x0D, usage: 0x01, minorType: "Trackpad"),
            iface(product: 0x0265, name: "⬜️", transport: "Bluetooth", page: 0xFF00, usage: 0x12, minorType: "Trackpad"),
            iface(product: 0x0265, name: "⬜️", transport: "Bluetooth", page: 0xFF00, usage: 0x0B, minorType: "Trackpad"),
        ]
        XCTAssertFalse(SiriRemoteIdentity.isSiriRemoteProduct(keyboard))
        XCTAssertFalse(SiriRemoteIdentity.isSiriRemoteProduct(trackpad))
        XCTAssertFalse(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x004C,
                productID: 0x029A,
                productName: "⌨️",
                primaryUsagePage: 0xFF00,
                primaryUsage: 0x0B,
                transport: "Bluetooth",
                minorType: "Keyboard"
            )
        )
        XCTAssertFalse(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x05AC,
                productID: 0x0506,
                productName: "MagSafe Charger"
            )
        )
    }

    func testUnknownProductNeedsBLEAndRemoteInterfaceCombination() {
        let incomplete = [
            iface(product: 0x0320, name: "NEWSERIAL01", transport: "Bluetooth Low Energy", page: 0xFF00, usage: 0x0B),
        ]
        XCTAssertFalse(SiriRemoteIdentity.isSiriRemoteProduct(incomplete))

        let complete = [
            iface(product: 0x0320, name: "NEWSERIAL01", transport: "Bluetooth Low Energy", page: 0x0C, usage: 0x01),
            iface(product: 0x0320, name: "NEWSERIAL01", transport: "Bluetooth Low Energy", page: 0x0D, usage: 0x01),
            iface(product: 0x0320, name: "NEWSERIAL01", transport: "Bluetooth Low Energy", page: 0xFF00, usage: 0x0B),
        ]
        XCTAssertTrue(SiriRemoteIdentity.isSiriRemoteProduct(complete))

        let classic = complete.map {
            SiriRemoteIdentity.HIDInterfaceDescriptor(
                vendorID: $0.vendorID,
                productID: $0.productID,
                productName: $0.productName,
                transport: "Bluetooth",
                usagePage: $0.usagePage,
                usage: $0.usage
            )
        }
        XCTAssertFalse(SiriRemoteIdentity.isSiriRemoteProduct(classic))
    }

    func testGen3AndGen4KnownIDsStillMatch() {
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
        XCTAssertFalse(
            SiriRemoteIdentity.isSiriRemote(
                vendorID: 0x1234,
                productID: 0x0314,
                productName: "Siri Remote"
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
