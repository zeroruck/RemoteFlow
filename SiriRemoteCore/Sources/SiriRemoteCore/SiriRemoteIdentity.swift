import Foundation

/// HID identity for Apple Siri Remotes that RemoteFlow can drive.
///
/// Confirmed clickpad product IDs:
/// - 2nd-generation Lightning (A2540): Bluetooth HID `0x0314` (788)
/// - 3rd-generation USB-C (A2854): Bluetooth HID `0x0315` (789)
/// - 4th-generation USB-C (A3592): USB `0x0316` (790) on The Apple Wiki;
///   Bluetooth HID is treated as the same ID, with a capability fallback if a
///   newer remote reports a different product ID. Aluminium remotes advertise
///   the unit serial as the HID product name, so matching cannot rely on a
///   "Siri Remote" name string.
public enum SiriRemoteIdentity {
    public static let appleVendorID = 0x004C
    public static let appleUSBVendorID = 0x05AC

    /// 2nd-generation Lightning Siri Remote (A2540).
    public static let gen2ProductID = 0x0314
    /// 3rd-generation USB-C Siri Remote (A2854).
    public static let gen3ProductID = 0x0315
    /// 4th-generation USB-C Siri Remote (A3592). USB PID confirmed; Bluetooth
    /// HID is expected to use the same value.
    public static let gen4ProductID = 0x0316

    /// Older Apple TV / Siri Remote product IDs. Magic Keyboard / Trackpad / Mouse
    /// IDs that previously appeared in this list are excluded below.
    public static let legacyProductIDs: Set<Int> = [
        0x0221, 0x0255, 0x0266,
        0x0C4E, 0x0C4F,
    ]

    /// Magic Keyboard, Trackpad, and Mouse product IDs. These share Apple vendor
    /// pages with the Siri Remote and must never be seized.
    public static let magicInputProductIDs: Set<Int> = [
        0x0265, // Magic Trackpad 2
        0x0267, // Magic Keyboard
        0x0269, // Magic Mouse 2
        0x026C, // Magic Keyboard with Numeric Keypad
        0x029A, // Magic Keyboard with Touch ID
        0x029C, // Magic Keyboard (2nd generation)
        0x029F, // Magic Keyboard with Touch ID and Numeric Keypad
        0x030D, // Magic Mouse
        0x030E, // Magic Trackpad
        0x0322, // Touch ID Magic Keyboard vendor interface seen on macOS
    ]

    /// Aluminium clickpad remotes that share the same HID and voice layout.
    public static let clickpadProductIDs: Set<Int> = [
        gen2ProductID,
        gen3ProductID,
        gen4ProductID,
    ]

    /// Kept for call sites that previously meant gen-2/gen-3 only.
    public static let aluminumProductIDs: Set<Int> = clickpadProductIDs

    public static let knownProductIDs: Set<Int> = legacyProductIDs.union(clickpadProductIDs)

    public static func isAppleVendor(_ vendorID: Int) -> Bool {
        vendorID == appleVendorID || vendorID == appleUSBVendorID
    }

    public static func isKnownProductID(_ productID: Int) -> Bool {
        knownProductIDs.contains(productID) && !magicInputProductIDs.contains(productID)
    }

    public static func isMagicInputProductID(_ productID: Int) -> Bool {
        magicInputProductIDs.contains(productID)
    }

    public static func isBluetoothLowEnergyTransport(_ transport: String?) -> Bool {
        guard let transport else { return false }
        let value = transport.lowercased()
        return value.contains("low energy") || value == "ble" || value.contains("bluetooth le")
    }

    public static func isClassicBluetoothTransport(_ transport: String?) -> Bool {
        guard let transport else { return false }
        let value = transport.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if isBluetoothLowEnergyTransport(transport) { return false }
        return value == "bluetooth" || value.contains("bluetooth classic")
    }

    public static func isPointerOrKeyboardMinorType(_ minorType: String?) -> Bool {
        guard let minorType else { return false }
        let value = minorType.lowercased()
        return value.contains("keyboard") || value.contains("trackpad") || value.contains("mouse")
    }

    public static func isAluminumProductID(_ productID: Int) -> Bool {
        clickpadProductIDs.contains(productID)
    }

    public static func isClickpadProductID(_ productID: Int) -> Bool {
        clickpadProductIDs.contains(productID)
    }

    /// Parse a product ID from IORegistry integers or `system_profiler` strings
    /// such as `0x0314`, `0x314`, or `788`.
    public static func parseProductID(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("0x") {
            return Int(trimmed.dropFirst(2), radix: 16)
        }
        if let decimal = Int(trimmed) {
            return decimal
        }
        return Int(trimmed, radix: 16)
    }

    public static func isAluminumProductID(_ raw: String) -> Bool {
        guard let productID = parseProductID(raw) else { return false }
        return isAluminumProductID(productID)
    }

    public static func isClickpadProductID(_ raw: String) -> Bool {
        isAluminumProductID(raw)
    }

    public static func looksLikeRemoteName(_ productName: String?) -> Bool {
        guard let productName else { return false }
        let name = productName.lowercased()
        return name.contains("remote") || name.contains("siri") || name.contains("apple tv")
    }

    public struct HIDInterfaceDescriptor: Equatable {
        public var vendorID: Int
        public var productID: Int?
        public var productName: String?
        public var manufacturer: String?
        public var transport: String?
        public var minorType: String?
        public var usagePage: Int?
        public var usage: Int?

        public init(
            vendorID: Int,
            productID: Int?,
            productName: String? = nil,
            manufacturer: String? = nil,
            transport: String? = nil,
            minorType: String? = nil,
            usagePage: Int? = nil,
            usage: Int? = nil
        ) {
            self.vendorID = vendorID
            self.productID = productID
            self.productName = productName
            self.manufacturer = manufacturer
            self.transport = transport
            self.minorType = minorType
            self.usagePage = usagePage
            self.usage = usage
        }
    }

    /// Unknown product IDs match only when the same product exposes the clickpad
    /// remote combination: consumer control, digitizer, and management.
    public static func hasRemoteInterfaceCombination(_ interfaces: [HIDInterfaceDescriptor]) -> Bool {
        let hasConsumer = interfaces.contains { $0.usagePage == 0x0C && $0.usage == 0x01 }
        let hasDigitizer = interfaces.contains { $0.usagePage == 0x0D }
        let hasManagement = interfaces.contains { $0.usagePage == 0xFF00 && $0.usage == 0x0B }
        return hasConsumer && hasDigitizer && hasManagement
    }

    public static func isRejectedInputDevice(_ descriptor: HIDInterfaceDescriptor) -> Bool {
        if isVirtualHIDDevice(
            productName: descriptor.productName,
            manufacturer: descriptor.manufacturer,
            transport: descriptor.transport
        ) {
            return true
        }
        if let productID = descriptor.productID, isMagicInputProductID(productID) {
            return true
        }
        // A known remote ID is accepted even if the HID transport string is the
        // generic "Bluetooth". Classic Bluetooth still rejects every other device.
        if isClassicBluetoothTransport(descriptor.transport),
           !(descriptor.productID.map(isKnownProductID) ?? false) {
            return true
        }
        if isPointerOrKeyboardMinorType(descriptor.minorType) {
            return true
        }
        return false
    }

    /// Product-level match. Known remote IDs are accepted directly. An unknown
    /// product ID is accepted only when it is Bluetooth Low Energy and exposes
    /// the remote interface combination.
    public static func isSiriRemoteProduct(_ interfaces: [HIDInterfaceDescriptor]) -> Bool {
        guard let first = interfaces.first else { return false }
        guard interfaces.allSatisfy({ isAppleVendor($0.vendorID) }) else { return false }
        if interfaces.contains(where: isRejectedInputDevice) {
            return false
        }
        if let productID = first.productID, isKnownProductID(productID) {
            return true
        }
        guard interfaces.contains(where: { isBluetoothLowEnergyTransport($0.transport) }) else {
            return false
        }
        return hasRemoteInterfaceCombination(interfaces)
    }

    /// Virtual HID sources such as Karabiner-Elements report Apple vendor IDs
    /// and usage pages that overlap the Siri Remote filters. They are not remotes.
    public static func isVirtualHIDDevice(
        productName: String?,
        manufacturer: String? = nil,
        transport: String? = nil
    ) -> Bool {
        let fields = [productName, manufacturer, transport].compactMap { $0?.lowercased() }
        return fields.contains { field in
            field.contains("karabiner")
                || field.contains("virtualhid")
                || field.contains("virtual hid")
                || field == "virtual"
        }
    }

    /// `IOHIDManagerOpen` can fail because one unrelated matched device refuses
    /// to open. Only a permission error should stop detection.
    public static let ioReturnNotPermitted: Int32 = -536870174 // 0xE00002E2

    public static func hidManagerOpenIsFatal(result: Int32, inputMonitoringGranted: Bool) -> Bool {
        !inputMonitoringGranted || result == ioReturnNotPermitted
    }

    /// Single-interface helper for call sites that do not yet have the product's
    /// full interface list. Unknown product IDs never match from one usage alone.
    public static func isSiriRemote(
        vendorID: Int,
        productID: Int?,
        productName: String?,
        primaryUsagePage: Int? = nil,
        primaryUsage: Int? = nil,
        manufacturer: String? = nil,
        transport: String? = nil,
        minorType: String? = nil
    ) -> Bool {
        isSiriRemoteProduct([
            HIDInterfaceDescriptor(
                vendorID: vendorID,
                productID: productID,
                productName: productName,
                manufacturer: manufacturer,
                transport: transport,
                minorType: minorType,
                usagePage: primaryUsagePage,
                usage: primaryUsage
            )
        ])
    }
}
