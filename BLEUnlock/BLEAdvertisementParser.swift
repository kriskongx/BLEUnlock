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

func isPrintableBLEDisplayName(_ string: String) -> Bool {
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

func isPureAppleFindMyManufacturerData(_ data: Data) -> Bool {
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

func parseManufacturerData(_ data: Data) -> ParsedAdvertisementInfo {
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

