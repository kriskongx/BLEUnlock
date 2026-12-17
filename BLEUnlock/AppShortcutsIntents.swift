import Cocoa
#if canImport(AppIntents)
import AppIntents

@available(macOS 13.0, *)
struct LockMacShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "Lock Mac"
    static var description = IntentDescription("Immediately lock your Mac using BLEUnlock.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = NSApp.delegate as? AppDelegate else {
            return .result(dialog: "BLEUnlock is not running.")
        }
        app.lockNow()
        return .result(dialog: "Mac locked.")
    }
}

@available(macOS 13.0, *)
struct PauseAutoLockShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause or Resume Auto-Lock"
    static var description = IntentDescription("Pause BLEUnlock automatic locking for a number of minutes, or pass 0 to resume.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Minutes (0 to resume)", default: 30)
    var minutes: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = NSApp.delegate as? AppDelegate else {
            return .result(dialog: "BLEUnlock is not running.")
        }
        if minutes <= 0 {
            app.resumeAutoLock()
            return .result(dialog: "BLEUnlock auto-lock resumed.")
        } else {
            app.pauseAutoLock(duration: TimeInterval(minutes) * 60.0)
            return .result(dialog: "BLEUnlock auto-lock paused for \(minutes) minutes.")
        }
    }
}

@available(macOS 13.0, *)
struct SwitchContextProfileShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "Switch BLEUnlock Profile"
    static var description = IntentDescription("Activate a named BLEUnlock context profile, or leave blank to restore default thresholds.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Profile Name")
    var profileName: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = NSApp.delegate as? AppDelegate else {
            return .result(dialog: "BLEUnlock is not running.")
        }
        let trimmed = profileName?.trimmingCharacters(in: .whitespacesAndNewlines)
        app.activateManualWiFiProfile(name: (trimmed?.isEmpty == false) ? trimmed : nil)
        if let name = trimmed, !name.isEmpty {
            return .result(dialog: "Switched BLEUnlock profile to \(name).")
        }
        return .result(dialog: "Restored default BLEUnlock profile.")
    }
}

@available(macOS 13.0, *)
struct GetBLEUnlockStatusShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "Get BLEUnlock Status"
    static var description = IntentDescription("Returns BLEUnlock's current monitoring state, nearest device RSSI, and active profile.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let app = NSApp.delegate as? AppDelegate else {
            return .result(value: "not_running", dialog: "BLEUnlock is not running.")
        }
        let snapshot = app.buildExternalStatusSnapshot(includeExpensiveChecks: false)
        let nearestStr = snapshot.nearestEffectiveRSSI.map { "\($0) dBm" } ?? "N/A"
        let profilePart = snapshot.activeWiFiProfile.map { ", profile=\($0)" } ?? ""
        let summary = "state=\(snapshot.state), devices=\(snapshot.monitoredDevices.count), nearest=\(nearestStr)\(profilePart)"
        return .result(value: summary, dialog: "\(summary)")
    }
}

@available(macOS 13.0, *)
struct BLEUnlockAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LockMacShortcutIntent(),
            phrases: ["Lock Mac with \(.applicationName)"],
            shortTitle: "Lock Mac",
            systemImageName: "lock.fill"
        )
        AppShortcut(
            intent: PauseAutoLockShortcutIntent(),
            phrases: ["Pause auto-lock in \(.applicationName)"],
            shortTitle: "Pause Auto-Lock",
            systemImageName: "pause.circle.fill"
        )
        AppShortcut(
            intent: GetBLEUnlockStatusShortcutIntent(),
            phrases: ["Check \(.applicationName) status"],
            shortTitle: "Check Status",
            systemImageName: "antenna.radiowaves.left.and.right"
        )
    }
}
#endif
