//
//  RemoteDetector.swift
//  HyperVibe
//
//  Detects Siri Remote via IOKit HID
//

import Foundation
import IOKit
import IOKit.hid

/// Append diagnostic line to /tmp/hypervibe.log (unified-log redacts NSLog under hardened runtime).
func rmDebug(_ msg: String) {
    let line = "\(Date()) \(msg)\n"
    if let data = line.data(using: .utf8) {
        let path = "/tmp/hypervibe.log"
        if let fh = FileHandle(forWritingAtPath: path) {
            fh.seekToEndOfFile()
            fh.write(data)
            try? fh.close()
        } else {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}

class RemoteDetector {
    private var manager: IOHIDManager?
    private var deviceCallback: ((IOHIDDevice?) -> Void)?
    private var currentDevice: IOHIDDevice?
    private var connectedDeviceCount = 0
    // Track devices by vendorID:productID combination
    // A single physical Siri Remote may expose multiple HID interfaces, but we only want to process one
    private var processedDeviceKeys: Set<String> = []
    private let processingQueue = DispatchQueue(label: "com.hypervibe.deviceProcessing")
    // Product keys that passed the product-level remote check. Sibling
    // interfaces are accepted only after that check succeeds.
    private var acceptedRemoteKeys: Set<String> = []
    
    private let appleVendorIDs: [Int] = [
        SiriRemoteIdentity.appleVendorID,
        SiriRemoteIdentity.appleUSBVendorID,
    ]
    
    init(deviceCallback: @escaping (IOHIDDevice?) -> Void) {
        self.deviceCallback = deviceCallback
    }
    
    func startDetection() {
        rmDebug("🛰 starting HID detection (Apple Bluetooth/USB vendors)")
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        guard let manager = manager else {
            rmDebug("⚠️ IOHIDManagerCreate returned nil")
            return
        }

        // SiriMote uses IOHIDManagerSetDeviceMatchingMultiple with per-interface dicts.
        // The Siri Remote A1513 exposes 3 HID interfaces (consumer, game controls, vendor),
        // and the singular variant with vendor-only matching does not enumerate them on
        // recent macOS BLE HID stacks.
        var matchingDicts: [[String: Any]] = []
        for vendorID in appleVendorIDs {
            matchingDicts.append(contentsOf: [
                [kIOHIDVendorIDKey: vendorID, kIOHIDPrimaryUsagePageKey: 0x0C],   // Consumer Page
                [kIOHIDVendorIDKey: vendorID, kIOHIDPrimaryUsagePageKey: 0x0D],   // Digitizer / Game Controls
                [kIOHIDVendorIDKey: vendorID, kIOHIDPrimaryUsagePageKey: 0xFF00], // Apple vendor-defined
                // Generic Desktop is narrowed to the remote's Back/Menu usages so a
                // virtual keyboard such as Karabiner cannot join the match set.
                [kIOHIDVendorIDKey: vendorID, kIOHIDPrimaryUsagePageKey: 0x01, kIOHIDPrimaryUsageKey: 0x86],
                [kIOHIDVendorIDKey: vendorID, kIOHIDPrimaryUsagePageKey: 0x01, kIOHIDPrimaryUsageKey: 0x40],
            ])
        }
        // Gen-3 exposes two additional HID-over-GATT report characteristics as usage-page 0x20
        // interfaces (AppleEmbeddedBluetoothInfrared / AppleEmbeddedBluetoothRadio). They are not
        // needed for normal button/cursor operation, so only seize them during microphone/report
        // diagnostics. The gen-3 protocol requires the 0xAF input-enable byte on every writable
        // non-Input report; omitting these interfaces made the first activation probe incomplete.
        //
        // Seizing them in normal mode was tried as a way to stop macOS seeing the Power button and
        // did NOT work — loginwindow still received it — so it is not worth occupying the IR/radio
        // interfaces. The power-button sleep is handled by the loginwindow preference instead.
        if CommandLine.arguments.contains("--dump-reports") ||
           CommandLine.arguments.contains("--capture-mic") ||
           CommandLine.arguments.contains("--activate-mic") ||
           CommandLine.arguments.contains("--native-ptt") ||
           CommandLine.arguments.contains("--direct-ptt") {
            for vendorID in appleVendorIDs {
                matchingDicts.append([
                    kIOHIDVendorIDKey: vendorID,
                    kIOHIDPrimaryUsagePageKey: 0x20,
                ])
            }
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matchingDicts as CFArray)

        IOHIDManagerRegisterDeviceMatchingCallback(manager, deviceAddedCallback, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerRegisterDeviceRemovalCallback(manager, deviceRemovedCallback, Unmanaged.passUnretained(self).toOpaque())

        // Explicitly request Input Monitoring access. IOHIDManagerOpen alone can fail with
        // kIOReturnNotPermitted (0xE00002E2) WITHOUT surfacing a prompt — especially when launched
        // as a signed .app — so ask first: this triggers the macOS prompt when the state is
        // undetermined, and tells us clearly when it's denied.
        var inputMonitoringGranted = true
        if #available(macOS 10.15, *) {
            inputMonitoringGranted = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            rmDebug("🔐 Input Monitoring access: " + (inputMonitoringGranted
                ? "granted"
                : "NOT granted — enable RemoteFlow in System Settings → Privacy & Security → Input Monitoring, then relaunch"))
        }

        // IOHIDManagerOpen opens every currently matched device. An unrelated Apple HID
        // device (Karabiner VirtualHID, Touch ID keyboard vendor page, etc.) can make the
        // manager return kIOReturnUnsupported (0xE00002C7) even when Input Monitoring is
        // granted. Only a permission failure is fatal; otherwise keep scheduling and
        // enumerate, then open the Siri Remote interfaces individually.
        let openResult = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if SiriRemoteIdentity.hidManagerOpenIsFatal(
            result: openResult,
            inputMonitoringGranted: inputMonitoringGranted
        ) {
            rmDebug(String(format: "⚠️ IOHIDManagerOpen stopped detection (IOReturn=0x%X) — Input Monitoring not granted", openResult))
            return
        }
        if openResult == kIOReturnSuccess {
            rmDebug("🛰 IOHIDManagerOpen success")
        } else {
            rmDebug(String(format: "⚠️ IOHIDManagerOpen returned 0x%X (%@) — continuing; will open Siri Remote devices individually",
                           openResult, ioReturnLabel(openResult)))
        }

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.enumerateAllDevices()
        }
    }
    
    func stopDetection() {
        if let manager = manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            self.manager = nil
        }
        currentDevice = nil
        processedDeviceKeys.removeAll()
        acceptedRemoteKeys.removeAll()
        connectedDeviceCount = 0
        deviceCallback?(nil)
    }
    
    private func enumerateAllDevices() {
        guard let manager = manager,
              let deviceSet = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            rmDebug("🛰 IOHIDManagerCopyDevices returned nil/empty (TCC block or matching mismatch)")
            return
        }
        rmDebug("🛰 enumeration found \(deviceSet.count) HID device(s) matching filter")
        for device in deviceSet {
            let v = hidInt(device, kIOHIDVendorIDKey) ?? -1
            let p = hidInt(device, kIOHIDProductIDKey) ?? -1
            let n = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "?"
            let manufacturer = IOHIDDeviceGetProperty(device, kIOHIDManufacturerKey as CFString) as? String ?? "?"
            let transport = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String ?? "?"
            let pup = hidInt(device, kIOHIDPrimaryUsagePageKey) ?? -1
            let pu  = hidInt(device, kIOHIDPrimaryUsageKey) ?? -1
            let accepted = productIsSiriRemote(device, among: deviceSet)
            rmDebug(String(format: "🛰 candidate vendor=0x%X product=0x%X usagePage=0x%X usage=0x%X transport=%@ manufacturer=%@ name=%@ accepted=%@",
                           v, p, pup, pu, transport, manufacturer, n, accepted ? "yes" : "no"))
            if accepted {
                rememberRemote(device)
            }
        }
        for device in deviceSet where productIsSiriRemote(device, among: deviceSet) {
            handleDeviceAdded(device)
        }
    }
    
    private func ioReturnLabel(_ value: IOReturn) -> String {
        switch value {
        case kIOReturnSuccess: return "success"
        case kIOReturnUnsupported: return "unsupported"
        case kIOReturnNotPermitted: return "not permitted"
        case kIOReturnExclusiveAccess: return "exclusive access"
        case kIOReturnBusy: return "busy"
        default: return "other"
        }
    }

    private func hidInt(_ device: IOHIDDevice, _ key: String) -> Int? {
        if let value = IOHIDDeviceGetProperty(device, key as CFString) as? Int {
            return value
        }
        return (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue
    }

    private func deviceKey(for device: IOHIDDevice) -> String {
        let vendorID = hidInt(device, kIOHIDVendorIDKey) ?? 0
        let productID = hidInt(device, kIOHIDProductIDKey) ?? 0
        return "\(vendorID):\(productID)"
    }

    private func rememberRemote(_ device: IOHIDDevice) {
        acceptedRemoteKeys.insert(deviceKey(for: device))
    }

    private func descriptor(for device: IOHIDDevice) -> SiriRemoteIdentity.HIDInterfaceDescriptor {
        let minor = (IOHIDDeviceGetProperty(device, "MinorType" as CFString) as? String)
            ?? (IOHIDDeviceGetProperty(device, "Minor Type" as CFString) as? String)
        return SiriRemoteIdentity.HIDInterfaceDescriptor(
            vendorID: hidInt(device, kIOHIDVendorIDKey) ?? -1,
            productID: hidInt(device, kIOHIDProductIDKey),
            productName: IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String,
            manufacturer: IOHIDDeviceGetProperty(device, kIOHIDManufacturerKey as CFString) as? String,
            transport: IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String,
            minorType: minor,
            usagePage: hidInt(device, kIOHIDPrimaryUsagePageKey),
            usage: hidInt(device, kIOHIDPrimaryUsageKey)
        )
    }

    private func productInterfaces(for device: IOHIDDevice, among devices: Set<IOHIDDevice>? = nil) -> [SiriRemoteIdentity.HIDInterfaceDescriptor] {
        let key = deviceKey(for: device)
        let pool: Set<IOHIDDevice>
        if let devices {
            pool = devices
        } else if let manager = manager,
                  let copied = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> {
            pool = copied
        } else {
            pool = [device]
        }
        return pool.filter { deviceKey(for: $0) == key }.map(descriptor(for:))
    }

    private func productIsSiriRemote(_ device: IOHIDDevice, among devices: Set<IOHIDDevice>? = nil) -> Bool {
        SiriRemoteIdentity.isSiriRemoteProduct(productInterfaces(for: device, among: devices))
    }

    private func isSiriRemote(_ device: IOHIDDevice) -> Bool {
        if productIsSiriRemote(device) {
            rememberRemote(device)
            return true
        }
        return false
    }
    
    func handleDeviceAdded(_ device: IOHIDDevice) {
        handleDeviceAdded(device, attachSiblings: true)
    }

    private func handleDeviceAdded(_ device: IOHIDDevice, attachSiblings: Bool) {
        guard isSiriRemote(device) else { return }
        if attachSiblings {
            attachSiblingInterfaces(of: device)
        }
        
        // Get device properties (safe to read from any thread)
        let vendorID = hidInt(device, kIOHIDVendorIDKey) ?? 0
        let productID = hidInt(device, kIOHIDProductIDKey) ?? 0
        
        // Create a key based on vendor+product to group all HID interfaces from the same physical device
        // A single Siri Remote may expose multiple HID interfaces (buttons, touch, etc.)
        // but they all share the same vendor and product ID
        let deviceKey = "\(vendorID):\(productID)"
        
        // Use a serialized queue to prevent race conditions when processing devices
        processingQueue.async { [weak self] in
            guard let self = self else { return }
            
            let shouldLog: Bool
            if !self.processedDeviceKeys.contains(deviceKey) {
                // First time seeing this vendor+product combination - log it
                self.processedDeviceKeys.insert(deviceKey)
                self.connectedDeviceCount += 1
                shouldLog = true
            } else {
                // Already seen this vendor+product - skip logging but still process the device
                shouldLog = false
            }
            
            // Always set currentDevice to the latest device (for tracking)
            self.currentDevice = device
            
            // Only log once per physical device (vendor+product combination)
            if shouldLog {
                let productName = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Unknown"
                print("✅ Siri Remote connected: \(productName) (Vendor: 0x\(String(vendorID, radix: 16, uppercase: true)), Product: 0x\(String(productID, radix: 16, uppercase: true)))")
            }
            
            // Always pass the device to the callback - RemoteInputHandler needs all HID interfaces
            DispatchQueue.main.async {
                self.deviceCallback?(device)
            }
        }
    }
    
    func handleDeviceRemoved(_ device: IOHIDDevice) {
        let removedKey = deviceKey(for: device)
        guard acceptedRemoteKeys.contains(removedKey) || processedDeviceKeys.contains(removedKey) else { return }
        
        // Get device properties (safe to read from any thread)
        let vendorID = hidInt(device, kIOHIDVendorIDKey) ?? 0
        let productID = hidInt(device, kIOHIDProductIDKey) ?? 0
        
        // Create the same key based on vendor+product
        let deviceKey = "\(vendorID):\(productID)"
        
        // Use a serialized queue to prevent race conditions
        processingQueue.async { [weak self] in
            guard let self = self else { return }
            
            // Only process removal if we've seen this device before
            guard self.processedDeviceKeys.contains(deviceKey) else { return }
            
            self.processedDeviceKeys.remove(deviceKey)
            self.acceptedRemoteKeys.remove(deviceKey)
            self.connectedDeviceCount = max(0, self.connectedDeviceCount - 1)
            
            if self.connectedDeviceCount == 0 {
                let productName = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Unknown"
                print("❌ Siri Remote disconnected: \(productName)")
                self.currentDevice = nil
                DispatchQueue.main.async {
                    self.deviceCallback?(nil)
                }
            }
        }
    }

    /// After a product passes the remote check, attach its sibling interfaces.
    private func attachSiblingInterfaces(of device: IOHIDDevice) {
        guard let manager = manager,
              let deviceSet = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return }
        let key = deviceKey(for: device)
        for sibling in deviceSet where deviceKey(for: sibling) == key && sibling != device {
            handleDeviceAdded(sibling, attachSiblings: false)
        }
    }
}

// C callbacks
private func deviceAddedCallback(context: UnsafeMutableRawPointer?, result: IOReturn, sender: UnsafeMutableRawPointer?, device: IOHIDDevice) {
    guard let context = context else { return }
    let detector = Unmanaged<RemoteDetector>.fromOpaque(context).takeUnretainedValue()
    detector.handleDeviceAdded(device)
}

private func deviceRemovedCallback(context: UnsafeMutableRawPointer?, result: IOReturn, sender: UnsafeMutableRawPointer?, device: IOHIDDevice) {
    guard let context = context else { return }
    let detector = Unmanaged<RemoteDetector>.fromOpaque(context).takeUnretainedValue()
    detector.handleDeviceRemoved(device)
}
