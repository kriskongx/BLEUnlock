import Foundation
import CoreBluetooth
import IOBluetooth
import os.log

private let nameResolutionSubsystem = Bundle.main.bundleIdentifier ?? "com.github.Skyearn.BLEUnlock"
private let nameResolutionLog = OSLog(subsystem: nameResolutionSubsystem, category: "NameResolution")
private var nameResolutionDebugWasEnabled = false
private var nameResolutionDebugGeneration = 0

// MARK: - Cached system lookups (avoid redundant disk I/O)

var _cachedBTPlists: (timestamp: TimeInterval, plist: NSDictionary?, ledevices: [String: NSDictionary])?
let _btPlistCacheTTL: TimeInterval = 30

private func cachedBTResources() -> (plist: NSDictionary?, ledevices: [String: NSDictionary]) {
    let now = Date().timeIntervalSince1970
    if let cache = _cachedBTPlists, now - cache.timestamp < _btPlistCacheTTL {
        return (cache.plist, cache.ledevices)
    }
    let plist = NSDictionary(contentsOfFile: "/Library/Preferences/com.apple.Bluetooth.plist")
    var ledevices: [String: NSDictionary] = [:]
    if let coreCache = plist?["CoreBluetoothCache"] as? NSDictionary {
        for (key, value) in coreCache {
            if let k = key as? String, let v = value as? NSDictionary {
                ledevices[k] = v
            }
        }
    }
    _cachedBTPlists = (now, plist, ledevices)
    return (plist, ledevices)
}

func getMACFromUUID(_ uuid: String) -> String? {
    let (_, ledevices) = cachedBTResources()
    guard let device = ledevices[uuid] else { return nil }
    return device["DeviceAddress"] as? String
}

func getNameFromMAC(_ mac: String) -> String? {
    let (plist, _) = cachedBTResources()
    guard let devcache = plist?["DeviceCache"] as? NSDictionary else { return nil }
    guard let device = (devcache[canonicalMAC(mac)] ?? devcache[mac]) as? NSDictionary else { return nil }
    if let name = device["Name"] as? String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed == "" { return nil }
        return trimmed
    }
    return nil
}


/// Cross-reference a newly discovered device against known devices via MAC address.
/// Normalize a MAC address string to canonical form: lowercase with dashes.
func canonicalMAC(_ mac: String) -> String {
    var s = mac.lowercased()
    s = s.replacingOccurrences(of: ":", with: "-")
    s = s.replacingOccurrences(of: ".", with: "-")
    while s.contains("--") { s = s.replacingOccurrences(of: "--", with: "-") }
    return s.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
}

func findKnownDeviceByMAC(newMAC: String?, knownDevices: [UUID: Device], excluding excludedUUID: UUID? = nil, allowSQLiteLookup: Bool = false) -> Device? {
    guard let newMAC = newMAC else { return nil }
    let normalized = canonicalMAC(newMAC)
    for (uuid, device) in knownDevices where uuid != excludedUUID {
        if let knownMAC = device.macAddr, canonicalMAC(knownMAC) == normalized {
            macInheritLog(" findKnownDeviceByMAC: MATCH \(normalized) via device.macAddr -> uuid=\(device.uuid.uuidString)")
            return device
        }
        if allowSQLiteLookup,
           let knownInfo = getLEDeviceInfoFromUUID(device.uuid.uuidString),
           let knownMAC2 = knownInfo.macAddr,
           canonicalMAC(knownMAC2) == normalized {
            macInheritLog(" findKnownDeviceByMAC: MATCH \(normalized) via LE-db -> uuid=\(device.uuid.uuidString)")
            return device
        }
    }
    macInheritLog(" findKnownDeviceByMAC: NO MATCH for \(normalized)")
    return nil
}

class Device: NSObject {
    let uuid : UUID!
    var peripheral : CBPeripheral?
    var manufacture : String?
    var model : String?
    var advData: Data?
    var isConnectable: Bool?
    var advertisedServiceUUIDs: Set<CBUUID> = []
    var swiftPairName: String?
    var appleProximityModel: String?
    var inferredAdvertisementHint: String?
    var inferredHintSpecificity: Int = 0
    var rssi: Int = 0
    var isVisible = false
    var scanTimer: Timer?
    var macAddr: String?
    var blName: String?
    var advertisedLocalName: String?
    var lastNameDebugSnapshot: String?
    var lastNameDebugGeneration = 0
    /// Timestamp of last MAC resolution attempt; used to throttle redundant lookups.
    var lastMACLookupTime: TimeInterval = 0

    func normalizedName(_ candidate: String?) -> String? {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))
        guard let candidate = candidate?.trimmingCharacters(in: trimSet), !candidate.isEmpty else { return nil }
        return candidate
    }

    func looksLikeTemporaryBroadcastName(_ candidate: String) -> Bool {
        if candidate == "N/A" {
            return true
        }
        if candidate.count >= 12 && candidate.contains("/") && !candidate.contains(" ") {
            return true
        }

        // Short uppercase+digit random broadcast tokens (e.g. Apple Watch "83616DEN").
        if candidate.count >= 8 && candidate.count < 16 {
            let asciiUpperAndDigit = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
            if candidate.unicodeScalars.allSatisfy({ asciiUpperAndDigit.contains($0) }) {
                let digitCount = candidate.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.count
                let upperCount = candidate.unicodeScalars.filter { CharacterSet.uppercaseLetters.contains($0) }.count
                if digitCount >= 2 && upperCount >= 2 {
                    return true
                }
            }
        }

        if candidate.count < 16 {
            return false
        }

        let hasUpper = candidate.rangeOfCharacter(from: .uppercaseLetters) != nil
        let hasLower = candidate.rangeOfCharacter(from: .lowercaseLetters) != nil
        let hasDigit = candidate.rangeOfCharacter(from: .decimalDigits) != nil
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_/"))
        let onlySimpleCharacters = candidate.rangeOfCharacter(from: allowed.inverted) == nil
        return onlySimpleCharacters && ((hasUpper && hasLower) || (hasUpper && hasDigit) || (hasLower && hasDigit))
    }

    func isGenericAppleName(_ name: String) -> Bool {
        name == "iPhone" || name == "iPad" || name == "Apple Watch" || name == "Mac"
    }

    var isAppleDevice: Bool {
        if let adv = advData, adv.count >= 2 {
            let bytes = [UInt8](adv.prefix(2))
            if bytes[0] == 0x4C && bytes[1] == 0x00 { return true }
        }
        return normalizedName(manufacture) == "Apple Inc."
    }

    /// Raw Bluetooth name without appended hardware model, for matching against IOBluetooth paired devices.
    var rawBluetoothName: String? {
        if let name = normalizedName(blName), !looksLikeTemporaryBroadcastName(name) {
            return name
        }
        if let name = normalizedName(peripheral?.name), !looksLikeTemporaryBroadcastName(name) {
            return name
        }
        return nil
    }

    func appleModelDisplayName() -> String? {
        guard let mod = normalizedName(model) else { return nil }
        if let mapped = appleDeviceNames[mod] {
            return mapped
        }
        guard normalizedName(manufacture) == "Apple Inc." || isAppleDevice else { return nil }
        return mod
    }

    func updateNameIfNeeded(_ candidate: String?) {
        guard let candidate = normalizedName(candidate) else { return }
        guard let existing = normalizedName(blName), existing != uuid.description else {
            blName = candidate
            return
        }
        if looksLikeTemporaryBroadcastName(existing) && !looksLikeTemporaryBroadcastName(candidate) {
            blName = candidate
            return
        }
        if isGenericAppleName(existing) && !isGenericAppleName(candidate) && !looksLikeTemporaryBroadcastName(candidate) {
            blName = candidate
        }
    }

    func updateAdvertisedNameIfNeeded(_ candidate: String?) {
        guard let candidate = normalizedName(candidate) else { return }
        if looksLikeTemporaryBroadcastName(candidate),
           let peripheralName = normalizedName(peripheral?.name),
           peripheralName != candidate {
            return
        }
        updateNameIfNeeded(candidate)
    }

    func ingestAdvertisementData(_ advertisementData: [String: Any]) {
        let parsedConnectable: Bool?
        if let connectable = advertisementData[CBAdvertisementDataIsConnectable] as? Bool {
            parsedConnectable = connectable
        } else if let connectableNum = advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber {
            parsedConnectable = connectableNum.boolValue
        } else {
            parsedConnectable = nil
        }
        if let parsedConnectable = parsedConnectable {
            // Once a peripheral advertises connectable, don't let an interleaved
            // non-connectable beacon frame permanently block GATT probing.
            if parsedConnectable || isConnectable == nil {
                isConnectable = parsedConnectable
            }
        }

        if let mfgData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data {
            advData = mfgData
            let parsed = parseManufacturerData(mfgData)
            if let spName = parsed.swiftPairName {
                swiftPairName = spName
            }
            if let apModel = parsed.appleProximityModel {
                appleProximityModel = apModel
            }
            if let hint = parsed.inferredHint, parsed.hintSpecificity >= inferredHintSpecificity {
                inferredAdvertisementHint = hint
                inferredHintSpecificity = parsed.hintSpecificity
            }
        }

        if let uuids = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
            advertisedServiceUUIDs.formUnion(uuids)
        }
        if let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] {
            advertisedServiceUUIDs.formUnion(serviceData.keys)
        }

        if let localName = normalizedName(advertisementData[CBAdvertisementDataLocalNameKey] as? String) {
            advertisedLocalName = localName
            updateAdvertisedNameIfNeeded(localName)
        }
    }

    func deviceInformationName() -> String? {
        let manu = normalizedName(manufacture)
        let mod = normalizedName(model)
        if let mod = mod, let appleName = appleDeviceNames[mod] {
            return appleName
        }
        if let manu = manu {
            if let mod = mod {
                if manu == "Apple Inc." {
                    return appleDeviceNames[mod] ?? mod
                }
                if mod.lowercased().hasPrefix(manu.lowercased()) {
                    return mod
                }
                return "\(manu) \(mod)"
            }
            return manu
        }
        return mod
    }

    /// Resolves a concrete, device-identifying name (never a shared broadcast
    /// type hint). Safe for MAC lookups and duplicate-device correlation.
    func resolvedIdentifyingName() -> String? {
        let peripheralName = normalizedName(peripheral?.name)
        if let cachedName = normalizedName(blName),
           let peripheralName,
           peripheralName != cachedName {
            if (looksLikeTemporaryBroadcastName(cachedName) && !looksLikeTemporaryBroadcastName(peripheralName)) ||
                (isGenericAppleName(cachedName) && !isGenericAppleName(peripheralName) && !looksLikeTemporaryBroadcastName(peripheralName)) {
                blName = peripheralName
            }
        }

        let disName = deviceInformationName()
        let appleModel = appleModelDisplayName()

        func formatBaseName(_ name: String) -> String {
            // Replace generic ("iPhone", "Apple Watch") or temporary random tokens ("83616DEN", "NGOQeq...")
            // once Device Information supplies a concrete model name.
            if (isGenericAppleName(name) || looksLikeTemporaryBroadcastName(name)),
               let disName, !isGenericAppleName(disName) {
                return disName
            }
            // Append the exact Apple model to custom names (e.g. "Mr.Kong Iphone (iPhone 13 Pro)")
            // so multiple Apple devices sharing the same custom name stay distinguishable.
            if let appleModel, !name.localizedCaseInsensitiveContains(appleModel) {
                return "\(name) (\(appleModel))"
            }
            return name
        }

        if let name = normalizedName(blName) {
            return formatBaseName(name)
        }

        if let name = peripheralName {
            blName = name
            return formatBaseName(name)
        }

        if let disName = disName {
            return disName
        }

        if let spName = normalizedName(swiftPairName) {
            return spName
        }

        // Throttle IOBluetooth lookups: only retry after cooldown
        let now = Date().timeIntervalSince1970
        if (macAddr == nil || blName == nil), now - lastMACLookupTime >= 5.0 {
            lastMACLookupTime = now
            if let info = getLEDeviceInfoFromUUID(uuid.description) {
                updateNameIfNeeded(info.name)
                macAddr = macAddr ?? info.macAddr
            }
            if macAddr == nil {
                macAddr = getMACFromUUID(uuid.description)
            }
        }

        if let mac = macAddr, blName == nil {
            blName = getNameFromMAC(mac)
        }

        if let adv = advData, adv.count >= 25 {
            let bytes = [UInt8](adv.prefix(4))
            if bytes == [0x4C, 0x00, 0x02, 0x15] {
                let major = UInt16(adv[20]) << 8 | UInt16(adv[21])
                let minor = UInt16(adv[22]) << 8 | UInt16(adv[23])
                let tx = Int8(bitPattern: adv[24])
                let distance = pow(10, Double(Int(tx) - rssi) / 20.0)
                let d = String(format: "%.1f", distance)
                return "iBeacon [\(major), \(minor)] \(d)m"
            }
        }

        if let name = normalizedName(blName) {
            return name
        }

        if let mac = macAddr {
            return mac
        }

        return nil
    }

    /// Fallback label decoded from advertisement payloads (Apple Continuity,
    /// AirPods/Beats model ID, Microsoft CDP, or standard BLE Service UUIDs)
    /// when no real name is available.
    func inferredAdvertisementName() -> String? {
        if let model = appleProximityModel {
            return model
        }
        if let hint = inferredAdvertisementHint, inferredHintSpecificity >= 30 {
            return hint
        }
        for serviceUUID in advertisedServiceUUIDs {
            if let serviceHint = bleServiceHintNames[serviceUUID] {
                return serviceHint
            }
        }
        if let hint = inferredAdvertisementHint {
            return hint
        }
        return nil
    }

    /// True when an active GATT probe (while the device menu is open) could
    /// uncover a real GAP device name or exact Device Information model.
    func needsActiveNameProbe() -> Bool {
        guard let identifying = resolvedIdentifyingName() else { return true }
        guard normalizedName(model) == nil else { return false }
        if isGenericAppleName(identifying) { return true }
        if looksLikeTemporaryBroadcastName(identifying) { return true }
        // Connectable Apple devices expose 0x180A model IDs (e.g. iPhone14,2 / iPhone19,7),
        // which disambiguates multiple iPhones sharing the same custom name.
        if isAppleDevice { return true }
        return false
    }

    func currentResolvedName() -> String? {
        resolvedIdentifyingName() ?? inferredAdvertisementName()
    }

    /// Clean primary title for modern two-line device rows (without appended "(Model)" suffix).
    func displayPrimaryTitle() -> String {
        let disName = deviceInformationName()
        if let raw = rawBluetoothName {
            if (isGenericAppleName(raw) || looksLikeTemporaryBroadcastName(raw)),
               let disName, !isGenericAppleName(disName) {
                return disName
            }
            return raw
        }
        if let identifying = resolvedIdentifyingName() {
            return identifying
        }
        if let inferred = inferredAdvertisementName() {
            return inferred
        }
        let segments = uuid.uuidString.split(separator: "-")
        return String(segments.first ?? "") + "…" + String(segments.last ?? "")
    }

    /// Optional secondary subtitle (e.g. exact Apple hardware model when primary title is a custom name).
    func displayModelSubtitle() -> String? {
        guard let raw = rawBluetoothName,
              !isGenericAppleName(raw),
              !looksLikeTemporaryBroadcastName(raw),
              let appleModel = appleModelDisplayName(),
              !raw.localizedCaseInsensitiveContains(appleModel) else {
            return nil
        }
        return appleModel
    }

    func logNameResolutionIfNeeded(context: String) {
        // NOTE: Called for every advertisement. The lookups below only run while debug logs are collected, e.g. by `log stream --level debug`.
        let debugEnabled = nameResolutionLog.isEnabled(type: .debug)
        if !debugEnabled {
            nameResolutionDebugWasEnabled = false
            return
        }
        if !nameResolutionDebugWasEnabled {
            nameResolutionDebugWasEnabled = true
            nameResolutionDebugGeneration += 1
        }
        let peripheralName = normalizedName(peripheral?.name)
        let leInfo = getLEDeviceInfoFromUUID(uuid.description)
        let leName = normalizedName(leInfo?.name)
        let leMac = leInfo?.macAddr
        let plistMac = getMACFromUUID(uuid.description)
        let plistName = normalizedName((plistMac ?? macAddr).flatMap(getNameFromMAC))
        let resolvedName = currentResolvedName()

        let finalSource: String
        if normalizedName(advertisedLocalName) != nil {
            finalSource = "advertisementData.localName"
        } else if peripheralName != nil {
            finalSource = "CBPeripheral.name"
        } else if manufacture != nil || model != nil {
            finalSource = "Device Information service"
        } else if swiftPairName != nil {
            finalSource = "Swift Pair manufacturer data"
        } else if leName != nil {
            finalSource = "Bluetooth database"
        } else if plistName != nil {
            finalSource = "Bluetooth plist cache"
        } else if resolvedName?.hasPrefix("iBeacon [") == true {
            finalSource = "iBeacon manufacturer data"
        } else if leMac != nil || plistMac != nil || macAddr != nil {
            finalSource = "MAC address only"
        } else if appleProximityModel != nil {
            finalSource = "Apple proximity pairing model"
        } else if inferredAdvertisementName() != nil {
            finalSource = "advertisement protocol/vendor hint"
        } else {
            finalSource = "UUID fallback"
        }

        let details = [
            "advLocalName=\(advertisedLocalName ?? "<nil>")",
            "peripheralName=\(peripheralName ?? "<nil>")",
            "manufacturer=\(manufacture ?? "<nil>")",
            "model=\(model ?? "<nil>")",
            "connectable=\(isConnectable.map { $0 ? "yes" : "no" } ?? "unknown")",
            "dbName=\(leName ?? "<nil>")",
            "dbMac=\(leMac ?? "<nil>")",
            "plistMac=\(plistMac ?? "<nil>")",
            "plistName=\(plistName ?? "<nil>")",
            "finalValue=\(resolvedName ?? uuid.uuidString)"
        ].joined(separator: " | ")

        let resolution = "\(finalSource) | \(details)"
        guard resolution != lastNameDebugSnapshot || lastNameDebugGeneration != nameResolutionDebugGeneration else { return }
        lastNameDebugSnapshot = resolution
        lastNameDebugGeneration = nameResolutionDebugGeneration
        let uuidString = self.uuid.uuidString
        Logger(nameResolutionLog).debug("uuid=\(uuidString, privacy: .private) | context=\(context, privacy: .public) | rssi=\(self.rssi, privacy: .public) | finalSource=\(finalSource, privacy: .public) | \(details, privacy: .private)")
    }
    
    override var description: String {
        get {
            return currentResolvedName() ?? uuid.description
        }
    }

    init(uuid _uuid: UUID) {
        uuid = _uuid
    }
}

protocol BLEDelegate: AnyObject {
    func newDevice(device: Device)
    func updateDevice(device: Device)
    func removeDevice(device: Device)
    func replaceMonitoredDevice(oldUUID: UUID, with newDevice: Device)
    func updateRSSI(rssi: Int?, active: Bool)
    func updatePresence(shouldUnlock: Bool, shouldLock: Bool, reason: String, device: UUID?, deviceRSSI: Int?)
    func bluetoothPowerWarn()
}

