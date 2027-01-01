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

    /// Older Apple TV / Siri Remote product IDs already recognised by the detector.
    public static let legacyProductIDs: Set<Int> = [
        0x0221, 0x0255, 0x0266, 0x0267, 0x0269,
        0x0C4E, 0x0C4F, 0x030D, 0x030E,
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
        knownProductIDs.contains(productID)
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

    /// HID usages that distinguish a Siri Remote from Magic Keyboard / Trackpad /
    /// Mouse interfaces. Used when the product ID is unknown.
    public static func isDistinctiveRemoteUsage(page: Int, usage: Int?) -> Bool {
        switch page {
        case 0xFF00:
            return usage == 0x0B
        case 0x0C:
            return usage == 0x04 || usage == 0x109
        case 0x20:
            return true
        default:
            return false
        }
    }

    public static func looksLikeRemoteName(_ productName: String?) -> Bool {
        guard let productName else { return false }
        let name = productName.lowercased()
        return name.contains("remote") || name.contains("siri") || name.contains("apple tv")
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

    /// Detector rule: Apple vendor plus a known product ID, a remote-like name,
    /// or a distinctive Siri Remote HID usage for an unknown newer product ID.
    public static func isSiriRemote(
        vendorID: Int,
        productID: Int?,
        productName: String?,
        primaryUsagePage: Int? = nil,
        primaryUsage: Int? = nil,
        manufacturer: String? = nil,
        transport: String? = nil
    ) -> Bool {
        guard isAppleVendor(vendorID) else { return false }
        if isVirtualHIDDevice(productName: productName, manufacturer: manufacturer, transport: transport) {
            return false
        }
        if let productID, isKnownProductID(productID) {
            return true
        }
        if looksLikeRemoteName(productName) {
            return true
        }
        if let primaryUsagePage,
           isDistinctiveRemoteUsage(page: primaryUsagePage, usage: primaryUsage) {
            return true
        }
        return false
    }
}
