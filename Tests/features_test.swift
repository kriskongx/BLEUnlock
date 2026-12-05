import Foundation
import Carbon.HIToolbox
import CoreBluetooth

@main
struct FeatureTests {
    static var checks = 0

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        guard condition() else {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }

    static func main() {
        // 1. KeyCombo display, encoding, and system-reserved conflict checks
        let combo = KeyCombo(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(optionKey | shiftKey | cmdKey))
        expect(combo.displayString == "⌥⇧⌘B", "Expected ⌥⇧⌘B, got \(combo.displayString)")
        expect(!combo.isLikelySystemReserved, "⌥⇧⌘B should not be flagged as system reserved")

        let encoded = try! JSONEncoder().encode(combo)
        let decoded = try! JSONDecoder().decode(KeyCombo.self, from: encoded)
        expect(decoded == combo, "KeyCombo Codable round-trip failed")

        let spotlight = KeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey))
        expect(spotlight.isLikelySystemReserved, "⌘Space should be flagged as system reserved")

        let screenshot = KeyCombo(keyCode: UInt32(kVK_ANSI_4), modifiers: UInt32(cmdKey | shiftKey))
        expect(screenshot.isLikelySystemReserved, "⇧⌘4 should be flagged as system reserved")

        let eventIDs = Set(HotKeyAction.allCases.map { $0.eventID })
        expect(eventIDs.count == HotKeyAction.allCases.count, "All HotKeyAction eventIDs must be unique")
        expect(HotKeyAction.from(eventID: HotKeyAction.togglePauseAutoLock.eventID) == .togglePauseAutoLock,
               "HotKeyAction.from(eventID:) must resolve togglePauseAutoLock")

        // 2. Modern Apple device model lookup
        expect(appleDeviceNames["iPhone17,2"] == "iPhone 16 Pro Max", "iPhone 16 Pro Max lookup")
        expect(appleDeviceNames["iPhone18,2"] == "iPhone 17 Pro Max", "iPhone 17 Pro Max lookup")
        expect(appleDeviceNames["iPhone19,3"] == "iPhone 18 Pro Max", "iPhone 18 Pro Max lookup")
        expect(appleDeviceNames["Watch6,6"] == "Apple Watch Series 7", "Apple Watch Series 7 lookup")

        // 3. Device naming & same-name model disambiguation
        let phoneA = Device(uuid: UUID())
        phoneA.blName = "Mr.Kong Iphone"
        phoneA.manufacture = "Apple Inc."
        phoneA.model = "iPhone14,2"
        expect(phoneA.displayPrimaryTitle() == "Mr.Kong Iphone", "Primary title should preserve user name")
        expect(phoneA.displayModelSubtitle() == "iPhone 13 Pro", "Subtitle should show hardware model")

        let phoneB = Device(uuid: UUID())
        phoneB.blName = "Mr.Kong Iphone"
        phoneB.manufacture = "Apple Inc."
        phoneB.model = "iPhone19,3"
        expect(phoneB.displayModelSubtitle() == "iPhone 18 Pro Max", "Second iPhone should show iPhone 18 Pro Max")

        let watchToken = Device(uuid: UUID())
        watchToken.blName = "83616DEN"
        watchToken.manufacture = "Apple Inc."
        watchToken.model = "Watch6,6"
        expect(watchToken.displayPrimaryTitle() == "Apple Watch Series 7",
               "Temporary broadcast token should fall back to friendly model name, got \(watchToken.displayPrimaryTitle())")

        // 4. RSSI calibration offset clamping
        let ble = BLE()
        let testUUID = UUID()
        ble.rssiOffsetProvider = { uuid in uuid == testUUID ? 10 : 0 }
        expect(ble.calibratedRSSI(-65, for: testUUID) == -55, "Positive +10 dBm offset should shift -65 to -55")
        expect(ble.calibratedRSSI(-5, for: testUUID) == -1, "Calibrated RSSI should clamp at -1 dBm")
        ble.rssiOffsetProvider = { _ in -20 }
        expect(ble.calibratedRSSI(-115, for: testUUID) == -126, "Calibrated RSSI should clamp at -126 dBm")
        expect(ble.calibratedRSSI(0, for: testUUID) == 0, "Invalid RSSI 0 must remain unchanged")

        print("Passed \(checks) feature, naming, hotkey, and calibration checks")
    }
}
