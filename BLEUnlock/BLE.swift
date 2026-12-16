import Foundation
import CoreBluetooth
import IOBluetooth
import os

func macInheritLog(_ message: String) {}


let DeviceInformation = CBUUID(string:"180A")
let ManufacturerName = CBUUID(string:"2A29")
let ModelName = CBUUID(string:"2A24")
let ExposureNotification = CBUUID(string:"FD6F")
let AppleFindMyService = CBUUID(string:"FD44")

/// Bluetooth SIG company identifiers used only as a fallback when a peripheral
/// advertises no local name and exposes no readable GATT name/model.
let bleVendorNames: [UInt16: String] = [
    0x004C: "Apple",
    0x0006: "Microsoft",
    0x0075: "Samsung",
    0x02DE: "Samsung",
    0x00E0: "Google",
    0x018E: "Google",
    0x0087: "Garmin",
    0x0059: "Nordic",
    0x02E5: "Espressif",
    0x0157: "Huami",
    0x038F: "Xiaomi",
    0x027D: "Huawei",
    0x09C6: "HONOR",
    0x03AB: "Meizu",
    0x079A: "OPPO",
    0x0837: "vivo",
    0x072F: "OnePlus",
    0x01DA: "Logitech",
    0x0111: "SteelSeries",
    0x068E: "Razer",
    0x0A82: "Corsair",
    0x012D: "Sony",
    0x009E: "Bose",
    0x0057: "Harman",
    0x0494: "Sennheiser",
    0x0103: "Bang & Olufsen",
    0x00CC: "Beats",
    0x0CC2: "Anker",
    0x00D1: "Polar",
    0x009F: "Suunto",
    0x01FC: "Wahoo",
    0x03FF: "Withings",
    0x067C: "Tile",
    0x0171: "Amazon",
    0x005D: "Realtek",
    0x000F: "Broadcom",
    0x000D: "Texas Instruments",
    0x0001: "Nokia",
    0x05F0: "Beken",
    0x0211: "Telink",
    0x05D6: "JieLi",
    0x0B27: "Aqara",
    0x07D0: "Tuya",
    0x02C5: "Lenovo",
    0x041E: "Dell",
    0x0046: "MediaTek",
    0x001D: "Qualcomm",
    0x000A: "Qualcomm",
    0x0002: "Intel",
]

/// Apple Continuity Proximity Pairing (0x07) 2-byte product identifiers.
let appleProximityPairingModels: [UInt16: String] = [
    0x0220: "AirPods",
    0x0F20: "AirPods (2nd gen)",
    0x1320: "AirPods (3rd gen)",
    0x1920: "AirPods 4",
    0x1B20: "AirPods 4 (ANC)",
    0x0E20: "AirPods Pro",
    0x1420: "AirPods Pro 2",
    0x2420: "AirPods Pro 2 (USB-C)",
    0x0A20: "AirPods Max",
    0x1F20: "AirPods Max (USB-C)",
    0x0320: "Powerbeats3",
    0x0520: "BeatsX",
    0x0620: "Beats Solo3",
    0x0920: "Beats Studio3",
    0x0B20: "Powerbeats Pro",
    0x0C20: "Beats Solo Pro",
    0x0D20: "Powerbeats",
    0x1020: "Beats Flex",
    0x1120: "Beats Studio Buds",
    0x1220: "Beats Fit Pro",
    0x1620: "Beats Studio Buds +",
    0x1720: "Beats Studio Pro",
    0x2520: "Beats Solo Buds",
    0x2620: "Beats Solo 4",
]

/// Well-known 16-bit BLE Service UUIDs that identify a device type or vendor
/// when no local name or manufacturer data is advertised.
let bleServiceHintNames: [CBUUID: String] = [
    CBUUID(string: "FD44"): "Apple Find My",
    CBUUID(string: "FE2C"): "Google Fast Pair",
    CBUUID(string: "FE9F"): "Google Nearby",
    CBUUID(string: "FCF1"): "Google Device",
    CBUUID(string: "FD87"): "Google Device",
    CBUUID(string: "FEAA"): "Eddystone Beacon",
    CBUUID(string: "FEED"): "Tile Tracker",
    CBUUID(string: "FD5A"): "Samsung SmartTag",
    CBUUID(string: "FD59"): "Samsung Device",
    CBUUID(string: "FD69"): "Samsung Device",
    CBUUID(string: "FE95"): "Xiaomi Device",
    CBUUID(string: "FDEE"): "Huawei Device",
    CBUUID(string: "FD96"): "OPPO Device",
    CBUUID(string: "FE07"): "Sonos Speaker",
    CBUUID(string: "FEBE"): "Bose Device",
    CBUUID(string: "FE8F"): "Philips Hue",
    CBUUID(string: "FE03"): "Amazon Device",
    CBUUID(string: "1812"): "Bluetooth HID",
    CBUUID(string: "180D"): "Heart Rate Monitor",
    CBUUID(string: "184E"): "LE Audio Device",
]

struct ParsedAdvertisementInfo {
    var swiftPairName: String?
    var appleProximityModel: String?
    var inferredHint: String?
    var hintSpecificity: Int = 0
}

private func isPrintableBLEDisplayName(_ string: String) -> Bool {
    guard string.count >= 2, string.count <= 64 else { return false }
    for scalar in string.unicodeScalars {
        if CharacterSet.controlCharacters.contains(scalar) {
            return false
        }
    }
    return true
}

private func parseAppleManufacturerBytes(_ bytes: [UInt8]) -> ParsedAdvertisementInfo {
    var result = ParsedAdvertisementInfo()
    guard bytes.count >= 4, bytes[0] == 0x4C, bytes[1] == 0x00 else {
        if bytes.count >= 2, bytes[0] == 0x4C, bytes[1] == 0x00 {
            result.inferredHint = "Apple Device"
            result.hintSpecificity = 10
        }
        return result
    }

    var offset = 2
    var bestHint: String?
    var bestScore = 0

    while offset + 1 < bytes.count {
        let tlvType = bytes[offset]
        let tlvLen = Int(bytes[offset + 1])
        let valueStart = offset + 2
        let valueEnd = valueStart + tlvLen
        if valueEnd > bytes.count {
            // Some Apple packets truncate or carry a single non-TLV payload.
            break
        }
        let value = Array(bytes[valueStart..<valueEnd])

        switch tlvType {
        case 0x07: // Proximity Pairing (AirPods / Beats)
            if value.count >= 3 && value[0] == 0x01 {
                let modelID = (UInt16(value[1]) << 8) | UInt16(value[2])
                if let modelName = appleProximityPairingModels[modelID] {
                    result.appleProximityModel = modelName
                } else if bestScore < 70 {
                    bestHint = "Apple Audio"
                    bestScore = 70
                }
            }
        case 0x0B: // Magic Switch (Apple Watch)
            if bestScore < 65 {
                bestHint = "Apple Watch"
                bestScore = 65
            }
        case 0x12: // Offline Finding / Find My
            if bestScore < 60 {
                bestHint = "Apple Find My"
                bestScore = 60
            }
        case 0x0C: // Handoff
            if bestScore < 50 {
                bestHint = "Apple Handoff"
                bestScore = 50
            }
        case 0x05: // AirDrop
            if bestScore < 45 {
                bestHint = "Apple AirDrop"
                bestScore = 45
            }
        case 0x09, 0x0A: // AirPlay Target / Source
            if bestScore < 45 {
                bestHint = "Apple AirPlay"
                bestScore = 45
            }
        case 0x06: // HomeKit
            if bestScore < 45 {
                bestHint = "Apple HomeKit"
                bestScore = 45
            }
        case 0x0D, 0x0E: // Tethering Target / Source
            if bestScore < 40 {
                bestHint = "Apple Hotspot"
                bestScore = 40
            }
        case 0x0F: // Nearby Action
            if bestScore < 35 {
                bestHint = "Apple Nearby Action"
                bestScore = 35
            }
        case 0x10: // Nearby Info
            if bestScore < 30 {
                bestHint = "Apple Nearby"
                bestScore = 30
            }
        default:
            break
        }

        offset = valueEnd
    }

    if let bestHint = bestHint {
        result.inferredHint = bestHint
        result.hintSpecificity = bestScore
    } else {
        result.inferredHint = "Apple Device"
        result.hintSpecificity = 10
    }
    return result
}

private func parseMicrosoftManufacturerBytes(_ bytes: [UInt8]) -> ParsedAdvertisementInfo {
    var result = ParsedAdvertisementInfo()
    guard bytes.count >= 3, bytes[0] == 0x06, bytes[1] == 0x00 else {
        if bytes.count >= 2, bytes[0] == 0x06, bytes[1] == 0x00 {
            result.inferredHint = "Microsoft Device"
            result.hintSpecificity = 10
        }
        return result
    }

    let scenario = bytes[2]
    switch scenario {
    case 0x01: // Connected Devices Platform (CDP)
        let deviceType: UInt8 = bytes.count >= 4 ? (bytes[3] & 0x3F) : 0
        switch deviceType {
        case 1:
            result.inferredHint = "Xbox One"
            result.hintSpecificity = 55
        case 6:
            result.inferredHint = "iPhone (Phone Link)"
            result.hintSpecificity = 50
        case 7:
            result.inferredHint = "iPad (Phone Link)"
            result.hintSpecificity = 50
        case 8:
            result.inferredHint = "Android (Phone Link)"
            result.hintSpecificity = 50
        case 9:
            result.inferredHint = "Windows Desktop"
            result.hintSpecificity = 55
        case 11:
            result.inferredHint = "Windows Phone"
            result.hintSpecificity = 50
        case 12:
            result.inferredHint = "Linux (Microsoft)"
            result.hintSpecificity = 50
        case 13:
            result.inferredHint = "Windows IoT"
            result.hintSpecificity = 50
        case 14:
            result.inferredHint = "Surface Hub"
            result.hintSpecificity = 55
        case 15:
            result.inferredHint = "Windows Laptop"
            result.hintSpecificity = 55
        case 16:
            result.inferredHint = "Windows Tablet"
            result.hintSpecificity = 55
        default:
            result.inferredHint = "Windows PC"
            result.hintSpecificity = 40
        }
    case 0x03: // Swift Pair
        if bytes.count >= 5 {
            let subScenario = bytes[3]
            let nameStart: Int?
            switch subScenario {
            case 0x00:
                nameStart = 5
            case 0x01:
                nameStart = 7
            case 0x02:
                nameStart = 8
            default:
                nameStart = nil
            }
            if let start = nameStart, start < bytes.count {
                let raw = Data(bytes[start...])
                if let candidate = String(data: raw, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))),
                   isPrintableBLEDisplayName(candidate) {
                    result.swiftPairName = candidate
                }
            }
        }
        result.inferredHint = "Microsoft Swift Pair"
        result.hintSpecificity = 45
    default:
        result.inferredHint = "Microsoft Device"
        result.hintSpecificity = 10
    }
    return result
}

private func isPureAppleFindMyManufacturerData(_ data: Data) -> Bool {
    let bytes = [UInt8](data)
    guard bytes.count >= 4, bytes[0] == 0x4C, bytes[1] == 0x00 else { return false }
    var offset = 2
    var foundFindMy = false
    while offset + 1 < bytes.count {
        let tlvType = bytes[offset]
        let tlvLen = Int(bytes[offset + 1])
        let valueEnd = offset + 2 + tlvLen
        if valueEnd > bytes.count { return false }
        if tlvType != 0x12 { return false }
        foundFindMy = true
        offset = valueEnd
    }
    return foundFindMy && offset == bytes.count
}

func isNonConnectableAppleFindMyAdvertisement(_ advertisementData: [String: Any], peripheralName: String? = nil) -> Bool {
    let connectable: Bool?
    if let flag = advertisementData[CBAdvertisementDataIsConnectable] as? Bool {
        connectable = flag
    } else if let num = advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber {
        connectable = num.boolValue
    } else {
        connectable = nil
    }
    guard connectable == false else { return false }

    if let local = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
       !local.isEmpty {
        return false
    }
    if let pName = peripheralName?.trimmingCharacters(in: .whitespacesAndNewlines),
       !pName.isEmpty {
        return false
    }

    if let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data {
        return isPureAppleFindMyManufacturerData(mfg)
    }

    if let uuids = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID],
       uuids.contains(AppleFindMyService) {
        return true
    }
    if let svcData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data],
       svcData[AppleFindMyService] != nil {
        return true
    }
    return false
}

private func parseManufacturerData(_ data: Data) -> ParsedAdvertisementInfo {
    let bytes = [UInt8](data)
    guard bytes.count >= 2 else { return ParsedAdvertisementInfo() }
    let companyID = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
    if companyID == 0x004C {
        return parseAppleManufacturerBytes(bytes)
    }
    if companyID == 0x0006 {
        return parseMicrosoftManufacturerBytes(bytes)
    }
    var result = ParsedAdvertisementInfo()
    if let vendor = bleVendorNames[companyID] {
        result.inferredHint = "\(vendor) Device"
        result.hintSpecificity = 15
    }
    return result
}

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

private func flushBTPlistsCache() {
    _cachedBTPlists = nil
}

func getMACFromUUID(_ uuid: String) -> String? {
    let (_, ledevices) = cachedBTResources()
    guard let device = ledevices[uuid] else { return nil }
    return device["DeviceAddress"] as? String
}

func getNameFromMAC(_ mac: String) -> String? {
    let (plist, _) = cachedBTResources()
    guard let devcache = plist?["DeviceCache"] as? NSDictionary else { return nil }
    guard let device = devcache[mac] as? NSDictionary else { return nil }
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

func findKnownDeviceByMAC(newMAC: String?, knownDevices: [UUID: Device]) -> Device? {
    guard let newMAC = newMAC else { return nil }
    let normalized = canonicalMAC(newMAC)
    // print("[BLEUnlock][MACInherit] findKnownDeviceByMAC: searching for normalized=\(normalized) in \(knownDevices.count) devices")
    for (_, device) in knownDevices {
        if let knownMAC = device.macAddr, canonicalMAC(knownMAC) == normalized {
            macInheritLog(" findKnownDeviceByMAC: MATCH \(normalized) via device.macAddr -> uuid=\(device.uuid.uuidString)")
            return device
        }
        if let knownInfo = getLEDeviceInfoFromUUID(device.uuid.uuidString),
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
        guard normalizedName(manufacture) == "Apple Inc.", let mod = normalizedName(model) else { return nil }
        return appleDeviceNames[mod] ?? mod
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
        if let manu = manu {
            if let mod = mod {
                if manu == "Apple Inc." {
                    if let appleName = appleDeviceNames[mod] {
                        return appleName
                    }
                    return mod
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

    func hasIdentifyingName() -> Bool {
        resolvedIdentifyingName() != nil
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
        if #available(macOS 11.0, *) {
            Logger(nameResolutionLog).debug("uuid=\(uuidString, privacy: .private) | context=\(context, privacy: .public) | rssi=\(self.rssi, privacy: .public) | finalSource=\(finalSource, privacy: .public) | \(details, privacy: .private)")
        } else if #available(macOS 10.14, *) {
            os_log(.debug, log: nameResolutionLog,
                   "uuid=%{private}@ | context=%{public}@ | rssi=%{public}d | finalSource=%{public}@ | %{private}@",
                   uuidString as NSString, context as NSString, self.rssi,
                   finalSource as NSString, details as NSString)
        } else {
            // macOS 10.13 fallback: os_log's privacy-aware Swift API is unavailable.
            NSLog("%@", "[BLEUnlock][NameResolution] uuid=\(uuidString) | context=\(context) | rssi=\(self.rssi) | finalSource=\(finalSource) | \(details)")
        }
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

protocol BLEDelegate {
    func newDevice(device: Device)
    func updateDevice(device: Device)
    func removeDevice(device: Device)
    func replaceMonitoredDevice(oldUUID: UUID, with newDevice: Device)
    func updateRSSI(rssi: Int?, active: Bool)
    func updatePresence(shouldUnlock: Bool, shouldLock: Bool, reason: String, device: UUID?, deviceRSSI: Int?)
    func bluetoothPowerWarn()
}

enum UnlockDeviceLogic: Int {
    case anyClose = 0
    case allClose = 1
}

enum LockDeviceLogic: Int {
    case allAway = 0
    case anyAway = 1
}

class MonitoredDeviceState {
    /// Mutable so a privacy-rotation remap can move the state to the new UUID.
    var uuid: UUID
    weak var peripheral: CBPeripheral?
    var proximityTimer: Timer?
    var signalTimer: Timer?
    var evidence = ProximityEvidence()
    var lastReadAt = 0.0
    var activeModeTimer: Timer?
    var connectionTimer: Timer?
    var presence = true
    var lastRSSI: Int?
    /// Last calibrated RSSI ever observed; survives signal loss so a `.lost`
    /// lock can be attributed with the device's own final signal value.
    var lastKnownRSSI: Int?
    var lastCloseNotifyAt: TimeInterval = 0

    init(uuid: UUID) {
        self.uuid = uuid
    }

    var active: Bool {
        activeModeTimer != nil
    }

    func invalidateTimers() {
        proximityTimer?.invalidate()
        signalTimer?.invalidate()
        activeModeTimer?.invalidate()
        connectionTimer?.invalidate()
        proximityTimer = nil
        signalTimer = nil
        activeModeTimer = nil
        connectionTimer = nil
    }
}

/// Cached paired device list for IOBluetooth MAC resolution.
/// Refreshed lazily to avoid querying system daemon on every BLE discovery.
var cachedPairedDevices: [(name: String, address: String, hasDeviceClass: Bool)]?
var cachedPairedDevicesTimestamp: TimeInterval = 0
let pairedDevicesCacheTTL: TimeInterval = 30

func refreshPairedDevicesCache() {
    let now = Date().timeIntervalSince1970
    guard now - cachedPairedDevicesTimestamp > pairedDevicesCacheTTL else { return }
    cachedPairedDevicesTimestamp = now
    guard let paired = IOBluetoothDevice.pairedDevices() else {
        cachedPairedDevices = nil
        return
    }
    cachedPairedDevices = paired.compactMap { d in
        guard let dev = d as? IOBluetoothDevice,
              let name = dev.name,
              let addr = dev.addressString else { return nil }
        let hasClass = dev.deviceClassMajor != 0 || dev.deviceClassMinor != 0
        return (name: name, address: addr, hasDeviceClass: hasClass)
    }
}

func resolveMACForDeviceName(_ name: String) -> String? {
    refreshPairedDevicesCache()
    guard let devices = cachedPairedDevices else { return nil }
    // Collect all name matches
    let matches = devices.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    if matches.isEmpty { return nil }
    if matches.count == 1 { return matches[0].address }
    // Ambiguous: prefer the entry with a device class (classic Bluetooth paired device)
    // over BLE-only entries which typically have no device class.
    if let classic = matches.first(where: { $0.hasDeviceClass }) {
        return classic.address
    }
    // All are BLE-only — return the first
    return matches[0].address
}

class BLE: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let UNLOCK_DISABLED = 1
    let LOCK_DISABLED = -100
    var centralMgr : CBCentralManager!
    var devices : [UUID : Device] = [:]
    var delegate: BLEDelegate?
    var scanMode = false
    /// The device menu is open and lists nearby devices.
    var menuScanning = false

    /// A scan is needed while the device menu lists nearby devices, or while a monitored device has no active-mode connection to read RSSI from.
    var needsScan: Bool {
        menuScanning || monitoredStates.values.contains { !$0.active }
    }
    var monitoredUUIDs: Set<UUID> = [] {
        didSet {
            macInheritLog("monitoredUUIDs changed: oldCount=\(oldValue.count) newCount=\(monitoredUUIDs.count) uuids=\(monitoredUUIDs.map(\.uuidString).sorted().joined(separator: ", "))")
        }
    }
    var monitoredStates: [UUID: MonitoredDeviceState] = [:]

    // MARK: GATT info-connect throttle
    // Background probing stays strictly serial (1 connection) for monitored
    // devices only. While the device menu is open (`menuScanning`), up to 4
    // connectable peripherals are probed concurrently so an unresponsive device
    // cannot stall nearby phones behind its timeout.
    struct GATTInfoRecord {
        var backoffUntil: TimeInterval = 0
        var resolved = false
        var attempts = 0
    }
    class ActiveGATTInfoProbe {
        let uuid: UUID
        let isScopedMonitored: Bool
        var watchdogTimer: Timer?
        var nameGraceTimer: Timer?
        var readsPending = 0
        var gotNameOrValue = false
        var readError = false

        init(uuid: UUID, isScopedMonitored: Bool) {
            self.uuid = uuid
            self.isScopedMonitored = isScopedMonitored
        }

        func invalidateTimers() {
            watchdogTimer?.invalidate()
            watchdogTimer = nil
            nameGraceTimer?.invalidate()
            nameGraceTimer = nil
        }
    }
    var gattInfoState: [UUID: GATTInfoRecord] = [:]
    var activeGATTInfoProbes: [UUID: ActiveGATTInfoProbe] = [:]
    var gattInfoConnectQueue: [UUID] = []
    let gattInfoConnectTimeout: TimeInterval = 12
    let gattInfoMenuProbeTimeout: TimeInterval = 3.0
    let gattInfoNameGraceInterval: TimeInterval = 0.8
    let gattInfoMenuMaxConcurrent = 4
    let gattInfoBackgroundMaxConcurrent = 1
    let gattInfoConnectQueueMax = 24
    let gattInfoUnknownMaxAttempts = 2

    private var currentGATTInfoConcurrencyLimit: Int {
        menuScanning ? gattInfoMenuMaxConcurrent : gattInfoBackgroundMaxConcurrent
    }

    /// Remap monitored UUID when a physical device's UUID rotates (e.g. privacy rotation).
    /// Transfers monitoredState to the new peripheral and persists the updated set.
    @discardableResult
    func remapMonitoredUUID(from oldUUID: UUID, to newUUID: UUID, peripheral: CBPeripheral?) -> Bool {
        guard isMonitoring(uuid: oldUUID) else { return false }
        // Only remap when the old UUID is no longer visible — if it's still
        // being detected, keep tracking it to prevent flip-flop.
        guard let dev = devices[oldUUID], !dev.isVisible else { return false }
        var updatedUUIDs = monitoredUUIDs
        updatedUUIDs.remove(oldUUID)
        updatedUUIDs.insert(newUUID)
        if let oldState = monitoredStates.removeValue(forKey: oldUUID) {
            // Keep the state's own uuid in sync with its dictionary key; otherwise
            // callbacks keyed by `state.uuid` (RSSI history, offsets, roles, logs)
            // keep targeting the stale UUID after rotation.
            oldState.uuid = newUUID
            if let p = peripheral {
                oldState.peripheral = p
            }
            monitoredStates[newUUID] = oldState
        }
        monitoredUUIDs = updatedUUIDs
        UserDefaults.standard.set(monitoredUUIDs.map { $0.uuidString }, forKey: "devices")
        macInheritLog(" remapMonitoredUUID: \(oldUUID) -> \(newUUID)")
        bleDebugLog("Remapped monitoring from \(oldUUID) to \(newUUID)")
        return true
    }


    var presence = false
    var shouldLock = false
    var unlockDeviceLogic: UnlockDeviceLogic = .anyClose
    var lockDeviceLogic: LockDeviceLogic = .allAway
    var lockRSSI = -80
    var unlockRSSI = -60
    var proximityTimeout = 5.0
    var signalTimeout = 60.0
    var lockOnSignalLoss = true
    var powerWarn = true
    var passiveMode = false
    var effectiveSampleGap: TimeInterval {
        passiveMode ? ProximityEvidence.passiveMaximumSampleGap : ProximityEvidence.maximumSampleGap
    }
    var thresholdRSSI = -70
    /// Optional per-device RSSI calibration offset provider (in dBm, e.g. +10 for AirPods).
    var rssiOffsetProvider: ((UUID) -> Int)?
    /// Optional per-device proximity role provider (both / unlockOnly / lockOnly).
    var deviceRoleProvider: ((UUID) -> DeviceRole)?
    /// Optional callback invoked when a monitored device observes a calibrated RSSI sample.
    var onCalibratedRSSI: ((UUID, Int) -> Void)?
    var lastAuthorizationRefreshAt = 0.0
    let minimumAuthorizationRefreshInterval = 2.0
    var monitoringSuspended = false

    var isBluetoothAuthorized: Bool {
        if #available(macOS 10.15, *) {
            switch CBManager.authorization {
            case .allowedAlways:
                return true
            case .denied, .restricted:
                return false
            case .notDetermined:
                return centralMgr.state == .poweredOn || centralMgr.state == .poweredOff
            @unknown default:
                return centralMgr.state != .unauthorized
            }
        }
        return centralMgr.state != .unauthorized
    }

    var needsPermissionRecovery: Bool {
        guard scanMode || !monitoredUUIDs.isEmpty else { return false }
        switch centralMgr.state {
        case .unauthorized, .unknown, .resetting:
            return true
        default:
            return false
        }
    }

    func recoverAfterPermissionChangeIfNeeded() {
        guard !monitoringSuspended else { return }
        if centralMgr.state == .poweredOn {
            scanForPeripherals()
            return
        }
        guard needsPermissionRecovery else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastAuthorizationRefreshAt >= minimumAuthorizationRefreshInterval else { return }
        lastAuthorizationRefreshAt = now
        bleDebugLog("Refreshing Bluetooth authorization state")
        centralMgr.stopScan()
        centralMgr.delegate = nil
        centralMgr = CBCentralManager(delegate: self, queue: nil)
    }

    func scanForPeripherals() {
        guard !monitoringSuspended else { return }
        guard needsScan else { return }
        guard !centralMgr.isScanning else { return }
        guard centralMgr.state == .poweredOn else { return }
        centralMgr.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        //print("Start scanning")
    }

    func startScanning() {
        menuScanning = true
        scanMode = true
        scanForPeripherals()
        // Immediately probe already-visible connectable devices (strongest first)
        // that were discovered while the menu was closed.
        let candidates = devices.values
            .filter { $0.isVisible && $0.peripheral != nil }
            .sorted { $0.rssi > $1.rssi }
        for device in candidates {
            if let peripheral = device.peripheral {
                tryGATTConnectForInfo(peripheral)
            }
        }
    }

    func stopScanning() {
        menuScanning = false
        // Immediately cancel any unmonitored menu-only GATT probes so closing
        // the device menu leaves zero background GATT traffic.
        cancelUnmonitoredGATTInfoProbes()
        // Keep scanMode true when devices are monitored so UUID rotations
        // are still detected during background/locked-screen operation.
        if !monitoredUUIDs.isEmpty {
            if !needsScan { centralMgr.stopScan() }
            return
        }
        scanMode = false
        resetGATTInfoConnectState()
        if !needsScan {
            centralMgr.stopScan()
        }
    }

    func setPassiveMode(_ mode: Bool) {
        passiveMode = mode
        if passiveMode {
            for state in monitoredStates.values {
                state.activeModeTimer?.invalidate()
                state.activeModeTimer = nil
                state.connectionTimer?.invalidate()
                state.connectionTimer = nil
                if let p = state.peripheral {
                    centralMgr.cancelPeripheralConnection(p)
                }
            }
        }
        scanForPeripherals()
    }

    func suspendMonitoringForSystemSleep() {
        guard !monitoringSuspended else { return }
        monitoringSuspended = true
        resetGATTInfoConnectState()
        centralMgr.stopScan()

        for state in monitoredStates.values {
            state.invalidateTimers()
            state.lastRSSI = nil
            state.lastReadAt = 0
            state.evidence = ProximityEvidence()
            state.presence = false
            if let peripheral = state.peripheral, peripheral.state != .disconnected {
                centralMgr.cancelPeripheralConnection(peripheral)
            }
        }

        for device in devices.values {
            device.scanTimer?.invalidate()
            device.scanTimer = nil
            device.isVisible = false
            if !isMonitoring(uuid: device.uuid),
               let peripheral = device.peripheral,
               peripheral.state != .disconnected {
                centralMgr.cancelPeripheralConnection(peripheral)
            }
        }

        presence = false
        shouldLock = false
        updateAggregateRSSI()
    }

    func resumeMonitoringAfterSystemWake() {
        guard monitoringSuspended else { return }
        monitoringSuspended = false
        // Give never-reseen devices a start time so a device that stays absent
        // after wake can still time out to `.lost` instead of blocking all-away forever.
        let now = ProcessInfo.processInfo.systemUptime
        for state in monitoredStates.values where state.evidence.lastSampleAt == nil {
            state.evidence = ProximityEvidence(startedAt: now)
        }
        guard scanMode || !monitoredUUIDs.isEmpty else { return }
        scanForPeripherals()
    }

    func isMonitoring(uuid: UUID) -> Bool {
        monitoredUUIDs.contains(uuid)
    }

    func stopMonitoring(_ state: MonitoredDeviceState) {
        state.invalidateTimers()
        if let p = state.peripheral {
            centralMgr.cancelPeripheralConnection(p)
        }
    }

    func startMonitor(uuid: UUID) {
        startMonitor(uuids: Set([uuid]))
    }

    func startMonitor(uuids: Set<UUID>) {
        let removed = monitoredUUIDs.subtracting(uuids)
        for uuid in removed {
            if let state = monitoredStates.removeValue(forKey: uuid) {
                stopMonitoring(state)
            }
        }

        monitoredUUIDs = uuids
        for uuid in uuids {
            let state = monitoredStates[uuid] ?? MonitoredDeviceState(uuid: uuid)
            state.presence = true
            state.evidence = ProximityEvidence(startedAt: ProcessInfo.processInfo.systemUptime)
            state.proximityTimer?.invalidate()
            state.proximityTimer = nil

            if let device = devices[uuid] {
                state.peripheral = device.peripheral ?? state.peripheral
                state.lastRSSI = nil
            } else {
                state.lastRSSI = nil
            }

            monitoredStates[uuid] = state
            resetSignalTimer(for: state)
        }

        presence = !uuids.isEmpty
        shouldLock = false
        updateAggregateRSSI()
        if !uuids.isEmpty {
            scanMode = true
        }
        scanForPeripherals()
    }

    func setUnlockDeviceLogic(_ logic: UnlockDeviceLogic) {
        unlockDeviceLogic = logic
        updateAggregatePresence(reason: "logic")
    }

    func setLockDeviceLogic(_ logic: LockDeviceLogic) {
        lockDeviceLogic = logic
        updateAggregatePresence(reason: "logic")
    }

    func role(for uuid: UUID) -> DeviceRole {
        deviceRoleProvider?(uuid) ?? .both
    }

    func updateAggregatePresence(reason: String, device: UUID? = nil, deviceRSSI: Int? = nil, notify: Bool = true) {
        let states = monitoredUUIDs.compactMap { monitoredStates[$0] }
        let unlockStates = states.filter { role(for: $0.uuid).allowsUnlock }
        let lockStates = states.filter { role(for: $0.uuid).allowsLock }
        let newPresence: Bool
        let newShouldLock: Bool
        if unlockStates.isEmpty {
            newPresence = false
        } else {
            switch unlockDeviceLogic {
            case .anyClose:
                newPresence = unlockStates.contains(where: { $0.presence })
            case .allClose:
                newPresence = unlockStates.allSatisfy { $0.presence }
            }
        }
        if lockStates.isEmpty {
            newShouldLock = false
        } else {
            switch lockDeviceLogic {
            case .allAway:
                newShouldLock = lockStates.allSatisfy { !$0.presence }
            case .anyAway:
                newShouldLock = lockStates.contains(where: { !$0.presence })
            }
        }
        guard newPresence != presence || newShouldLock != shouldLock else { return }
        presence = newPresence
        shouldLock = newShouldLock
        if notify {
            delegate?.updatePresence(shouldUnlock: newPresence, shouldLock: newShouldLock, reason: reason, device: device, deviceRSSI: deviceRSSI)
        }
    }

    func updateAggregateRSSI() {
        let visibleStates = monitoredStates.values.filter { $0.lastRSSI != nil }
        let bestRSSI = visibleStates.compactMap(\.lastRSSI).max()
        let active = visibleStates.contains(where: { $0.active })
        delegate?.updateRSSI(rssi: bestRSSI, active: active)
    }

    func hasStableUnlockEvidence() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let gap = effectiveSampleGap
        let states = monitoredUUIDs.compactMap { monitoredStates[$0] }.filter { role(for: $0.uuid).allowsUnlock }
        guard !states.isEmpty else { return false }
        switch unlockDeviceLogic {
        case .anyClose: return states.contains { $0.evidence.isStablyClose(now: now, maxSampleGap: gap) }
        case .allClose: return states.allSatisfy { $0.evidence.isStablyClose(now: now, maxSampleGap: gap) }
        }
    }

    /// Returns true if any monitored device is currently present, stably close,
    /// or freshly observed at or above the lock threshold (desk/hysteresis zone).
    /// Prevents false intruder alerts when the owner manually unlocks at their desk
    /// before RSSI crosses the stricter `unlockRSSI`.
    func hasNearbyMonitoredDevice(maxSampleAge: TimeInterval = 15.0) -> Bool {
        if presence || hasStableUnlockEvidence() {
            return true
        }
        let now = ProcessInfo.processInfo.systemUptime
        let effectiveLock = lockRSSI == LOCK_DISABLED ? unlockRSSI : lockRSSI
        return monitoredUUIDs.compactMap { monitoredStates[$0] }.contains { state in
            state.presence || state.evidence.isNearby(now: now, lockRSSI: effectiveLock, maxSampleAge: maxSampleAge)
        }
    }

    func hasFreshWeakEvidence() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let gap = effectiveSampleGap
        return monitoredUUIDs.compactMap { monitoredStates[$0] }
            .filter { role(for: $0.uuid).allowsLock }
            .contains {
                $0.evidence.isWeak(now: now, delay: 0, maxSampleGap: gap)
            }
    }

    /// A lock-eligible device that is already away (presence=false) but sits in
    /// the gap between "no longer fresh" and "signal timeout": neither `.away`
    /// nor `.lost` yet. Lock polling must survive this gap, otherwise an
    /// all-away decision that becomes true only when the device times out is
    /// never re-evaluated (no new sample, presence already false => no event).
    func hasPendingSignalLoss() -> Bool {
        guard lockOnSignalLoss else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let gap = effectiveSampleGap
        return monitoredUUIDs.compactMap { monitoredStates[$0] }
            .filter { role(for: $0.uuid).allowsLock && !$0.presence }
            .contains {
                $0.evidence.lockReason(now: now, awayDelay: proximityTimeout,
                                       signalTimeout: signalTimeout, maxSampleGap: gap) == nil
                    && $0.evidence.isAwaitingSignalLoss(now: now, signalTimeout: signalTimeout)
            }
    }

    struct AutomaticLockTrigger {
        let reason: ProximityLockReason
        let device: UUID?
        let rssi: Int?
    }

    func automaticLockTrigger(idleSeconds: TimeInterval, protectWhileActive: Bool) -> AutomaticLockTrigger? {
        let lockStates = monitoredUUIDs
            .filter { role(for: $0).allowsLock }
            .compactMap { monitoredStates[$0] }
        guard !lockStates.isEmpty else { return nil }
        guard let decision = AutomaticLockSafety.decision(
            evidence: lockStates.map(\.evidence),
            requireAllAway: lockDeviceLogic == .allAway,
            now: ProcessInfo.processInfo.systemUptime, idleSeconds: idleSeconds,
            awayDelay: proximityTimeout, signalTimeout: signalTimeout,
            lockOnSignalLoss: lockOnSignalLoss, protectWhileActive: protectWhileActive,
            maxSampleGap: effectiveSampleGap) else {
            return nil
        }
        let culprit = lockStates[decision.triggeringIndex]
        return AutomaticLockTrigger(
            reason: decision.reason,
            device: culprit.uuid,
            rssi: culprit.evidence.filteredRSSI ?? culprit.lastRSSI ?? culprit.lastKnownRSSI
        )
    }

    func automaticLockReason(idleSeconds: TimeInterval, protectWhileActive: Bool) -> ProximityLockReason? {
        automaticLockTrigger(idleSeconds: idleSeconds, protectWhileActive: protectWhileActive)?.reason
    }

    func resetSignalTimer(for state: MonitoredDeviceState) {
        state.signalTimer?.invalidate()
        state.signalTimer = Timer.scheduledTimer(withTimeInterval: signalTimeout, repeats: false, block: { [weak self, weak state] _ in
            guard let self = self, let state = state else { return }
            bleDebugLog("Device \(state.uuid) is lost")
            let lastRSSI = state.lastRSSI
            state.lastRSSI = nil
            state.activeModeTimer?.invalidate()
            state.activeModeTimer = nil
            state.connectionTimer?.invalidate()
            state.connectionTimer = nil
            state.proximityTimer?.invalidate()
            state.proximityTimer = nil
            state.evidence.expireSignal()
            self.updateAggregateRSSI()
            if state.presence {
                state.presence = false
                self.updateAggregatePresence(reason: "lost", device: state.uuid, deviceRSSI: lastRSSI)
            } else if self.shouldLock {
                // Device was already away; its timeout may be the last missing
                // piece of an all-away decision. Re-arm automatic lock checks.
                self.delegate?.updatePresence(shouldUnlock: self.presence, shouldLock: true,
                                              reason: "lost", device: state.uuid, deviceRSSI: lastRSSI)
            }
        })
        if let timer = state.signalTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            bleDebugLog("Bluetooth powered on")
            lastAuthorizationRefreshAt = 0
            if !monitoringSuspended && !monitoredStates.values.contains(where: { $0.active }) {
                scanForPeripherals()
            }
            powerWarn = false
        case .poweredOff:
            bleDebugLog("Bluetooth powered off")
            lastAuthorizationRefreshAt = 0
            for state in monitoredStates.values {
                state.invalidateTimers()
                state.lastRSSI = nil
                state.evidence = ProximityEvidence()
                state.presence = false
            }
            presence = false
            shouldLock = false
            updateAggregateRSSI()
            if powerWarn {
                powerWarn = false
                delegate?.bluetoothPowerWarn()
            }
        default:
            break
        }
    }
    
    func calibratedRSSI(_ rawRSSI: Int, for uuid: UUID) -> Int {
        guard rawRSSI < 0 && rawRSSI > -127 else { return rawRSSI }
        let offset = rssiOffsetProvider?(uuid) ?? 0
        guard offset != 0 else { return rawRSSI }
        return max(-126, min(-1, rawRSSI + offset))
    }

    func updateMonitoredState(_ state: MonitoredDeviceState, rssi: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        let gap = effectiveSampleGap
        let wasStablyClose = state.evidence.isStablyClose(now: now, maxSampleGap: gap)
        let effectiveRSSI = calibratedRSSI(rssi, for: state.uuid)
        guard state.evidence.observe(rssi: effectiveRSSI, now: now,
                                     unlockRSSI: unlockRSSI == UNLOCK_DISABLED ? lockRSSI : unlockRSSI,
                                     lockRSSI: lockRSSI == LOCK_DISABLED ? unlockRSSI : lockRSSI,
                                     maxSampleGap: gap),
              let estimatedRSSI = state.evidence.filteredRSSI else { return }
        state.lastRSSI = estimatedRSSI
        state.lastKnownRSSI = estimatedRSSI
        onCalibratedRSSI?(state.uuid, estimatedRSSI)
        updateAggregateRSSI()

        if state.evidence.isStablyClose(now: now, maxSampleGap: gap) {
            if !state.presence {
                bleDebugLog("Device \(state.uuid) is stably close")
                state.presence = true
                state.lastCloseNotifyAt = now
                updateAggregatePresence(reason: "close", device: state.uuid, deviceRSSI: estimatedRSSI)
            } else if !wasStablyClose || (presence && now - state.lastCloseNotifyAt >= 3.0) {
                // Fresh close evidence can arrive after display wake, a short dropout,
                // or while the screen is still locked awaiting a follow-up unlock attempt.
                state.lastCloseNotifyAt = now
                delegate?.updatePresence(shouldUnlock: presence, shouldLock: shouldLock, reason: "close", device: state.uuid, deviceRSSI: estimatedRSSI)
            }
        }

        if estimatedRSSI >= (lockRSSI == LOCK_DISABLED ? unlockRSSI : lockRSSI) {
            if let timer = state.proximityTimer {
                timer.invalidate()
                bleDebugLog("Proximity timer canceled for \(state.uuid)")
                state.proximityTimer = nil
            }
        } else if state.presence && state.proximityTimer == nil {
            state.proximityTimer = Timer.scheduledTimer(withTimeInterval: proximityTimeout, repeats: false, block: { [weak self, weak state] _ in
                guard let self = self, let state = state else { return }
                state.proximityTimer = nil
                // A weak sample followed by silence does not prove continued distance.
                guard state.evidence.isWeak(now: ProcessInfo.processInfo.systemUptime,
                                            delay: self.proximityTimeout,
                                            maxSampleGap: self.effectiveSampleGap) else { return }
                bleDebugLog("Device \(state.uuid) is away")
                let lastRSSI = state.lastRSSI
                state.presence = false
                self.updateAggregatePresence(reason: "away", device: state.uuid, deviceRSSI: lastRSSI)
            })
            if let timer = state.proximityTimer {
                RunLoop.main.add(timer, forMode: .common)
            }
            bleDebugLog("Proximity timer started for \(state.uuid)")
        } else if !state.presence && shouldLock {
            // Re-arm automatic lock checks if shouldLock is already true and fresh weak evidence
            // arrives after a previous timer stopped during a temporary advertising gap.
            delegate?.updatePresence(shouldUnlock: presence, shouldLock: shouldLock, reason: "away", device: state.uuid, deviceRSSI: estimatedRSSI)
        }
        resetSignalTimer(for: state)
    }

    /// Re-evaluates proximity timers immediately after the user changes lock/unlock RSSI or delay.
    func recheckProximityAfterThresholdChange() {
        let now = ProcessInfo.processInfo.systemUptime
        let gap = effectiveSampleGap
        let effectiveLock = lockRSSI == LOCK_DISABLED ? unlockRSSI : lockRSSI
        let effectiveUnlock = unlockRSSI == UNLOCK_DISABLED ? lockRSSI : unlockRSSI
        for state in monitoredStates.values {
            guard let rssi = state.lastRSSI else { continue }
            _ = state.evidence.observe(rssi: rssi, now: now, unlockRSSI: effectiveUnlock, lockRSSI: effectiveLock, maxSampleGap: gap)
            if rssi >= effectiveLock {
                state.proximityTimer?.invalidate()
                state.proximityTimer = nil
            } else if state.presence && state.proximityTimer == nil {
                state.proximityTimer = Timer.scheduledTimer(withTimeInterval: proximityTimeout, repeats: false, block: { [weak self, weak state] _ in
                    guard let self = self, let state = state else { return }
                    state.proximityTimer = nil
                    guard state.evidence.isWeak(now: ProcessInfo.processInfo.systemUptime,
                                                delay: self.proximityTimeout,
                                                maxSampleGap: self.effectiveSampleGap) else { return }
                    let lastRSSI = state.lastRSSI
                    state.presence = false
                    self.updateAggregatePresence(reason: "away", device: state.uuid, deviceRSSI: lastRSSI)
                })
                if let timer = state.proximityTimer {
                    RunLoop.main.add(timer, forMode: .common)
                }
            }
        }
        updateAggregatePresence(reason: "threshold", notify: true)
        if shouldLock {
            delegate?.updatePresence(shouldUnlock: presence, shouldLock: shouldLock, reason: "threshold", device: nil, deviceRSSI: nil)
        }
    }

    func monitoredState(for peripheral: CBPeripheral) -> MonitoredDeviceState? {
        monitoredStates[peripheral.identifier]
    }
    /// Check if GATT connection for device-info is warranted:
    /// 1. Monitored device or rotation-matching device (always allowed, including background).
    /// 2. Connectable unmonitored device currently visible in the open device menu
    ///    that lacks a concrete name (or only shows a generic Apple name like "iPhone").
    func shouldGATTConnectForInfo(_ device: Device) -> Bool {
        if let record = gattInfoState[device.uuid] {
            if record.resolved { return false }
            if record.backoffUntil > Date().timeIntervalSince1970 { return false }
        }
        if gattInfoScopeMatch(device) {
            return device.manufacture == nil && device.model == nil
        }
        guard menuScanning, !monitoringSuspended, centralMgr.state == .poweredOn else { return false }
        guard device.isVisible else { return false }
        // Never waste a GATT slot on non-connectable beacons.
        guard device.isConnectable != false else { return false }
        guard device.needsActiveNameProbe() else { return false }
        let attempts = gattInfoState[device.uuid]?.attempts ?? 0
        return attempts < gattInfoUnknownMaxAttempts
    }

    /// Scope filter: monitored itself, or real identifying name/MAC matches a monitored device.
    private func gattInfoScopeMatch(_ device: Device) -> Bool {
        if isMonitoring(uuid: device.uuid) { return true }
        if let name = device.resolvedIdentifyingName(), !name.isEmpty {
            return devices.contains { isMonitoring(uuid: $0.key) && $0.value.resolvedIdentifyingName() == name }
        }
        if let mac = device.macAddr {
            return devices.contains { isMonitoring(uuid: $0.key) && $0.value.macAddr == mac }
        }
        return false
    }

    /// Throttled GATT connect for device-info: concurrent pool while menu is open,
    /// serial in background; released by lifecycle events with a watchdog backstop.
    func tryGATTConnectForInfo(_ peripheral: CBPeripheral) {
        guard let device = devices[peripheral.identifier] else { return }
        guard shouldGATTConnectForInfo(device) else { return }
        // Already connected/connecting: info discovery piggybacks on that
        // connection (didConnect -> discoverServices), no extra connect needed.
        guard peripheral.state == .disconnected else { return }
        guard activeGATTInfoProbes[peripheral.identifier] == nil,
              !gattInfoConnectQueue.contains(peripheral.identifier) else { return }
        if gattInfoConnectQueue.count >= gattInfoConnectQueueMax {
            // Replace the weakest queued unmonitored entry if this device is closer.
            if let weakestIdx = gattInfoConnectQueue.indices
                .filter({ idx in
                    guard let queued = devices[gattInfoConnectQueue[idx]] else { return true }
                    return !gattInfoScopeMatch(queued)
                })
                .min(by: { (devices[gattInfoConnectQueue[$0]]?.rssi ?? -127) < (devices[gattInfoConnectQueue[$1]]?.rssi ?? -127) }) {
                let weakestRSSI = devices[gattInfoConnectQueue[weakestIdx]]?.rssi ?? -127
                if gattInfoScopeMatch(device) || device.rssi > weakestRSSI {
                    gattInfoConnectQueue.remove(at: weakestIdx)
                } else {
                    return
                }
            } else {
                return
            }
        }
        gattInfoConnectQueue.append(peripheral.identifier)
        popNextGATTInfoConnect()
    }

    private func startGATTInfoConnect(_ peripheral: CBPeripheral) {
        guard !monitoringSuspended, centralMgr.state == .poweredOn else {
            gattInfoConnectQueue.removeAll { $0 == peripheral.identifier }
            return
        }
        let isScopedMonitored = devices[peripheral.identifier].map(gattInfoScopeMatch) ?? false
        let probe = ActiveGATTInfoProbe(uuid: peripheral.identifier, isScopedMonitored: isScopedMonitored)
        activeGATTInfoProbes[peripheral.identifier] = probe

        var record = gattInfoState[peripheral.identifier] ?? GATTInfoRecord()
        record.attempts += 1
        gattInfoState[peripheral.identifier] = record

        let timeout = isScopedMonitored ? gattInfoConnectTimeout : gattInfoMenuProbeTimeout
        centralMgr.connect(peripheral, options: nil)

        probe.watchdogTimer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false, block: { [weak self] _ in
            guard let self = self else { return }
            guard self.activeGATTInfoProbes[peripheral.identifier] != nil else { return }
            self.finishGATTInfoConnect(peripheral, outcome: .timeout)
            if !self.isMonitoring(uuid: peripheral.identifier) {
                self.centralMgr.cancelPeripheralConnection(peripheral)
            }
        })
        if let timer = probe.watchdogTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func popNextGATTInfoConnect() {
        while activeGATTInfoProbes.count < currentGATTInfoConcurrencyLimit && !gattInfoConnectQueue.isEmpty {
            // Prioritize monitored/scope-matched devices, then strongest RSSI.
            let bestIndex = gattInfoConnectQueue.indices.max { a, b in
                let devA = devices[gattInfoConnectQueue[a]]
                let devB = devices[gattInfoConnectQueue[b]]
                let monA = devA.map(gattInfoScopeMatch) ?? false
                let monB = devB.map(gattInfoScopeMatch) ?? false
                if monA != monB { return !monA && monB }
                return (devA?.rssi ?? -127) < (devB?.rssi ?? -127)
            } ?? 0
            let uuid = gattInfoConnectQueue.remove(at: bestIndex)
            guard activeGATTInfoProbes[uuid] == nil,
                  let device = devices[uuid], device.isVisible,
                  shouldGATTConnectForInfo(device),
                  let peripheral = device.peripheral, peripheral.state == .disconnected else {
                continue  // stale, already active, resolved, or connected entry - skip
            }
            startGATTInfoConnect(peripheral)
        }
    }

    private enum GATTInfoOutcome {
        case success, noService, readError, failed, disconnected, timeout
    }

    private func finishGATTInfoConnect(_ peripheral: CBPeripheral, outcome: GATTInfoOutcome) {
        guard let probe = activeGATTInfoProbes.removeValue(forKey: peripheral.identifier) else { return }
        probe.invalidateTimers()

        let now = Date().timeIntervalSince1970
        var record = gattInfoState[peripheral.identifier] ?? GATTInfoRecord()
        switch outcome {
        case .success:
            record.resolved = true
        case .noService:
            record.backoffUntil = now + 900
        case .readError:
            record.backoffUntil = now + 300
        case .failed, .disconnected, .timeout:
            record.backoffUntil = now + 60
        }
        gattInfoState[peripheral.identifier] = record

        popNextGATTInfoConnect()
    }

    /// Cancel queued or active probes that only existed for menu scanning.
    private func cancelUnmonitoredGATTInfoProbes() {
        gattInfoConnectQueue.removeAll { uuid in
            guard let device = devices[uuid] else { return true }
            return !gattInfoScopeMatch(device)
        }
        let unmonitoredActive = activeGATTInfoProbes.values.filter { !$0.isScopedMonitored }
        for probe in unmonitoredActive {
            activeGATTInfoProbes.removeValue(forKey: probe.uuid)
            probe.invalidateTimers()
            if let peripheral = devices[probe.uuid]?.peripheral, !isMonitoring(uuid: probe.uuid) {
                centralMgr.cancelPeripheralConnection(peripheral)
            }
        }
        popNextGATTInfoConnect()
    }

    /// Clear queue/gate on shutdown paths (system sleep, scan teardown).
    func resetGATTInfoConnectState() {
        gattInfoConnectQueue.removeAll()
        let active = Array(activeGATTInfoProbes.values)
        activeGATTInfoProbes.removeAll()
        for probe in active {
            probe.invalidateTimers()
            if let peripheral = devices[probe.uuid]?.peripheral, !isMonitoring(uuid: probe.uuid) {
                centralMgr.cancelPeripheralConnection(peripheral)
            }
        }
    }

    private func hasConflictingModel(_ a: Device, _ b: Device) -> Bool {
        guard let ma = a.normalizedName(a.model), let mb = b.normalizedName(b.model) else { return false }
        return ma != mb
    }

    /// Resolve a paired MAC by Bluetooth name only if no other currently-visible
    /// device (or device with a different hardware model) already claims that MAC.
    /// Prevents two physical iPhones with the same name (e.g. "Mr.Kong Iphone")
    /// from collapsing onto one MAC and hiding the second phone.
    private func resolveUniquePairedMAC(for device: Device) -> String? {
        guard let rawName = device.rawBluetoothName,
              let candidateMAC = resolveMACForDeviceName(rawName) else { return nil }
        let normalized = canonicalMAC(candidateMAC)
        for (otherUUID, other) in devices where otherUUID != device.uuid {
            guard let otherMAC = other.macAddr, canonicalMAC(otherMAC) == normalized else { continue }
            if hasConflictingModel(device, other) {
                return nil
            }
            if other.isVisible {
                return nil
            }
        }
        return candidateMAC
    }

    @discardableResult
    private func handlePeripheralNameUpdate(_ peripheral: CBPeripheral, context: String) -> Bool {
        guard let device = devices[peripheral.identifier] else { return false }
        guard let pName = device.normalizedName(peripheral.name) else { return false }
        let previous = device.currentResolvedName()
        device.updateNameIfNeeded(pName)
        if device.macAddr == nil {
            device.macAddr = resolveUniquePairedMAC(for: device)
        }
        let updated = device.currentResolvedName()
        if updated != previous {
            device.logNameResolutionIfNeeded(context: context)
            DispatchQueue.main.async { [weak self] in self?.delegate?.updateDevice(device: device) }
        }
        return !device.isGenericAppleName(pName) && !device.looksLikeTemporaryBroadcastName(pName)
    }


    func connectMonitoredPeripheral(_ state: MonitoredDeviceState) {
        guard let p = state.peripheral else { return }
        guard !monitoringSuspended else { return }
        guard centralMgr.state == .poweredOn else { return }

        if p.state == .connected {
            p.delegate = self
            p.readRSSI()
            return
        }

        guard p.state == .disconnected else { return }
        bleDebugLog("Connecting \(state.uuid)")
        centralMgr.connect(p, options: nil)
        state.connectionTimer?.invalidate()
        state.connectionTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: false, block: { [weak self, weak state, weak p] _ in
            guard let self = self, let state = state, let p = p else { return }
            if p.state == .connecting {
                bleDebugLog("Connection timeout \(state.uuid)")
                self.centralMgr.cancelPeripheralConnection(p)
            }
        })
        if let timer = state.connectionTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func resetScanTimer(device: Device) {
        device.scanTimer?.invalidate()
        device.scanTimer = Timer.scheduledTimer(withTimeInterval: signalTimeout, repeats: false, block: { [weak self, weak device] _ in
            guard let self = self, let device = device else { return }
            device.isVisible = false
            DispatchQueue.main.async { [weak self] in self?.delegate?.removeDevice(device: device) }
            if let p = device.peripheral, !self.isMonitoring(uuid: device.uuid) {
                self.centralMgr.cancelPeripheralConnection(p)
            }
            if !self.isMonitoring(uuid: device.uuid) {
                self.devices.removeValue(forKey: device.uuid)
                self.gattInfoState.removeValue(forKey: device.uuid)
            }
        })
        if let timer = device.scanTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    //MARK:- CBCentralManagerDelegate start

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String : Any],
                        rssi RSSI: NSNumber)
    {
        let rssi = RSSI.intValue
        guard (-126..<0).contains(rssi) else { return }
        if let state = monitoredStates[peripheral.identifier], !monitoringSuspended {
            state.peripheral = peripheral
            updateMonitoredState(state, rssi: rssi)
            if !state.active && !passiveMode {
                connectMonitoredPeripheral(state)
            }
        }

        if (scanMode) {
            if let uuids = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
                for uuid in uuids {
                    if uuid == ExposureNotification {
                        //print("Device \(peripheral.identifier) Exposure Notification")
                        return
                    }
                }
            }
            if !isMonitoring(uuid: peripheral.identifier),
               devices[peripheral.identifier] == nil,
               isNonConnectableAppleFindMyAdvertisement(advertisementData, peripheralName: peripheral.name) {
                return
            }
            let dev = devices[peripheral.identifier]
            var device: Device!
            let shouldTrackDiscoveredDevice = rssi >= thresholdRSSI || isMonitoring(uuid: peripheral.identifier)
            if (dev == nil) {
                // Build minimal device to resolve its name from all available sources
                let probe = Device(uuid: peripheral.identifier)
                probe.peripheral = peripheral
                probe.manufacture = nil  // will be populated on connect
                probe.model = nil
                // Resolve MAC: prefer exact per-UUID LE DB lookup over name-based lookup
                var resolvedMAC: String?
                var macFromNameLookup = false
                if let info = getLEDeviceInfoFromUUID(peripheral.identifier.uuidString),
                   let dbMAC = info.macAddr {
                    resolvedMAC = dbMAC
                }
                if resolvedMAC == nil,
                   let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String,
                   let mac = resolveMACForDeviceName(advName.trimmingCharacters(in: .whitespaces)) {
                    resolvedMAC = mac
                    macFromNameLookup = true
                }
                if resolvedMAC == nil,
                   let pn = peripheral.name?.trimmingCharacters(in: .whitespaces), !pn.isEmpty,
                   let mac = resolveMACForDeviceName(pn) {
                    resolvedMAC = mac
                    macFromNameLookup = true
                }
                if resolvedMAC == nil {
                    macInheritLog(" BLE-discover: uuid=\(peripheral.identifier.uuidString) NO MAC resolved")
                } else {
                    macInheritLog(" BLE-discover: uuid=\(peripheral.identifier.uuidString) resolvedMAC=\(resolvedMAC!) fromName=\(macFromNameLookup) deviceCount=\(devices.count)")
                }
                var mergedViaMAC = false
                if let resolvedMAC = resolvedMAC, let matchedDevice = findKnownDeviceByMAC(newMAC: resolvedMAC, knownDevices: devices) {
                    // If old UUID is still visible and monitored:
                    // - When MAC came only from a Bluetooth name match (e.g. two physical iPhones
                    //   both named "Mr.Kong Iphone"), do NOT discard the new peripheral! Track it
                    //   without stealing matchedDevice's MAC so GATT 0x180A can identify its model.
                    // - When MAC came from an exact per-UUID DB entry, defer merge as before.
                    if isMonitoring(uuid: matchedDevice.uuid) && matchedDevice.isVisible {
                        if macFromNameLookup {
                            macInheritLog(" Name-MAC collision while monitored device is visible: keeping \(peripheral.identifier.uuidString) for model probe")
                        } else {
                            macInheritLog(" Merge-deferred(skip): old-uuid=\(matchedDevice.uuid.uuidString) still visible, new-uuid=\(peripheral.identifier.uuidString)")
                            bleDebugLog("MAC correlation deferred (old still visible): \(matchedDevice.uuid.uuidString) → \(peripheral.identifier.uuidString) — skipping")
                            mergedViaMAC = true
                        }
                    } else if matchedDevice.isVisible && macFromNameLookup {
                        // Another unmonitored visible device already owns this name-resolved MAC;
                        // keep both visible so distinct models with the same name don't overwrite each other.
                        macInheritLog(" Name-MAC collision with visible unmonitored device: keeping \(peripheral.identifier.uuidString)")
                    } else {
                        // Same physical device — merge: replace old entry with new UUID
                        device = Device(uuid: peripheral.identifier)
                        device.peripheral = peripheral
                        device.rssi = rssi
                        device.isVisible = true
                        device.macAddr = matchedDevice.macAddr ?? resolvedMAC
                        device.blName = matchedDevice.blName
                        device.ingestAdvertisementData(advertisementData)
                        bleDebugLog("MAC correlation: merged UUID \(matchedDevice.uuid.uuidString) → \(peripheral.identifier.uuidString)")
                        
                        // Remap monitoring if needed
                        let didRemap = remapMonitoredUUID(from: matchedDevice.uuid, to: peripheral.identifier, peripheral: peripheral)
                        
                        // Remove old UUID and add new via merge (preserves menu order)
                        devices.removeValue(forKey: matchedDevice.uuid)
                        devices[peripheral.identifier] = device
                        mergedViaMAC = true
                        if didRemap {
                            delegate?.replaceMonitoredDevice(oldUUID: matchedDevice.uuid, with: device)
                        } else {
                            let oldDevice = Device(uuid: matchedDevice.uuid)
                            oldDevice.blName = matchedDevice.blName
                            oldDevice.macAddr = matchedDevice.macAddr
                            DispatchQueue.main.async { [weak self] in
                                self?.delegate?.removeDevice(device: oldDevice)
                                self?.delegate?.newDevice(device: device)
                            }
                        }
                        
                        tryGATTConnectForInfo(peripheral)
                        device.logNameResolutionIfNeeded(context: "discover:merged")
                    }
                }
                if !mergedViaMAC, shouldTrackDiscoveredDevice {
                    device = Device(uuid: peripheral.identifier)
                    device.peripheral = peripheral
                    device.rssi = rssi
                    device.isVisible = true
                    device.ingestAdvertisementData(advertisementData)
                    
                    // IOBluetooth MAC resolution for paired devices (avoid stealing a visible device's MAC)
                    if device.macAddr == nil {
                        device.macAddr = resolveUniquePairedMAC(for: device)
                    }
                    
                    devices[peripheral.identifier] = device
                    tryGATTConnectForInfo(peripheral)
                    
                    // Post-hoc MAC correlation: check again now that device.macAddr is set
                    if let mac = device.macAddr,
                       let matched = findKnownDeviceByMAC(newMAC: mac, knownDevices: devices.filter { $0.key != peripheral.identifier }),
                       !hasConflictingModel(device, matched) {
                        // Defer if old UUID still visible and monitored (same logic as discover:merged)
                        if isMonitoring(uuid: matched.uuid) && matched.isVisible {
                            macInheritLog(" Late-correlation(new)-deferred: old-uuid=\(matched.uuid.uuidString) still visible")
                            bleDebugLog("Late correlation (new) deferred (old still visible): \(matched.uuid.uuidString)")
                            // Device is already cached in devices with MAC; suppress from menu.
                        } else {
                            macInheritLog(" Late-correlation(new): merging \(peripheral.identifier.uuidString) -> \(matched.uuid.uuidString)")
                            bleDebugLog("Late correlation: merging \(peripheral.identifier.uuidString) into \(matched.uuid.uuidString)")
                            let dr = remapMonitoredUUID(from: matched.uuid, to: peripheral.identifier, peripheral: peripheral)
                            devices.removeValue(forKey: matched.uuid)
                            DispatchQueue.main.async { [weak self] in
                                if dr { self?.delegate?.replaceMonitoredDevice(oldUUID: matched.uuid, with: device) }
                            }
                        }
                    } else {
                        DispatchQueue.main.async { [weak self] in self?.delegate?.newDevice(device: device) }
                    }
                    
                    device.logNameResolutionIfNeeded(context: "discover:new")
                }
            } else {
                device = dev!
                device.peripheral = peripheral
                device.rssi = rssi
                device.isVisible = true
                device.ingestAdvertisementData(advertisementData)
                // IOBluetooth MAC resolution for paired devices (avoid stealing a visible device's MAC)
                let hadMAC = device.macAddr != nil
                if device.macAddr == nil {
                    device.macAddr = resolveUniquePairedMAC(for: device)
                }
                // Check for remap opportunity on every RSSI update (not just first MAC resolution).
                // A monitored UUID may have become invisible since last update — remap to this
                // UUID if it broadcasts the same MAC and does not conflict on hardware model.
                var didLateCorrelate = false
                if let mac = device.macAddr,
                   let matched = findKnownDeviceByMAC(newMAC: mac, knownDevices: devices.filter { $0.key != peripheral.identifier }),
                   !hasConflictingModel(device, matched) {
                    if !isMonitoring(uuid: matched.uuid) || !matched.isVisible {
                        // Old UUID is either unmonitored or invisible → safe to merge + remap
                        macInheritLog(" Late-correlation(update): merging \(peripheral.identifier.uuidString) -> \(matched.uuid.uuidString)")
                        bleDebugLog("Late correlation (update): merging \(peripheral.identifier.uuidString) into \(matched.uuid.uuidString)")
                        let dr = remapMonitoredUUID(from: matched.uuid, to: peripheral.identifier, peripheral: peripheral)
                        devices.removeValue(forKey: matched.uuid)
                        didLateCorrelate = true
                        DispatchQueue.main.async { [weak self] in
                            if dr { self?.delegate?.replaceMonitoredDevice(oldUUID: matched.uuid, with: device) }
                            else { self?.delegate?.updateDevice(device: device) }
                        }
                    } else if !hadMAC {
                        macInheritLog(" Late-correlation(update)-deferred: old-uuid=\(matched.uuid.uuidString) still visible")
                        bleDebugLog("Late correlation (update) deferred (old still visible): \(matched.uuid.uuidString)")
                    }
                }
                if !didLateCorrelate {
                    device.logNameResolutionIfNeeded(context: "discover:update")
                    DispatchQueue.main.async { [weak self] in self?.delegate?.updateDevice(device: device) }
                }
            }
            if let device = device {
                tryGATTConnectForInfo(peripheral)
                resetScanTimer(device: device)
            }
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didConnect peripheral: CBPeripheral)
    {
        peripheral.delegate = self
        if handlePeripheralNameUpdate(peripheral, context: "connect:name"),
           let probe = activeGATTInfoProbes[peripheral.identifier] {
            probe.gotNameOrValue = true
        }
        if scanMode {
            peripheral.discoverServices([DeviceInformation])
        }
        if monitoringSuspended {
            centralMgr.cancelPeripheralConnection(peripheral)
            return
        }
        if let state = monitoredState(for: peripheral), !passiveMode {
            bleDebugLog("Connected \(state.uuid)")
            state.connectionTimer?.invalidate()
            state.connectionTimer = nil
            peripheral.readRSSI()
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?)
    {
        guard activeGATTInfoProbes[peripheral.identifier] != nil else { return }
        finishGATTInfoConnect(peripheral, outcome: .failed)
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?)
    {
        guard activeGATTInfoProbes[peripheral.identifier] != nil else { return }
        finishGATTInfoConnect(peripheral, outcome: .disconnected)
    }

    //MARK:CBCentralManagerDelegate end -
    
    //MARK:- CBPeripheralDelegate start

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard !monitoringSuspended else { return }
        guard let state = monitoredState(for: peripheral) else { return }
        let rssi = RSSI.intValue
        guard error == nil, (-126..<0).contains(rssi) else { return }
        updateMonitoredState(state, rssi: rssi)
        state.lastReadAt = Date().timeIntervalSince1970

        if state.activeModeTimer == nil && !passiveMode {
            bleDebugLog("Entering active mode for \(state.uuid)")
            state.activeModeTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true, block: { [weak self, weak state, weak peripheral] _ in
                guard let self = self, let state = state, let peripheral = peripheral else { return }
                if Date().timeIntervalSince1970 > state.lastReadAt + 10 {
                    bleDebugLog("Falling back to passive mode for \(state.uuid)")
                    self.centralMgr.cancelPeripheralConnection(peripheral)
                    state.activeModeTimer?.invalidate()
                    state.activeModeTimer = nil
                    self.scanForPeripherals()
                } else if peripheral.state == .connected {
                    peripheral.readRSSI()
                } else {
                    self.connectMonitoredPeripheral(state)
                }
            })
            if let timer = state.activeModeTimer {
                RunLoop.main.add(timer, forMode: .common)
            }
            // NOTE: A connected peripheral keeps its identifier, so UUID rotation only needs the scan again after the fallback above.
            if !needsScan {
                centralMgr.stopScan()
            }
        }
    }

    func peripheralDidUpdateName(_ peripheral: CBPeripheral) {
        let gotConcreteName = handlePeripheralNameUpdate(peripheral, context: "delegate:didUpdateName")
        guard let probe = activeGATTInfoProbes[peripheral.identifier] else { return }
        if gotConcreteName {
            probe.gotNameOrValue = true
            if probe.nameGraceTimer != nil {
                finishGATTInfoConnect(peripheral, outcome: .success)
                if !isMonitoring(uuid: peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverServices error: Error?) {
        let probe = activeGATTInfoProbes[peripheral.identifier]
        if error != nil {
            if probe != nil {
                finishGATTInfoConnect(peripheral, outcome: .readError)
                if !isMonitoring(uuid: peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
            return
        }
        guard let services = peripheral.services else {
            if probe != nil {
                finishGATTInfoConnect(peripheral, outcome: .noService)
                if !isMonitoring(uuid: peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
            return
        }
        var foundDeviceInformation = false
        for service in services where service.uuid == DeviceInformation {
            foundDeviceInformation = true
            peripheral.discoverCharacteristics([ManufacturerName, ModelName], for: service)
        }
        if !foundDeviceInformation, let probe = probe {
            if handlePeripheralNameUpdate(peripheral, context: "didDiscoverServices:name") || probe.gotNameOrValue {
                finishGATTInfoConnect(peripheral, outcome: .success)
                if !isMonitoring(uuid: peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
                return
            }
            // CoreBluetooth reads GAP Device Name (0x2A00) internally and reports it
            // via peripheralDidUpdateName(_:). Give it a brief grace window before disconnecting.
            if menuScanning && !isMonitoring(uuid: peripheral.identifier) {
                probe.nameGraceTimer?.invalidate()
                probe.nameGraceTimer = Timer.scheduledTimer(withTimeInterval: gattInfoNameGraceInterval, repeats: false, block: { [weak self] _ in
                    guard let self = self else { return }
                    guard let activeProbe = self.activeGATTInfoProbes[peripheral.identifier] else { return }
                    let gotName = self.handlePeripheralNameUpdate(peripheral, context: "grace:name") || activeProbe.gotNameOrValue
                    self.finishGATTInfoConnect(peripheral, outcome: gotName ? .success : .noService)
                    if !self.isMonitoring(uuid: peripheral.identifier) {
                        self.centralMgr.cancelPeripheralConnection(peripheral)
                    }
                })
                if let timer = probe.nameGraceTimer {
                    RunLoop.main.add(timer, forMode: .common)
                }
            } else {
                finishGATTInfoConnect(peripheral, outcome: .noService)
                if !isMonitoring(uuid: peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?)
    {
        let probe = activeGATTInfoProbes[peripheral.identifier]
        if error != nil {
            if probe != nil {
                finishGATTInfoConnect(peripheral, outcome: .readError)
                if !isMonitoring(uuid: peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
            return
        }
        guard let chars = service.characteristics else {
            if probe != nil {
                finishGATTInfoConnect(peripheral, outcome: .noService)
                if !isMonitoring(uuid: peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
            return
        }
        var infoChars = 0
        for chara in chars {
            if chara.uuid == ManufacturerName || chara.uuid == ModelName {
                infoChars += 1
                peripheral.readValue(for: chara)
            }
        }
        if let probe = probe {
            if infoChars == 0 {
                let gotName = handlePeripheralNameUpdate(peripheral, context: "didDiscoverChars:name") || probe.gotNameOrValue
                finishGATTInfoConnect(peripheral, outcome: gotName ? .success : .noService)
                if !isMonitoring(uuid: peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            } else {
                probe.readsPending = infoChars
            }
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?)
    {
        let isInfoChar = characteristic.uuid == ManufacturerName || characteristic.uuid == ModelName
        let probe = activeGATTInfoProbes[peripheral.identifier]
        if isInfoChar, let value = characteristic.value, let raw = String(data: value, encoding: .utf8),
           let device = devices[peripheral.identifier],
           let cleaned = device.normalizedName(raw) {
            if let probe = probe {
                probe.gotNameOrValue = true
            }
            if characteristic.uuid == ManufacturerName {
                device.manufacture = cleaned
                device.logNameResolutionIfNeeded(context: "characteristic:manufacturer")
                DispatchQueue.main.async { [weak self] in self?.delegate?.updateDevice(device: device) }
            }
            if characteristic.uuid == ModelName {
                device.model = cleaned
                if device.macAddr == nil {
                    device.macAddr = resolveUniquePairedMAC(for: device)
                }
                device.logNameResolutionIfNeeded(context: "characteristic:model")
                DispatchQueue.main.async { [weak self] in self?.delegate?.updateDevice(device: device) }
            }
        }

        if isInfoChar, let probe = probe, probe.readsPending > 0 {
            if error != nil {
                probe.readError = true
            }
            probe.readsPending -= 1
            if probe.readsPending == 0 {
                let outcome: GATTInfoOutcome = probe.gotNameOrValue ? .success
                    : (probe.readError ? .readError : .noService)
                finishGATTInfoConnect(peripheral, outcome: outcome)
                if !isMonitoring(uuid: peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
        } else if probe == nil, let device = devices[peripheral.identifier],
                  device.manufacture != nil, device.model != nil,
                  !isMonitoring(uuid: device.uuid) {
            // Info read through a non-gated connection - release it.
            centralMgr.cancelPeripheralConnection(peripheral)
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral,
                    didModifyServices invalidatedServices: [CBService])
    {
        peripheral.discoverServices([DeviceInformation])
    }
    //MARK:CBPeripheralDelegate end -

    override init() {
        super.init()
        centralMgr = CBCentralManager(delegate: self, queue: nil)
    }
}
