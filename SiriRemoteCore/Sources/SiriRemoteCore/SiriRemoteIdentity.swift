import Foundation

/// HID identity for Apple Siri Remotes that RemoteFlow can drive.
///
/// The 2nd-generation Lightning remote (A2540) reports product `0x0314` (788).
/// The 3rd-generation USB-C remote (A2854) reports product `0x0315` (789).
/// Both advertise the unit serial as the HID product name, so matching has to
/// use the product ID rather than a "Siri Remote" name string.
public enum SiriRemoteIdentity {
    public static let appleVendorID = 0x004C
    public static let appleUSBVendorID = 0x05AC

    /// 2nd-generation Lightning Siri Remote (A2540).
    public static let gen2ProductID = 0x0314
    /// 3rd-generation USB-C Siri Remote (A2854).
    public static let gen3ProductID = 0x0315

    /// Older Apple TV / Siri Remote product IDs already recognised by the detector.
    public static let legacyProductIDs: Set<Int> = [
        0x0221, 0x0255, 0x0266, 0x0267, 0x0269,
        0x0C4E, 0x0C4F, 0x030D, 0x030E,
    ]

    /// Aluminium clickpad remotes that share the same HID and voice layout.
    public static let aluminumProductIDs: Set<Int> = [
        gen2ProductID,
        gen3ProductID,
    ]

    public static let knownProductIDs: Set<Int> = legacyProductIDs.union(aluminumProductIDs)

    public static func isAppleVendor(_ vendorID: Int) -> Bool {
        vendorID == appleVendorID || vendorID == appleUSBVendorID
    }

    public static func isKnownProductID(_ productID: Int) -> Bool {
        knownProductIDs.contains(productID)
    }

    public static func isAluminumProductID(_ productID: Int) -> Bool {
        aluminumProductIDs.contains(productID)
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

    /// Detector rule: Apple vendor plus a known product ID, or a fallback name
    /// match for remotes whose HID product string still contains "remote"/"siri".
    public static func isSiriRemote(vendorID: Int, productID: Int?, productName: String?) -> Bool {
        guard vendorID == appleVendorID else { return false }
        if let productID, isKnownProductID(productID) {
            return true
        }
        guard let productName else { return false }
        let name = productName.lowercased()
        return name.contains("remote") || name.contains("siri") || name.contains("apple tv")
    }
}
