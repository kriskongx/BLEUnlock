import Cocoa
#if canImport(AppIntents)
import AppIntents

@available(macOS 13.0, *)
struct ContextProfileEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Context Profile")
    static var defaultQuery = ContextProfileEntityQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

@available(macOS 13.0, *)
struct ContextProfileEntityQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [ContextProfileEntity] {
        let all = await suggestedEntities()
        let set = Set(identifiers)
        return all.filter { set.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async -> [ContextProfileEntity] {
        var items = [ContextProfileEntity(id: "__default__", name: "Default")]
        if let app = NSApp.delegate as? AppDelegate {
            for profile in app.wifiProfiles() {
                items.append(ContextProfileEntity(id: profile.id.uuidString, name: profile.name))
            }
        }
        return items
    }
}

@available(macOS 13.0, *)
struct CustomScriptEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Custom Script")
    static var defaultQuery = CustomScriptEntityQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

@available(macOS 13.0, *)
struct CustomScriptEntityQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [CustomScriptEntity] {
        let all = await suggestedEntities()
        let set = Set(identifiers)
        return all.filter { set.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async -> [CustomScriptEntity] {
        guard let app = NSApp.delegate as? AppDelegate else { return [] }
        return app.customScripts().map { CustomScriptEntity(id: $0.id.uuidString, name: $0.displayLabel) }
    }
}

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
        return .result(dialog: "Lock requested.")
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
struct TogglePassiveModeShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Passive Scan Mode"
    static var description = IntentDescription("Enable, disable, or toggle BLEUnlock Passive Scan Mode.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Enable Passive Mode")
    var enabled: Bool?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = NSApp.delegate as? AppDelegate else {
            return .result(dialog: "BLEUnlock is not running.")
        }
        let target = enabled ?? !app.prefs.bool(forKey: "passiveMode")
        app.setPassiveModeValue(target)
        if target {
            return .result(dialog: "Passive Scan Mode enabled.")
        } else {
            return .result(dialog: "Passive Scan Mode disabled.")
        }
    }
}

@available(macOS 13.0, *)
struct SwitchContextProfileShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "Switch BLEUnlock Profile"
    static var description = IntentDescription("Activate a BLEUnlock context profile or restore default settings.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Profile")
    var profile: ContextProfileEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = NSApp.delegate as? AppDelegate else {
            return .result(dialog: "BLEUnlock is not running.")
        }
        guard let selected = profile, selected.id != "__default__" else {
            _ = app.activateManualWiFiProfile(id: nil)
            return .result(dialog: "Restored default BLEUnlock profile.")
        }
        if let targetID = UUID(uuidString: selected.id) {
            guard app.activateManualWiFiProfile(id: targetID) else {
                return .result(dialog: "BLEUnlock profile \(selected.name) not found.")
            }
        } else {
            app.activateManualWiFiProfile(name: selected.name)
        }
        return .result(dialog: "Switched BLEUnlock profile to \(selected.name).")
    }
}

@available(macOS 13.0, *)
struct RunCustomScriptShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "Run BLEUnlock Custom Script"
    static var description = IntentDescription("Run one of your configured BLEUnlock custom automation scripts.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Script")
    var script: CustomScriptEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = NSApp.delegate as? AppDelegate else {
            return .result(dialog: "BLEUnlock is not running.")
        }
        guard app.isCustomScriptEnabled() else {
            return .result(dialog: "Custom scripts are currently disabled in BLEUnlock.")
        }
        let scripts = app.customScripts()
        guard let match = scripts.first(where: { $0.id.uuidString == script.id })
                ?? scripts.first(where: { $0.displayLabel == script.name || $0.displayName == script.name }) else {
            return .result(dialog: "Script not found.")
        }
        guard match.enabled else {
            return .result(dialog: "Script \(match.displayLabel) is disabled.")
        }
        let ok = app.runCustomScript(item: match, eventLabel: "shortcut")
        if ok {
            return .result(dialog: "Triggered script \(match.displayLabel).")
        }
        return .result(dialog: "Failed to run script \(match.displayLabel).")
    }
}

@available(macOS 13.0, *)
struct BackupNowShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "Backup BLEUnlock Configuration"
    static var description = IntentDescription("Immediately sync BLEUnlock settings to your configured local/iCloud folder or WebDAV server.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = NSApp.delegate as? AppDelegate else {
            return .result(dialog: "BLEUnlock is not running.")
        }
        var ranLocal = false
        if !app.localSyncBackupFolderPath().isEmpty {
            app.backupToLocalSyncFolder(silent: true)
            ranLocal = true
        }
        let cfg = app.webDAVConfig()
        let hasWebDAV = !cfg.serverURL.isEmpty
        if hasWebDAV {
            let webdavError: Error? = await withCheckedContinuation { continuation in
                app.uploadBackupToWebDAV(config: cfg, passwordInput: "", passphraseInput: "") { result in
                    switch result {
                    case .success: continuation.resume(returning: nil)
                    case .failure(let err): continuation.resume(returning: err)
                    }
                }
            }
            if let webdavError {
                return .result(dialog: "WebDAV backup failed: \(webdavError.localizedDescription)")
            }
            if ranLocal {
                return .result(dialog: "Local and WebDAV backup completed.")
            }
            return .result(dialog: "WebDAV backup completed.")
        }
        if ranLocal {
            return .result(dialog: "Local sync backup completed.")
        }
        return .result(dialog: "No backup destination configured.")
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
            intent: TogglePassiveModeShortcutIntent(),
            phrases: ["Toggle passive mode in \(.applicationName)"],
            shortTitle: "Toggle Passive Mode",
            systemImageName: "eye.fill"
        )
        AppShortcut(
            intent: BackupNowShortcutIntent(),
            phrases: ["Backup \(.applicationName) settings"],
            shortTitle: "Backup Settings",
            systemImageName: "icloud.and.arrow.up.fill"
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
