import Cocoa
import CoreGraphics
import CoreLocation
import CoreWLAN
import IOKit.pwr_mgt
import ServiceManagement
import UserNotifications
import IOBluetooth

func t(_ key: String) -> String {
    return NSLocalizedString(key, comment: "")
}

private let currentAppBundleIdentifier = "com.github.Skyearn.BLEUnlock"
private let legacyMainBundleIdentifiers = ["jp.sone.BLEUnlock"]
private let lockNotificationID = "com.github.Skyearn.BLEUnlock.lock"
private let updateNotificationID = "com.github.Skyearn.BLEUnlock.update"
private let notificationKindKey = "kind"
private let launcherBundleIDSuffix = ".Launcher"
private let unlockLogicMenuItemKind = "unlockLogic"
private let lockLogicMenuItemKind = "lockLogic"
private let unlockRSSIMenuItemKind = "unlockRSSI"
private let lockRSSIMenuItemKind = "lockRSSI"
private let signalLossLockDisabledTag = -1
private let pauseNowPlayingNoticeShownKey = "pauseNowPlayingNoticeShown"
let autoCheckUpdatesKey = "autoCheckUpdates"
private let legacyBundleIDMigrationKey = "legacyBundleIDMigrationComplete"
let deviceAliasesKey = "deviceAliases"
let deviceCachedNamesKey = "deviceCachedNames"
let deviceRSSIOffsetsKey = "deviceRSSIOffsets"
let deviceRolesKey = "deviceRoles"
let trustedWiFiSSIDsKey = "trustedWiFiSSIDs"
let preventLockDuringPresentationKey = "preventLockDuringPresentation"
let ignoredAssertionProcessesKey = "ignoredAssertionProcesses"
let preventLockDuringCallKey = "preventLockDuringCall"
let autoLockScheduleKey = "autoLockSchedule"
let showPreLockCountdownKey = "showPreLockCountdown"
let preLockCountdownSecondsKey = "preLockCountdownSeconds"
let preLockSnoozeSecondsKey = "preLockSnoozeSeconds"
let manualLockGraceSecondsKey = "manualLockGraceSeconds"
let muteAudioOnLockKey = "muteAudioOnLock"
let customScriptEnabledKey = "customScriptEnabled"
let customScriptPathKey = "customScriptPath"
let customScriptsKey = "customScripts"
let eventNotificationsEnabledKey = "eventNotificationsEnabled"
let eventNotificationChannelsKey = "eventNotificationChannels"
let showRSSIInMenuBarKey = "showRSSIInMenuBar"
let menuBarDisplayStyleKey = "menuBarDisplayStyle"
let defaultPausePresetKey = "defaultPausePreset"
let topQuickActionsKey = "topQuickActions"
let webDAVConfigKey = "webDAVConfig"
let notifyOnScriptFailureKey = "notifyOnScriptFailure"
let notificationQuietHoursKey = "notificationQuietHours"
let notificationTemplateKey = "notificationTemplate"
let intrudedOnlyWhenAwayKey = "intrudedOnlyWhenAway"
let wifiProfilesKey = "wifiProfiles"
let baseProfileSnapshotKey = "baseProfileSnapshot"
let appLockGuardRulesKey = "appLockGuardRules"
let intruderSnapshotEnabledKey = "intruderSnapshotEnabled"
let intruderSnapshotSendToNotificationsKey = "intruderSnapshotSendToNotifications"
let powerUnplugAlertEnabledKey = "powerUnplugAlertEnabled"
let externalStatusExportEnabledKey = "externalStatusExportEnabled"
let adaptiveUnlockFallbackKey = "adaptiveUnlockFallback"
let adaptiveWatchFallbackSecondsKey = "adaptiveWatchFallbackSeconds"

enum QuickActionItem: String, CaseIterable, Identifiable, Codable {
    case lockNow = "lock"
    case pauseAutoLock = "pause"
    case behavior = "behavior"
    case shortcuts = "shortcuts"
    case logs = "logs"
    case settings = "prefs"
    case about = "about"
    case quit = "quit"

    var id: String { rawValue }

    static let defaultOrder: [QuickActionItem] = [
        .lockNow, .pauseAutoLock, .behavior, .shortcuts, .logs, .settings, .about, .quit
    ]

    var defaultSymbol: String {
        switch self {
        case .lockNow: return "lock.fill"
        case .pauseAutoLock: return "pause.circle"
        case .behavior: return "bolt.fill"
        case .shortcuts: return "command"
        case .logs: return "doc.text.magnifyingglass"
        case .settings: return "gearshape"
        case .about: return "info.circle"
        case .quit: return "power"
        }
    }

    var title: String {
        switch self {
        case .lockNow: return t("lock_now")
        case .pauseAutoLock: return t("ui_pause_autolock_menu")
        case .behavior: return t("ui_tab_behavior")
        case .shortcuts: return t("ui_tab_shortcuts")
        case .logs: return t("ui_view_logs")
        case .settings: return t("ui_preferences_plain")
        case .about: return t("about")
        case .quit: return t("quit")
        }
    }
}

struct QuickActionConfig: Codable, Equatable, Identifiable {
    let item: QuickActionItem
    var enabled: Bool

    var id: String { item.rawValue }

    static var defaultConfigs: [QuickActionConfig] {
        QuickActionItem.defaultOrder.map { QuickActionConfig(item: $0, enabled: true) }
    }

    static func normalized(_ list: [QuickActionConfig]) -> [QuickActionConfig] {
        var result: [QuickActionConfig] = []
        var seen = Set<QuickActionItem>()
        for entry in list {
            if !seen.contains(entry.item) {
                seen.insert(entry.item)
                result.append(entry)
            }
        }
        for item in QuickActionItem.defaultOrder where !seen.contains(item) {
            result.append(QuickActionConfig(item: item, enabled: true))
        }
        return result
    }
}

enum MenuBarDisplayStyle: String, CaseIterable, Identifiable {
    case iconOnly = "iconOnly"
    case iconAndBars = "iconAndBars"
    case compactStacked = "compactStacked"
    case iconAndNumber = "iconAndNumber"

    var id: String { rawValue }
}

enum PausePreset: Int, CaseIterable, Identifiable {
    case minutes15 = 15
    case minutes30 = 30
    case minutes60 = 60
    case indefinite = 0

    var id: Int { rawValue }

    var durationSeconds: TimeInterval? {
        rawValue > 0 ? TimeInterval(rawValue * 60) : nil
    }
}

struct CustomScriptItem: Codable, Identifiable, Equatable {
    var id: UUID
    var path: String
    var enabled: Bool
    var triggers: Set<ScriptTriggerEvent>
    var arguments: String
    var useLoginShell: Bool
    var timeoutSeconds: Int
    var cooldownSeconds: Int
    var customEnv: String

    init(
        id: UUID = UUID(),
        path: String,
        enabled: Bool = true,
        triggers: Set<ScriptTriggerEvent> = ScriptTriggerEvent.allSet,
        arguments: String = "",
        useLoginShell: Bool = false,
        timeoutSeconds: Int = 120,
        cooldownSeconds: Int = 0,
        customEnv: String = ""
    ) {
        self.id = id
        self.path = path
        self.enabled = enabled
        self.triggers = triggers
        self.arguments = arguments
        self.useLoginShell = useLoginShell
        self.timeoutSeconds = timeoutSeconds
        self.cooldownSeconds = cooldownSeconds
        self.customEnv = customEnv
    }

    enum CodingKeys: String, CodingKey {
        case id, path, enabled, triggers, arguments
        case useLoginShell, timeoutSeconds, cooldownSeconds, customEnv
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        path = try c.decode(String.self, forKey: .path)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        triggers = try c.decodeIfPresent(Set<ScriptTriggerEvent>.self, forKey: .triggers) ?? ScriptTriggerEvent.allSet
        arguments = try c.decodeIfPresent(String.self, forKey: .arguments) ?? ""
        useLoginShell = try c.decodeIfPresent(Bool.self, forKey: .useLoginShell) ?? false
        timeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? 120
        cooldownSeconds = try c.decodeIfPresent(Int.self, forKey: .cooldownSeconds) ?? 0
        customEnv = try c.decodeIfPresent(String.self, forKey: .customEnv) ?? ""
    }

    var displayName: String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).lastPathComponent
    }
}

enum AppLogCategory: String, CaseIterable, Identifiable {
    case lock = "lock"
    case bluetooth = "bluetooth"
    case hotkey = "hotkey"
    case system = "system"

    var id: String { rawValue }
}

struct AppLogEntry: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let category: AppLogCategory
    let message: String
}

final class AppLogger {
    static let shared = AppLogger()
    static let didAppendNotification = Notification.Name("BLEUnlockAppLoggerDidAppend")

    private let lock = NSLock()
    private var entries: [AppLogEntry] = []
    private let maxEntries = 400
    private var lastDedupMessage: String? = nil
    private var lastDedupUptime: TimeInterval = 0

    func log(_ category: AppLogCategory, _ message: String, dedupWindow: TimeInterval = 0) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if dedupWindow > 0, lastDedupMessage == message, now - lastDedupUptime < dedupWindow {
            lock.unlock()
            return
        }
        lastDedupMessage = message
        lastDedupUptime = now
        let entry = AppLogEntry(date: Date(), category: category, message: message)
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        lock.unlock()

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didAppendNotification, object: nil)
        }
    }

    func snapshot() -> [AppLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        lastDedupMessage = nil
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didAppendNotification, object: nil)
        }
    }
}

struct DeviceLockDiagnostic: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int?
    let offset: Int
    let role: DeviceRole
    let presence: Bool
    let weakSeconds: Double?
    let sampleAge: Double?
    let isWeakEnough: Bool
    let statusText: String
    let samples: [RSSISamplePoint]
}

struct LockDiagnosticSnapshot: Equatable {
    let summary: String
    let isBlocked: Bool
    let blockedAssertionProcess: String?
    let lockEnabled: Bool
    let lockRSSI: Int
    let unlockRSSI: Int
    let lockLogicText: String
    let awayDelay: Int
    let shouldLockFlag: Bool
    let timerRunning: Bool
    let idleSeconds: Int
    let devices: [DeviceLockDiagnostic]
}

private enum AppNotificationKind: String {
    case lock
    case update
}

enum ManagedMediaApp: String, CaseIterable, Hashable {
    case music
    case quickTimePlayer
    case spotify
    case safari

    var bundleIdentifier: String {
        switch self {
        case .music:
            return "com.apple.Music"
        case .quickTimePlayer:
            return "com.apple.QuickTimePlayerX"
        case .spotify:
            return "com.spotify.client"
        case .safari:
            return "com.apple.Safari"
        }
    }

    var displayName: String {
        switch self {
        case .music:
            return "Music"
        case .quickTimePlayer:
            return "QuickTime Player"
        case .spotify:
            return "Spotify"
        case .safari:
            return "Safari"
        }
    }
}

private func requestNotificationAuthorization() {
    if #available(macOS 10.14, *) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error = error {
                bleDebugLog("Notification authorization failed: \(error.localizedDescription)")
                return
            }
            bleDebugLog("Notification authorization granted: \(granted)")
        }
    }
}

private func removeDeliveredNotification(identifier: String) {
    if #available(macOS 10.14, *) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    } else if let appDelegate = NSApp.delegate as? AppDelegate, let notification = appDelegate.userNotification {
        NSUserNotificationCenter.default.removeDeliveredNotification(notification)
        appDelegate.userNotification = nil
    }
}

private func enqueueNotification(identifier: String,
                                 kind: AppNotificationKind,
                                 title: String,
                                 subtitle: String? = nil,
                                 informativeText: String? = nil,
                                 after delay: TimeInterval? = nil,
                                 sound: Bool = true)
{
    if #available(macOS 10.14, *) {
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle = subtitle {
            content.subtitle = subtitle
        }
        if let informativeText = informativeText {
            content.body = informativeText
        }
        if sound {
            content.sound = .default
        }
        content.userInfo = [notificationKindKey: kind.rawValue]

        let trigger = delay.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                bleDebugLog("Failed to schedule notification \(identifier): \(error.localizedDescription)")
            }
        }
    } else {
        let notification = NSUserNotification()
        notification.title = title
        notification.subtitle = subtitle
        notification.informativeText = informativeText
        if sound {
            notification.soundName = NSUserNotificationDefaultSoundName
        }
        if let delay = delay {
            notification.deliveryDate = Date().addingTimeInterval(delay)
        }
        NSUserNotificationCenter.default.deliver(notification)
        if kind == .lock, let appDelegate = NSApp.delegate as? AppDelegate {
            appDelegate.userNotification = notification
        }
    }
}

func notifyUpdateAvailable() {
    if #available(macOS 10.14, *) {
        enqueueNotification(identifier: updateNotificationID,
                            kind: .update,
                            title: "BLEUnlock",
                            subtitle: t("notification_update_available"),
                            sound: false)
    } else {
        let notification = NSUserNotification()
        notification.title = "BLEUnlock"
        notification.subtitle = t("notification_update_available")
        NSUserNotificationCenter.default.deliver(notification)
    }
}

@NSApplicationMain
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation, NSUserNotificationCenterDelegate, UNUserNotificationCenterDelegate, BLEDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let ble = BLE()
    let mainMenu = NSMenu()
    var deviceMenu = NSMenu()
    let unlockSettingsMenu = NSMenu()
    let lockSettingsMenu = NSMenu()
    let wakeSettingsMenu = NSMenu()
    let timeoutMenu = NSMenu()
    let lockDelayMenu = NSMenu()
    let updateMenu = NSMenu()
    var updateMenuItem: NSMenuItem?
    var checkForUpdatesMenuItem: NSMenuItem?
    var automaticUpdateChecksMenuItem: NSMenuItem?
    var deviceDict: [UUID: NSMenuItem] = [:]
    var deviceInsertionOrder: [UUID] = []
struct DeviceMenuItemView {
    let checkbox: NSButton
    let label: NSTextField
}

    var deviceCheckboxDict: [UUID: DeviceMenuItemView] = [:]
    var monitorMenuItem : NSMenuItem?
    var lockNowMenuItem: NSMenuItem?
    var deviceMenuItem: NSMenuItem?
    var wakeOnProximityMenuItem: NSMenuItem?
    var wakeWithoutUnlockingMenuItem: NSMenuItem?
    var triggerWatchUnlockMenuItem: NSMenuItem?
    var setPasswordMenuItem: NSMenuItem?
    /// Apple Control Center popover + native Settings window controller (macOS 12+).
    var modernUI: AnyObject?
    let hotKeyManager = HotKeyManager()
    private var editKeyMonitor: Any?
    /// Serial queue for ServiceManagement XPC calls to avoid concurrent smd requests.
    let smdQueue = DispatchQueue(label: "com.github.Skyearn.BLEUnlock.smd")
    let prefs = UserDefaults.standard
    var displaySleep = false
    var systemSleep = false
    var connected = false
    var userNotification: NSUserNotification?
    var userNotificationID: String?
    var pausedMediaApps: Set<ManagedMediaApp> = []
    let pausedMediaAppsLock = NSLock()
    var aboutBox: AboutBox? = nil
    var manualLock = false
    var unlockedAt = 0.0
    var inScreensaver = false
    var lastRSSI: Int? = nil
    var pendingUnlockDevice: UUID?
    var pendingUnlockDeviceRSSI: Int?
    var pendingLockDevice: UUID?
    var pendingLockDeviceRSSI: Int?
    var mainMenuIsOpen = false
    var deviceMenuIsOpen = false
    var deviceMenuNeedsRefresh = false
    var deviceMenuShowDetails = false
    var flagsEventMonitor: Any?
    var deviceMaxTitleWidth: [UUID: CGFloat] = [:]
    var automationPermissionPromptedApps: Set<ManagedMediaApp> = []
    let mediaControlQueue = DispatchQueue(label: "com.github.Skyearn.BLEUnlock.media-control", qos: .userInitiated)
    var systemWakeTimer: Timer?
    var wakeUnlockTimer: Timer?
    var postUnlockRetryTimer: Timer?
    var watchFallbackTimer: Timer?
    var permissionRecoveryTimer: Timer?
    var automaticLockTimer: Timer?
    var lastWakeAt = 0.0
    var lastDisplayWakeRequestAt = 0.0
    var lastSystemSleepStartedAt = 0.0
    var lastScreensaverStartedAt = 0.0
    let minimumWakeRequestInterval = 15.0
    let conservativeWakeSleepThreshold = 60.0
    let conservativeWakeUnlockDelay = 1.5
    let screensaverEscapeRetryDelay = 0.35
    let wakeUnlockRetryDelay = 0.5
    let wakeUnlockMaxRetries = 8
    let watchUnlockMaxAttempts = 3
    let watchUnlockRetryDelay = 1.0
    let watchUnlockSessionWindow = 10.0
    var watchUnlockAttempts = 0
    var lastWatchUnlockTriggerAt = 0.0
    var watchUnlockSessionStartedAt = 0.0
    var watchFallbackTriggeredForSession = false
    // Enhanced features state
    var autoLockPaused = false
    var autoLockPauseUntil: Date? = nil
    var autoLockPauseTimer: Timer? = nil
    var preLockSnoozeUntil: TimeInterval = 0
    var manualLockGraceUntil: TimeInterval = 0
    var preLockCountdownActive = false
    var didMuteAudioOnLock = false
    var activityHistory: [ActivityEvent] = []
    private let maxActivityHistoryCount = 100
    var scriptExecutionHistory: [ScriptExecutionRecord] = []
    let maxScriptHistoryCount = 60
    var notificationDeliveryHistory: [NotificationDeliveryRecord] = []
    let maxNotificationHistoryCount = 50
    var runningScriptProcesses: [UUID: Process] = [:]
    var runningScriptTimeouts: [UUID: DispatchWorkItem] = [:]
    var scriptTimedOutIDs: Set<UUID> = []
    var scriptManuallyStoppedIDs: Set<UUID> = []
    var scriptLastTriggerUptime: [UUID: TimeInterval] = [:]
    let historyIOQueue = DispatchQueue(label: "com.github.Skyearn.BLEUnlock.history-io", qos: .utility)
    let rssiHistory = RSSIHistoryStore(windowSeconds: 60.0, maxSamplesPerDevice: 120)
    var notificationLastStatuses: [UUID: (ok: Bool, message: String)] = [:]
    var deviceAliasesCache: [String: String]? = nil
    var deviceCachedNamesCache: [String: String]? = nil
    var deviceRSSIOffsetsCache: [String: Int]? = nil
    var deviceRolesCache: [String: String]? = nil
    var ignoredAssertionProcessesCache: [String]? = nil
    var autoLockScheduleCache: AutoLockSchedule? = nil
    var trustedWiFiCache: [String]? = nil
    var customScriptsCache: [CustomScriptItem]? = nil
    var eventNotificationChannelsCache: [EventNotificationChannel]? = nil
    var notificationQuietHoursCache: NotificationQuietHours? = nil
    var notificationTemplateCache: NotificationTemplateConfig? = nil
    var wifiProfilesCache: [WiFiProfile]? = nil
    var activeWiFiProfileID: UUID? = nil
    var activeWiFiProfileName: String? = nil
    var activeWiFiProfileSnapshot: WiFiProfile? = nil
    var manualProfileOverrideID: UUID? = nil
    var suppressedAutoProfileSSID: String? = nil
    var autoLockPausedByWiFiProfile = false
    var wifiProfileTimer: Timer? = nil

    static let notificationTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df
    }()
    private static let csvExportDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()
    static let iso8601Formatter = ISO8601DateFormatter()
    var webDAVAutoBackupWorkItem: DispatchWorkItem? = nil
    var suppressAutoBackupScheduling = false
    var quickActionsCache: [QuickActionConfig]? = nil
    var wifiLocationManager: CLLocationManager? = nil
    var appLockGuardRulesCache: [AppLockGuardRule]? = nil
    var activeCameraCapturer: IntruderCameraCapturer? = nil
    var powerSourceMonitor: PowerSourceMonitor? = nil
    var lastKnownACPowerState: Bool? = nil
    var lastExternalStatusExportUptime: TimeInterval = 0
    var lastExpensiveStatusCheckUptime: TimeInterval = 0
    var lastExportedExternalStatus: ExternalStatusSnapshot? = nil
    var intruderSnapshotCountCache: Int? = nil

    // MARK: - Top Quick Actions Customization

    func loadQuickActions() -> [QuickActionConfig] {
        if let cached = quickActionsCache { return cached }
        if let data = prefs.data(forKey: topQuickActionsKey),
           let decoded = try? JSONDecoder().decode([QuickActionConfig].self, from: data) {
            let normalized = QuickActionConfig.normalized(decoded)
            quickActionsCache = normalized
            return normalized
        }
        let defaults = QuickActionConfig.defaultConfigs
        quickActionsCache = defaults
        return defaults
    }

    func saveQuickActions(_ configs: [QuickActionConfig]) {
        let normalized = QuickActionConfig.normalized(configs)
        quickActionsCache = normalized
        if let data = try? JSONEncoder().encode(normalized) {
            prefs.set(data, forKey: topQuickActionsKey)
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setQuickActionEnabled(_ item: QuickActionItem, enabled: Bool) {
        var list = loadQuickActions()
        if let idx = list.firstIndex(where: { $0.item == item }) {
            list[idx].enabled = enabled
            saveQuickActions(list)
        }
    }

    func moveQuickAction(from sourceIndex: Int, to destinationIndex: Int) {
        var list = loadQuickActions()
        guard sourceIndex >= 0, sourceIndex < list.count,
              destinationIndex >= 0, destinationIndex < list.count,
              sourceIndex != destinationIndex else {
            return
        }
        let moved = list.remove(at: sourceIndex)
        list.insert(moved, at: destinationIndex)
        saveQuickActions(list)
    }

    func resetQuickActions() {
        saveQuickActions(QuickActionConfig.defaultConfigs)
    }

    // MARK: - Device Customization (Custom Alias & RSSI Offset)

    func deviceCustomizationKey(for uuid: UUID) -> String {
        if let mac = ble.devices[uuid]?.macAddr, !mac.isEmpty {
            return canonicalMAC(mac)
        }
        return uuid.uuidString
    }

    func loadDeviceAliases() -> [String: String] {
        if let cached = deviceAliasesCache { return cached }
        let loaded = prefs.dictionary(forKey: deviceAliasesKey) as? [String: String] ?? [:]
        deviceAliasesCache = loaded
        return loaded
    }

    func loadDeviceRSSIOffsets() -> [String: Int] {
        if let cached = deviceRSSIOffsetsCache { return cached }
        let raw = prefs.dictionary(forKey: deviceRSSIOffsetsKey) ?? [:]
        var loaded: [String: Int] = [:]
        for (k, v) in raw {
            if let intVal = v as? Int {
                loaded[k] = max(-20, min(20, intVal))
            }
        }
        deviceRSSIOffsetsCache = loaded
        return loaded
    }

    func deviceAlias(for uuid: UUID) -> String? {
        let aliases = loadDeviceAliases()
        if let mac = ble.devices[uuid]?.macAddr, !mac.isEmpty,
           let val = aliases[canonicalMAC(mac)], !val.isEmpty {
            return val
        }
        if let val = aliases[uuid.uuidString], !val.isEmpty {
            return val
        }
        return nil
    }

    func setDeviceAlias(_ alias: String?, for uuid: UUID) {
        var aliases = loadDeviceAliases()
        let key = deviceCustomizationKey(for: uuid)
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            aliases.removeValue(forKey: key)
            aliases.removeValue(forKey: uuid.uuidString)
        } else {
            aliases[key] = trimmed
            if key != uuid.uuidString {
                aliases.removeValue(forKey: uuid.uuidString)
            }
        }
        deviceAliasesCache = aliases
        prefs.set(aliases, forKey: deviceAliasesKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func deviceRSSIOffset(for uuid: UUID) -> Int {
        let offsets = loadDeviceRSSIOffsets()
        if let mac = ble.devices[uuid]?.macAddr, !mac.isEmpty,
           let val = offsets[canonicalMAC(mac)] {
            return val
        }
        return offsets[uuid.uuidString] ?? 0
    }

    func setDeviceRSSIOffset(_ offset: Int, for uuid: UUID) {
        var offsets = loadDeviceRSSIOffsets()
        let key = deviceCustomizationKey(for: uuid)
        let clamped = max(-20, min(20, offset))
        if clamped == 0 {
            offsets.removeValue(forKey: key)
            offsets.removeValue(forKey: uuid.uuidString)
        } else {
            offsets[key] = clamped
            if key != uuid.uuidString {
                offsets.removeValue(forKey: uuid.uuidString)
            }
        }
        deviceRSSIOffsetsCache = offsets
        prefs.set(offsets, forKey: deviceRSSIOffsetsKey)
        AppLogger.shared.log(.bluetooth, "更新设备信号偏移：\(effectiveDisplayTitle(for: uuid)) (\(String(format: "%+d", clamped)) dBm)")
        ble.recheckProximityAfterThresholdChange()
        updateStatusBarAppearance()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    private func loadCachedDeviceNames() -> [String: String] {
        if let cached = deviceCachedNamesCache { return cached }
        let loaded = prefs.dictionary(forKey: deviceCachedNamesKey) as? [String: String] ?? [:]
        deviceCachedNamesCache = loaded
        return loaded
    }

    func isRawIdentifierName(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if UUID(uuidString: trimmed) != nil { return true }
        let macParts = trimmed.split(whereSeparator: { $0 == ":" || $0 == "-" })
        if macParts.count == 6 && macParts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) }) {
            return true
        }
        let ellipsisParts = trimmed.split(separator: "…")
        if ellipsisParts.count == 2 &&
           ellipsisParts[0].count >= 4 && ellipsisParts[1].count >= 4 &&
           ellipsisParts.allSatisfy({ $0.allSatisfy(\.isHexDigit) }) {
            return true
        }
        return false
    }

    private func resolvedCanonicalMAC(for uuid: UUID) -> String? {
        if let mac = ble.devices[uuid]?.macAddr, !mac.isEmpty {
            return canonicalMAC(mac)
        }
        if let mac = getLEDeviceInfoFromUUID(uuid.uuidString)?.macAddr, !mac.isEmpty {
            return canonicalMAC(mac)
        }
        if let dict = prefs.dictionary(forKey: "deviceMACs") as? [String: String],
           let match = dict.first(where: { $0.value.caseInsensitiveCompare(uuid.uuidString) == .orderedSame }) {
            return canonicalMAC(match.key)
        }
        return nil
    }

    func rememberFriendlyDeviceName(for device: Device) {
        let title = device.displayPrimaryTitle()
        guard !isRawIdentifierName(title) else { return }
        let key: String
        if let mac = device.macAddr, !mac.isEmpty {
            key = canonicalMAC(mac)
        } else if let mac = resolvedCanonicalMAC(for: device.uuid) {
            key = mac
        } else {
            return
        }
        var cached = loadCachedDeviceNames()
        if cached[key] != title {
            cached[key] = title
            deviceCachedNamesCache = cached
            prefs.set(cached, forKey: deviceCachedNamesKey)
        }
    }

    func cachedFriendlyName(for uuid: UUID) -> String? {
        guard let mac = resolvedCanonicalMAC(for: uuid) else { return nil }
        return loadCachedDeviceNames()[mac]
    }

    func effectiveDisplayTitle(for uuid: UUID) -> String {
        if let alias = deviceAlias(for: uuid) {
            return alias
        }
        if let device = ble.devices[uuid] {
            let liveTitle = device.displayPrimaryTitle()
            if !isRawIdentifierName(liveTitle) {
                rememberFriendlyDeviceName(for: device)
                return liveTitle
            }
            if let cached = cachedFriendlyName(for: uuid) {
                return cached
            }
            return liveTitle
        }
        if let cached = cachedFriendlyName(for: uuid) {
            return cached
        }
        return monitoredDeviceTitle(uuid: uuid)
    }

    // MARK: - Per-Device Role (Both / Unlock Only / Lock Only)

    func loadDeviceRoles() -> [String: String] {
        if let cached = deviceRolesCache { return cached }
        let loaded = prefs.dictionary(forKey: deviceRolesKey) as? [String: String] ?? [:]
        deviceRolesCache = loaded
        return loaded
    }

    func deviceRole(for uuid: UUID) -> DeviceRole {
        let roles = loadDeviceRoles()
        if let mac = resolvedCanonicalMAC(for: uuid),
           let raw = roles[mac],
           let role = DeviceRole(rawValue: raw) {
            return role
        }
        if let raw = roles[uuid.uuidString],
           let role = DeviceRole(rawValue: raw) {
            return role
        }
        return .both
    }

    func setDeviceRole(_ role: DeviceRole, for uuid: UUID) {
        var roles = loadDeviceRoles()
        let key = deviceCustomizationKey(for: uuid)
        if role == .both {
            roles.removeValue(forKey: key)
            roles.removeValue(forKey: uuid.uuidString)
        } else {
            roles[key] = role.rawValue
            if key != uuid.uuidString {
                roles.removeValue(forKey: uuid.uuidString)
            }
        }
        deviceRolesCache = roles
        prefs.set(roles, forKey: deviceRolesKey)
        AppLogger.shared.log(.bluetooth, "更新设备角色：\(effectiveDisplayTitle(for: uuid)) -> \(role.rawValue)")
        ble.recheckProximityAfterThresholdChange()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    // MARK: - Activity History (Persisted Ring Buffer)

    func appSupportDirectoryURL() -> URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSupport.appendingPathComponent("BLEUnlock", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func activityHistoryFileURL() -> URL? {
        appSupportDirectoryURL()?.appendingPathComponent("activity_history.json")
    }

    func loadPersistedActivityHistory() {
        guard let url = activityHistoryFileURL(),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([ActivityEvent].self, from: data) else {
            return
        }
        activityHistory = Array(decoded.prefix(maxActivityHistoryCount))
    }

    private func persistActivityHistory() {
        let snapshot = activityHistory
        guard let url = activityHistoryFileURL() else { return }
        historyIOQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func recordActivity(_ kind: ActivityEventKind, device: UUID? = nil, rssi: Int? = nil, detail: String? = nil) {
        let deviceName = device.map { effectiveDisplayTitle(for: $0) }
        let event = ActivityEvent(date: Date(), kind: kind, deviceName: deviceName, rssi: rssi, detail: detail)
        activityHistory.insert(event, at: 0)
        if activityHistory.count > maxActivityHistoryCount {
            activityHistory.removeLast(activityHistory.count - maxActivityHistoryCount)
        }
        persistActivityHistory()
        notifyModernUI()
    }

    func clearActivityHistory() {
        activityHistory.removeAll()
        persistActivityHistory()
        notifyModernUI()
    }

    func removeActivityEvent(id: UUID) {
        activityHistory.removeAll { $0.id == id }
        persistActivityHistory()
        notifyModernUI()
    }

    func exportActivityHistoryCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "BLEUnlock-events.csv"
        panel.title = t("ui_export_history")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let df = Self.csvExportDateFormatter
        func csvEscape(_ s: String) -> String {
            let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        var lines = ["\u{FEFF}Time,Event,Device,RSSI,Detail"]
        for ev in activityHistory {
            lines.append([
                csvEscape(df.string(from: ev.date)),
                csvEscape(ev.kind.rawValue),
                csvEscape(ev.deviceName ?? ""),
                csvEscape(ev.rssi.map { "\($0) dBm" } ?? ""),
                csvEscape(ev.detail ?? "")
            ].joined(separator: ","))
        }
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            AppLogger.shared.log(.system, "已导出事件记录：\(url.lastPathComponent)（共 \(activityHistory.count) 条）")
        } catch {
            errorModal(t("ui_export_failed"), info: error.localizedDescription)
        }
    }

    // MARK: - Temporary Pause Auto-Lock

    func pauseAutoLock(duration: TimeInterval?) {
        autoLockPauseTimer?.invalidate()
        autoLockPauseTimer = nil
        autoLockPaused = true
        if let duration = duration, duration > 0 {
            let mins = max(1, Int(round(duration / 60)))
            if let matchingPreset = PausePreset(rawValue: mins) {
                prefs.set(matchingPreset.rawValue, forKey: defaultPausePresetKey)
            }
            let until = Date().addingTimeInterval(duration)
            autoLockPauseUntil = until
            let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
                self?.resumeAutoLock()
            }
            autoLockPauseTimer = timer
            RunLoop.main.add(timer, forMode: .common)
            recordActivity(.paused, detail: String(format: t("ui_pause_duration_mins"), mins))
        } else {
            prefs.set(PausePreset.indefinite.rawValue, forKey: defaultPausePresetKey)
            autoLockPauseUntil = nil
            recordActivity(.paused, detail: t("ui_pause_indefinite_short"))
        }
        cancelPreLockCountdownIfNeeded()
        AppLogger.shared.log(.system, "自动锁屏已暂停（\(duration.map { "\(Int(round($0 / 60))) 分钟" } ?? "直到手动恢复")）")
        updateStatusBarAppearance()
        notifyModernUI()
    }

    func resumeAutoLock() {
        guard autoLockPaused else { return }
        autoLockPauseTimer?.invalidate()
        autoLockPauseTimer = nil
        autoLockPaused = false
        autoLockPauseUntil = nil
        autoLockPausedByWiFiProfile = false
        recordActivity(.resumed)
        AppLogger.shared.log(.system, "自动锁屏已恢复")
        updateStatusBarAppearance()
        notifyModernUI()
    }

    func defaultPausePreset() -> PausePreset {
        if prefs.object(forKey: defaultPausePresetKey) == nil {
            return .minutes30
        }
        return PausePreset(rawValue: prefs.integer(forKey: defaultPausePresetKey)) ?? .minutes30
    }

    func setDefaultPausePreset(_ preset: PausePreset) {
        prefs.set(preset.rawValue, forKey: defaultPausePresetKey)
        notifyModernUI()
    }

    func togglePauseAutoLock(showHUD: Bool = false) {
        if autoLockPaused {
            resumeAutoLock()
            if showHUD, #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.showStatusToast(
                    symbol: "play.circle.fill",
                    isGreen: true,
                    title: t("ui_toast_autolock_resumed_title"),
                    subtitle: t("ui_toast_autolock_resumed_subtitle")
                )
            }
        } else {
            let preset = defaultPausePreset()
            pauseAutoLock(duration: preset.durationSeconds)
            if showHUD, #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                let subtitle: String
                if let dur = preset.durationSeconds {
                    let mins = max(1, Int(round(dur / 60)))
                    subtitle = String(format: t("ui_pause_remaining_mins"), mins)
                } else {
                    subtitle = t("ui_pause_indefinite_short")
                }
                ui.showStatusToast(
                    symbol: "pause.circle.fill",
                    isGreen: false,
                    title: t("ui_pause_banner_title"),
                    subtitle: subtitle
                )
            }
        }
    }

    func remainingPauseMinutes() -> Int? {
        guard autoLockPaused, let until = autoLockPauseUntil else { return nil }
        let remaining = until.timeIntervalSinceNow
        if remaining <= 0 {
            resumeAutoLock()
            return nil
        }
        return max(1, Int(ceil(remaining / 60)))
    }

    /// Reconciles wall-clock pause expiration after system sleep/wake (macOS pauses `Timer` during sleep).
    func syncAutoLockPauseExpiration() {
        guard autoLockPaused, let until = autoLockPauseUntil else { return }
        let remaining = until.timeIntervalSinceNow
        if remaining <= 0 {
            resumeAutoLock()
            return
        }
        autoLockPauseTimer?.invalidate()
        let timer = Timer(timeInterval: remaining, repeats: false) { [weak self] _ in
            self?.resumeAutoLock()
        }
        autoLockPauseTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: - Presentation / Fullscreen Video Assertion Guard & Whitelist

    func ignoredAssertionProcesses() -> [String] {
        if let cached = ignoredAssertionProcessesCache { return cached }
        let list = prefs.stringArray(forKey: ignoredAssertionProcessesKey) ?? []
        ignoredAssertionProcessesCache = list
        return list
    }

    func addIgnoredAssertionProcess(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = ignoredAssertionProcesses()
        if !list.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            list.append(trimmed)
            ignoredAssertionProcessesCache = list
            prefs.set(list, forKey: ignoredAssertionProcessesKey)
            AppLogger.shared.log(.lock, "已将防休眠进程加入白名单：\(trimmed)")
            ble.recheckProximityAfterThresholdChange()
            notifyModernUI()
        }
    }

    func removeIgnoredAssertionProcess(_ name: String) {
        var list = ignoredAssertionProcesses()
        list.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
        ignoredAssertionProcessesCache = list
        prefs.set(list, forKey: ignoredAssertionProcessesKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func moveIgnoredAssertionProcess(from sourceIndex: Int, to destinationIndex: Int) {
        var list = ignoredAssertionProcesses()
        guard sourceIndex >= 0, sourceIndex < list.count,
              destinationIndex >= 0, destinationIndex < list.count,
              sourceIndex != destinationIndex else {
            return
        }
        let moved = list.remove(at: sourceIndex)
        list.insert(moved, at: destinationIndex)
        ignoredAssertionProcessesCache = list
        prefs.set(list, forKey: ignoredAssertionProcessesKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func activeDisplaySleepAssertion() -> (processName: String, assertionName: String)? {
        var assertionsByProcess: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertionsByProcess) == kIOReturnSuccess,
              let dict = assertionsByProcess?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return nil
        }
        let ignored = ignoredAssertionProcesses()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for (pidNum, assertions) in dict {
            let pid = pidNum.int32Value
            if pid == ownPID { continue }
            for assertion in assertions {
                guard let type = assertion[kIOPMAssertionTypeKey as String] as? String else { continue }
                if type == (kIOPMAssertionTypePreventUserIdleDisplaySleep as String) ||
                   type == (kIOPMAssertionTypeNoDisplaySleep as String) {
                    let appName = NSRunningApplication(processIdentifier: pid)?.localizedName
                        ?? (assertion[kIOPMAssertionNameKey as String] as? String)
                        ?? "PID \(pid)"
                    if ignored.contains(where: { $0.caseInsensitiveCompare(appName) == .orderedSame }) {
                        continue
                    }
                    let assertionName = (assertion[kIOPMAssertionNameKey as String] as? String) ?? type
                    return (appName, assertionName)
                }
            }
        }
        return nil
    }

    func isPresentationOrVideoAssertionActive() -> Bool {
        activeDisplaySleepAssertion() != nil
    }

    // MARK: - Active Call Guard (Microphone / Camera)

    func isPreventLockDuringCallEnabled() -> Bool {
        prefs.bool(forKey: preventLockDuringCallKey)
    }

    func setPreventLockDuringCall(_ enabled: Bool) {
        prefs.set(enabled, forKey: preventLockDuringCallKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func activeCallMediaDescription() -> String? {
        let state = CallMediaDetector.activeCallMediaKind()
        if state.micActive && state.cameraActive {
            return t("ui_call_media_both")
        }
        if state.micActive {
            return t("ui_call_media_mic")
        }
        if state.cameraActive {
            return t("ui_call_media_camera")
        }
        return nil
    }

    // MARK: - Auto-Lock Active Schedule

    func autoLockSchedule() -> AutoLockSchedule {
        if let cached = autoLockScheduleCache { return cached }
        if let data = prefs.data(forKey: autoLockScheduleKey),
           let decoded = try? JSONDecoder().decode(AutoLockSchedule.self, from: data) {
            autoLockScheduleCache = decoded
            return decoded
        }
        let def = AutoLockSchedule.defaultSchedule
        autoLockScheduleCache = def
        return def
    }

    func setAutoLockSchedule(_ schedule: AutoLockSchedule) {
        autoLockScheduleCache = schedule
        if let data = try? JSONEncoder().encode(schedule) {
            prefs.set(data, forKey: autoLockScheduleKey)
        }
        AppLogger.shared.log(.lock, schedule.enabled ? "更新自动锁屏生效时段：\(schedule.formattedRange)" : "已关闭自动锁屏生效时段限制")
        ble.recheckProximityAfterThresholdChange()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    // MARK: - Snooze, Manual-Lock Grace, Mute on Lock & Distance Calibration

    func preLockSnoozeSeconds() -> Int {
        if prefs.object(forKey: preLockSnoozeSecondsKey) == nil { return 60 }
        return max(10, min(3600, prefs.integer(forKey: preLockSnoozeSecondsKey)))
    }

    func setPreLockSnoozeSeconds(_ seconds: Int) {
        prefs.set(max(10, min(3600, seconds)), forKey: preLockSnoozeSecondsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func manualLockGraceSeconds() -> Int {
        if prefs.object(forKey: manualLockGraceSecondsKey) == nil { return 15 }
        return max(0, min(300, prefs.integer(forKey: manualLockGraceSecondsKey)))
    }

    func setManualLockGraceSeconds(_ seconds: Int) {
        prefs.set(max(0, min(300, seconds)), forKey: manualLockGraceSecondsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func isMuteAudioOnLockEnabled() -> Bool {
        prefs.bool(forKey: muteAudioOnLockKey)
    }

    func setMuteAudioOnLock(_ enabled: Bool) {
        prefs.set(enabled, forKey: muteAudioOnLockKey)
        if !enabled { didMuteAudioOnLock = false }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func muteAudioIfConfigured() {
        guard isMuteAudioOnLockEnabled() else { return }
        if SystemAudioController.isMuted() == false {
            if SystemAudioController.setMuted(true) {
                didMuteAudioOnLock = true
                AppLogger.shared.log(.system, "锁屏已自动静音系统音量")
            }
        }
    }

    func restoreAudioMuteIfNeeded() {
        guard didMuteAudioOnLock else { return }
        didMuteAudioOnLock = false
        if SystemAudioController.setMuted(false) {
            AppLogger.shared.log(.system, "解锁已恢复系统音量")
        }
    }

    func strongestMonitoredRSSI() -> Int? {
        ble.monitoredUUIDs.compactMap { displayedRSSI(for: $0) }.max()
    }

    @discardableResult
    func calibrateUnlockThresholdToCurrentRSSI() -> Int? {
        guard let live = strongestMonitoredRSSI() else { return nil }
        let rounded = Int((Double(live) / 5.0).rounded()) * 5
        let clamped = max(-95, min(-30, rounded))
        if ble.lockRSSI != ble.LOCK_DISABLED && clamped < ble.lockRSSI {
            setLockRSSIValue(clamped)
        }
        setUnlockRSSIValue(clamped)
        return clamped
    }

    @discardableResult
    func calibrateLockThresholdToCurrentRSSI() -> Int? {
        guard let live = strongestMonitoredRSSI() else { return nil }
        let rounded = Int((Double(live) / 5.0).rounded()) * 5
        let clamped = max(-95, min(-30, rounded))
        if ble.unlockRSSI != ble.UNLOCK_DISABLED && clamped > ble.unlockRSSI {
            setUnlockRSSIValue(clamped)
        }
        setLockRSSIValue(clamped)
        return clamped
    }

    func buildLockDiagnosticSnapshot() -> LockDiagnosticSnapshot {
        let now = ProcessInfo.processInfo.systemUptime
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                         eventType: CGEventType(rawValue: UInt32.max)!)
        let protectWhileActive = prefs.bool(forKey: "preventLockWhileActive")
        let lockEnabled = ble.lockRSSI != ble.LOCK_DISABLED
        let logicText = ble.lockDeviceLogic == .allAway ? t("all_short") : t("any_short")

        let sortedUUIDs = ble.monitoredUUIDs.sorted {
            effectiveDisplayTitle(for: $0).localizedStandardCompare(effectiveDisplayTitle(for: $1)) == .orderedAscending
        }
        var deviceRows: [DeviceLockDiagnostic] = []
        for uuid in sortedUUIDs {
            let state = ble.monitoredStates[uuid]
            let rssi = displayedRSSI(for: uuid)
            let weakSec = state?.evidence.weakDuration(now: now)
            let age = state?.evidence.sampleAge(now: now)
            let weakEnough = state?.evidence.isWeak(now: now, delay: ble.proximityTimeout) ?? false
            let role = deviceRole(for: uuid)
            let baseName = effectiveDisplayTitle(for: uuid)
            let displayName: String
            if let modelSub = ble.devices[uuid]?.displayModelSubtitle(),
               deviceAlias(for: uuid) == nil {
                displayName = "\(baseName) (\(modelSub))"
            } else {
                displayName = baseName
            }
            let statusText: String
            if !role.allowsLock {
                statusText = t("ui_role_unlock_only")
            } else if let r = rssi {
                if weakEnough {
                    statusText = t("ui_diag_dev_away_met")
                } else if r >= ble.lockRSSI {
                    statusText = String(format: t("ui_diag_dev_safe_range"), ble.lockRSSI)
                } else if let w = weakSec {
                    statusText = String(format: t("ui_diag_dev_weak_accum"), Int(w), Int(ble.proximityTimeout))
                } else if let a = age, a > ProximityEvidence.maximumSampleGap {
                    statusText = String(format: t("ui_diag_dev_gap"), Int(a))
                } else {
                    statusText = t("ui_diag_dev_observing")
                }
            } else {
                statusText = t("not_detected")
            }
            deviceRows.append(DeviceLockDiagnostic(
                id: uuid,
                name: displayName,
                rssi: rssi,
                offset: deviceRSSIOffset(for: uuid),
                role: role,
                presence: state?.presence ?? false,
                weakSeconds: weakSec,
                sampleAge: age,
                isWeakEnough: weakEnough,
                statusText: statusText,
                samples: rssiHistory.samples(for: uuid, now: now)
            ))
        }
        deviceRows.sort { a, b in
            if a.name.count != b.name.count {
                return a.name.count < b.name.count
            }
            let cmp = a.name.localizedStandardCompare(b.name)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return a.id.uuidString < b.id.uuidString
        }

        let summary: String
        let isBlocked: Bool
        var blockedAssertionProcess: String? = nil
        let schedule = autoLockSchedule()
        let lockCapableDevices = deviceRows.filter { $0.role.allowsLock }

        if !lockEnabled {
            summary = t("ui_diag_lock_disabled")
            isBlocked = true
        } else if ble.monitoredUUIDs.isEmpty {
            summary = t("ui_diag_no_devices")
            isBlocked = true
        } else if lockCapableDevices.isEmpty {
            summary = t("ui_diag_no_lock_role_devices")
            isBlocked = true
        } else if autoLockPaused {
            let rem = remainingPauseMinutes().map { String(format: t("ui_pause_remaining_mins"), $0) } ?? t("ui_pause_indefinite_short")
            summary = String(format: t("ui_diag_paused"), rem)
            isBlocked = true
        } else if !schedule.isActive(at: Date()) {
            summary = String(format: t("ui_diag_outside_schedule"), schedule.formattedRange)
            isBlocked = true
        } else if now < preLockSnoozeUntil {
            let rem = max(1, Int(ceil(preLockSnoozeUntil - now)))
            summary = String(format: t("ui_diag_snoozed"), rem)
            isBlocked = true
        } else if let ssid = activeTrustedWiFiSSID() {
            summary = String(format: t("ui_diag_trusted_wifi"), ssid)
            isBlocked = true
        } else if let appRule = activeAppLockGuardRule() {
            let modeLabel = appRule.matchMode == .frontmost ? t("ui_app_guard_mode_frontmost") : t("ui_app_guard_mode_running")
            summary = String(format: t("ui_diag_app_guard_blocked"), appRule.appName, modeLabel)
            isBlocked = true
        } else if isPreventLockDuringCallEnabled(), let media = activeCallMediaDescription() {
            summary = String(format: t("ui_diag_call_blocked"), media)
            isBlocked = true
        } else if prefs.bool(forKey: preventLockDuringPresentationKey),
                  let assertion = activeDisplaySleepAssertion() {
            summary = String(format: t("ui_diag_presentation_blocked"), assertion.processName, assertion.assertionName)
            blockedAssertionProcess = assertion.processName
            isBlocked = true
        } else if manualLock {
            summary = t("ui_diag_manual_lock")
            isBlocked = true
        } else if isScreenLocked() {
            summary = t("ui_diag_screen_locked")
            isBlocked = false
        } else if protectWhileActive && idle < ble.proximityTimeout {
            summary = String(format: t("ui_diag_user_active"), Int(idle), Int(ble.proximityTimeout))
            isBlocked = true
        } else if let reason = ble.automaticLockReason(idleSeconds: idle, protectWhileActive: protectWhileActive) {
            if !ble.shouldLock {
                summary = String(format: t("ui_diag_waiting_presence"), reason.rawValue)
                isBlocked = true
            } else {
                summary = String(format: t("ui_diag_ready_to_lock"), reason.rawValue)
                isBlocked = false
            }
        } else {
            let notWeakCount = lockCapableDevices.filter { !$0.isWeakEnough }.count
            summary = String(format: t("ui_diag_not_satisfied_count"), notWeakCount, lockCapableDevices.count)
            isBlocked = false
        }

        return LockDiagnosticSnapshot(
            summary: summary,
            isBlocked: isBlocked,
            blockedAssertionProcess: blockedAssertionProcess,
            lockEnabled: lockEnabled,
            lockRSSI: ble.lockRSSI,
            unlockRSSI: ble.unlockRSSI,
            lockLogicText: logicText,
            awayDelay: Int(ble.proximityTimeout),
            shouldLockFlag: ble.shouldLock,
            timerRunning: automaticLockTimer != nil,
            idleSeconds: Int(idle),
            devices: deviceRows
        )
    }

    // MARK: - Pre-Lock Countdown & Multi-Script Settings

    func isPreLockCountdownEnabled() -> Bool {
        if prefs.object(forKey: showPreLockCountdownKey) == nil {
            return true
        }
        return prefs.bool(forKey: showPreLockCountdownKey)
    }

    func setPreLockCountdownEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: showPreLockCountdownKey)
        if !enabled {
            cancelPreLockCountdownIfNeeded()
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func preLockCountdownSeconds() -> Int {
        if prefs.object(forKey: preLockCountdownSecondsKey) == nil {
            return 3
        }
        let val = prefs.integer(forKey: preLockCountdownSecondsKey)
        return max(1, min(60, val))
    }

    func setPreLockCountdownSeconds(_ seconds: Int) {
        let clamped = max(1, min(60, seconds))
        prefs.set(clamped, forKey: preLockCountdownSecondsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setPreventLockDuringPresentation(_ enabled: Bool) {
        prefs.set(enabled, forKey: preventLockDuringPresentationKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func cancelPreLockCountdownIfNeeded() {
        preLockCountdownActive = false
        if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
            ui.dismissPreLockCountdown()
        }
    }

    // MARK: - Enhanced Menu Bar Status Icon & Signal Visualization

    func menuBarDisplayStyle() -> MenuBarDisplayStyle {
        if let raw = prefs.string(forKey: menuBarDisplayStyleKey),
           let style = MenuBarDisplayStyle(rawValue: raw) {
            return style
        }
        if prefs.bool(forKey: showRSSIInMenuBarKey) {
            return .iconAndBars
        }
        return .iconOnly
    }

    func setMenuBarDisplayStyle(_ style: MenuBarDisplayStyle) {
        prefs.set(style.rawValue, forKey: menuBarDisplayStyleKey)
        prefs.set(style != .iconOnly, forKey: showRSSIInMenuBarKey)
        updateStatusBarAppearance()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    private func baseStatusBarIcon(missingPerm: Bool) -> NSImage? {
        if autoLockPaused {
            if #available(macOS 11.0, *),
               let img = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: "BLEUnlock Paused") {
                img.isTemplate = true
                return img
            }
            return NSImage(named: "StatusBarDisconnected")
        }
        if missingPerm {
            if #available(macOS 12.0, *),
               let img = NSImage(systemSymbolName: "lock.trianglebadge.exclamationmark", accessibilityDescription: "BLEUnlock Missing Permission") {
                img.isTemplate = true
                return img
            }
        }
        return NSImage(named: connected ? "StatusBarConnected" : "StatusBarDisconnected")
    }

    private func compositeIconWithSignalBars(baseIcon: NSImage, rssi: Int) -> NSImage {
        let activeBars: Int
        if rssi >= -55 { activeBars = 3 }
        else if rssi >= -72 { activeBars = 2 }
        else { activeBars = 1 }

        let iconSize = baseIcon.size.width > 0 ? baseIcon.size : NSSize(width: 16, height: 16)
        let gap: CGFloat = 3
        let barWidth: CGFloat = 2.2
        let barSpacing: CGFloat = 1.6
        let barsWidth = barWidth * 3 + barSpacing * 2
        let totalWidth = ceil(iconSize.width + gap + barsWidth)
        let totalHeight: CGFloat = max(18, iconSize.height)

        let image = NSImage(size: NSSize(width: totalWidth, height: totalHeight), flipped: false) { _ in
            let iconY = round((totalHeight - iconSize.height) / 2)
            baseIcon.draw(
                in: NSRect(x: 0, y: iconY, width: iconSize.width, height: iconSize.height),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
            let startX = iconSize.width + gap
            let baseY: CGFloat = 3.5
            let heights: [CGFloat] = [4.5, 7.5, 11.0]
            for i in 0..<3 {
                let x = startX + CGFloat(i) * (barWidth + barSpacing)
                let rect = NSRect(x: x, y: baseY, width: barWidth, height: heights[i])
                let path = NSBezierPath(roundedRect: rect, xRadius: 0.9, yRadius: 0.9)
                let alpha: CGFloat = (i < activeBars) ? 1.0 : 0.28
                NSColor.black.withAlphaComponent(alpha).setFill()
                path.fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func compositeIconWithStackedRSSI(baseIcon: NSImage, rssi: Int) -> NSImage {
        let iconSize = baseIcon.size.width > 0 ? baseIcon.size : NSSize(width: 16, height: 16)
        let topStr = "\(rssi)" as NSString
        let botStr = "dBm" as NSString
        let topAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        let botAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 6.5, weight: .medium),
            .foregroundColor: NSColor.black.withAlphaComponent(0.72)
        ]
        let topSize = topStr.size(withAttributes: topAttrs)
        let botSize = botStr.size(withAttributes: botAttrs)
        let textWidth = ceil(max(topSize.width, botSize.width))
        let gap: CGFloat = 2.5
        let totalWidth = ceil(iconSize.width + gap + textWidth)
        let totalHeight: CGFloat = 18

        let image = NSImage(size: NSSize(width: totalWidth, height: totalHeight), flipped: false) { _ in
            let iconY = round((totalHeight - iconSize.height) / 2)
            baseIcon.draw(
                in: NSRect(x: 0, y: iconY, width: iconSize.width, height: iconSize.height),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
            let textX = iconSize.width + gap
            topStr.draw(at: NSPoint(x: textX + (textWidth - topSize.width) / 2, y: 7.5), withAttributes: topAttrs)
            botStr.draw(at: NSPoint(x: textX + (textWidth - botSize.width) / 2, y: 1.0), withAttributes: botAttrs)
            return true
        }
        image.isTemplate = true
        return image
    }

    func updateStatusBarAppearance() {
        guard let button = statusItem.button else { return }
        let missingPerm = !ble.isBluetoothAuthorized || (requiresAccessibilityPermission() && !checkAccessibility(showPrompt: false))
        let baseIcon = baseStatusBarIcon(missingPerm: missingPerm)
        let style = menuBarDisplayStyle()

        button.alphaValue = autoLockPaused ? 0.72 : 1.0
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")

        if autoLockPaused {
            button.image = baseIcon
            if style != .iconOnly {
                button.imagePosition = .imageLeft
                button.attributedTitle = NSAttributedString(
                    string: " " + t("ui_menubar_paused"),
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                        .baselineOffset: 0.5
                    ]
                )
            }
            return
        }

        guard let r = lastRSSI, connected, let icon = baseIcon else {
            button.image = baseIcon
            return
        }

        switch style {
        case .iconOnly:
            button.image = icon
        case .iconAndBars:
            button.image = compositeIconWithSignalBars(baseIcon: icon, rssi: r)
        case .compactStacked:
            button.image = compositeIconWithStackedRSSI(baseIcon: icon, rssi: r)
        case .iconAndNumber:
            button.image = icon
            button.imagePosition = .imageLeft
            button.attributedTitle = NSAttributedString(
                string: " \(r) dBm",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
                    .baselineOffset: 0.5
                ]
            )
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu == mainMenu {
            mainMenuIsOpen = true
            updateMonitorStatusItems()
            updatePasswordMenuItem()
            wakeOnProximityMenuItem?.state = prefs.bool(forKey: "wakeOnProximity") ? .on : .off
        } else if menu == wakeSettingsMenu {
            wakeWithoutUnlockingMenuItem?.state = prefs.bool(forKey: "wakeWithoutUnlocking") ? .on : .off
            triggerWatchUnlockMenuItem?.state = prefs.bool(forKey: "triggerWatchUnlock") ? .on : .off
        } else if menu == deviceMenu {
            deviceMenuIsOpen = false
            addMissingDeviceRows()
            refreshDeviceMenuSelectionStates(removeStale: false)
            deviceMenuNeedsRefresh = false
            ensureGroupSeparatorExists()
            performDeviceMenuReorder()
            deviceMenuIsOpen = true
            // Option-key toggle: check initial state before starting scan
            let initialOption = NSEvent.modifierFlags.contains(.option)
            setDeviceMenuShowDetails(initialOption)
            flagsEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                guard let self = self, self.deviceMenuIsOpen else { return event }
                let newState = event.modifierFlags.contains(.option)
                self.setDeviceMenuShowDetails(newState)
                return event
            }
            ble.startScanning()
        } else if menu == unlockSettingsMenu {
            updateSettingsMenu(menu,
                               logicKind: unlockLogicMenuItemKind,
                               selectedLogic: ble.unlockDeviceLogic.rawValue,
                               rssiKind: unlockRSSIMenuItemKind,
                               selectedRSSI: ble.unlockRSSI)
        } else if menu == lockSettingsMenu {
            updateSettingsMenu(menu,
                               logicKind: lockLogicMenuItemKind,
                               selectedLogic: ble.lockDeviceLogic.rawValue,
                               rssiKind: lockRSSIMenuItemKind,
                               selectedRSSI: ble.lockRSSI)
        } else if menu == timeoutMenu {
            for item in menu.items {
                let selected: Bool
                if ble.lockOnSignalLoss {
                    selected = item.tag == Int(ble.signalTimeout)
                } else {
                    selected = item.tag == signalLossLockDisabledTag
                }
                item.state = selected ? .on : .off
            }
        } else if menu == lockDelayMenu {
            for item in menu.items {
                if item.tag == Int(ble.proximityTimeout) {
                    item.state = .on
                } else {
                    item.state = .off
                }
            }
        }
    }

    func deviceListAttributedTitle() -> NSAttributedString {
        let title = t("device") + "\t⌥"
        let para = NSMutableParagraphStyle()
        para.tabStops = [NSTextTab(textAlignment: .right, location: 185)]
        let attr = NSMutableAttributedString(string: title, attributes: [
            .paragraphStyle: para,
            .font: NSFont.menuFont(ofSize: 0)
        ])
        let optRange = (title as NSString).range(of: "⌥")
        attr.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: optRange)
        return attr
    }

    @objc func openBluetoothSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!
        NSWorkspace.shared.open(url)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleTriggerWatchUnlock) {
            return prefs.bool(forKey: "wakeWithoutUnlocking")
        }
        if let kind = menuItem.representedObject as? String {
            if kind == unlockLogicMenuItemKind || kind == lockLogicMenuItemKind {
                return ble.monitoredUUIDs.count > 1
            }
            if kind == lockRSSIMenuItemKind {
                return menuItem.tag <= ble.unlockRSSI
            }
            if kind == unlockRSSIMenuItemKind {
                return menuItem.tag >= ble.lockRSSI
            }
        }
        return true
    }
    
    func menuDidClose(_ menu: NSMenu) {
        if menu == mainMenu {
            mainMenuIsOpen = false
        } else if menu == deviceMenu {
            deviceMenuIsOpen = false
            ble.stopScanning()
            refreshDeviceMenuSelectionStates(removeStale: true)
            performDeviceMenuReorder()
            if let monitor = flagsEventMonitor {
                NSEvent.removeMonitor(monitor)
                flagsEventMonitor = nil
            }
            let wasShowingDetails = deviceMenuShowDetails
            deviceMaxTitleWidth.removeAll()
            setDeviceMenuShowDetails(false, forceRefresh: true)
            if wasShowingDetails {
                replaceDeviceMenuInstancePreservingItems()
            }
        }
    }
    
    func menuItemTitle(device: Device, showDetails: Bool = false) -> String {
        let name = device.currentResolvedName()
        let hasName = name != nil
        let uuidStr = device.uuid.uuidString
        let segments = uuidStr.split(separator: "-")
        let collapsed = String(segments.first ?? "") + "…" + String(segments.last ?? "")

        var desc : String!
        if showDetails {
            if let mac = device.macAddr {
                let prettifiedMac = mac.replacingOccurrences(of: "-", with: ":").uppercased()
                desc = String(format: "%@ (%@) (%@)", device.description, prettifiedMac, uuidStr)
            } else {
                if hasName {
                    desc = String(format: "%@ (%@)", device.description, uuidStr)
                } else {
                    desc = uuidStr
                }
            }
        } else {
            if hasName {
                desc = device.description
            } else {
                desc = collapsed
            }
        }
        if let rssi = displayedRSSI(for: device.uuid) {
            return menuItemTitle(title: desc, rssi: rssi)
        }
        return menuItemTitleNotDetected(title: desc)
    }

    func menuItemTitleNotDetected(title: String) -> String {
        "\(title) (\(t("not_detected")))"
    }

    func menuItemTitleNotDetected(device: Device) -> String {
        menuItemTitleNotDetected(title: device.description)
    }

    func menuItemTitle(title: String, rssi: Int) -> String {
        String(format: "%@ (%ddBm)", title, rssi)
    }

    func ensurePairHintInDeviceMenu() {
        // Check if hint already exists at index 0
        if deviceMenu.numberOfItems > 0, deviceMenu.item(at: 0)?.tag == 999 {
            return
        }
        // Remove old hint if present elsewhere
        for i in stride(from: deviceMenu.numberOfItems - 1, through: 0, by: -1) {
            if deviceMenu.item(at: i)?.tag == 999 {
                deviceMenu.removeItem(at: i)
            }
        }
        // Insert hint at top, before everything — click to open Bluetooth settings
        let hint = NSMenuItem(title: t("pair_for_mac_hint"), action: #selector(openBluetoothSettings), keyEquivalent: "")
        hint.target = self
        hint.tag = 999
        hint.attributedTitle = NSAttributedString(
            string: t("pair_for_mac_hint"),
            attributes: [.font: NSFont.menuFont(ofSize: 0)]
        )
        deviceMenu.insertItem(hint, at: 0)
        deviceMenu.insertItem(NSMenuItem.separator(), at: 1)
    }

    /// Resolve MAC addresses for monitored devices at startup.
    /// First restores MACs persisted from the previous session, then falls back to
    /// IOBluetooth for any remaining devices that have a known name.
    /// Persisted MACs are critical for re‑identifying devices whose BLE UUID rotates
    /// while BLEUnlock was not running.
    func resolveMonitoredMACsOnStartup(uuids: Set<UUID>) {
        // ── 1. Restore persisted MAC→UUID mappings from UserDefaults ──
        let savedMACToUUID = loadPersistedMACs()
        let persistedCount = savedMACToUUID.count
        let monitoredUUIDStrings = Set(uuids.map { $0.uuidString })
        macInheritLog("resolveMonitoredMACsOnStartup: persistedCount=\(persistedCount) monitoredCount=\(uuids.count)")
        for (mac, uuidStr) in savedMACToUUID {
            macInheritLog("persisted: mac=\(mac) -> uuid=\(uuidStr)")
            guard let uuid = UUID(uuidString: uuidStr) else {
                macInheritLog("  SKIP: invalid UUID string")
                continue
            }
            if uuids.contains(uuid) {
                macInheritLog("  MATCH: uuid=\(uuidStr) is monitored, setting mac=\(mac)")
                if ble.devices[uuid] == nil {
                    let device = Device(uuid: uuid)
                    device.macAddr = mac
                    ble.devices[uuid] = device
                } else {
                    macInheritLog("  device already exists in ble.devices")
                }
            } else {
                macInheritLog("  NO-MATCH: uuid=\(uuidStr) NOT in monitored set (monitored: \(monitoredUUIDStrings.sorted().joined(separator: ", ")))")
            }
        }
        // ── 3. Ensure all monitored UUIDs have entries in ble.devices ──
        // Without an entry, findKnownDeviceByMAC cannot correlate a newly
        // discovered peripheral against a monitored device whose BLE UUID
        // has rotated since the last session.
        for uuid in uuids where ble.devices[uuid] == nil {
            let device = Device(uuid: uuid)
            if let info = getLEDeviceInfoFromUUID(uuid.uuidString) {
                device.macAddr = info.macAddr
                macInheritLog("LE-db: uuid=\(uuid.uuidString) -> mac=\(info.macAddr ?? "nil")")
            } else {
                macInheritLog("LE-db: uuid=\(uuid.uuidString) -> NO MATCH in LE database, checking persistence...")
                // Fallback: check if any persisted MAC maps to a DIFFERENT UUID — 
                // this means the UUID rotated since last persist. Inject the MAC.
                for (mac, savedUUID) in savedMACToUUID {
                    if !uuids.contains(UUID(uuidString: savedUUID) ?? UUID()) {
                        macInheritLog("  INJECT orphan MAC=\(mac) (was \(savedUUID)) into \(uuid.uuidString)")
                        device.macAddr = mac
                        break
                    }
                }
            }
            ble.devices[uuid] = device
            if device.macAddr == nil {
                macInheritLog("  WARNING: uuid=\(uuid.uuidString) has NO macAddr after all lookups")
            }
        }
    }


    /// Replace old UUID with new UUID in insertion order, preserving position.
    func replaceUUIDInInsertionOrder(old: UUID, new: UUID) {
        if let idx = deviceInsertionOrder.firstIndex(of: old) {
            deviceInsertionOrder[idx] = new
        } else if !deviceInsertionOrder.contains(new) {
            deviceInsertionOrder.append(new)
        }
    }

    func scheduleDeviceMenuReorder() {
        // NOTE: A closed menu is not reordered here. menuWillOpen rebuilds it before it is shown, and with duplicate-reporting scans this is called for every advertisement.
        // During menu tracking only separator visibility is updated, so that it stays in sync as devices appear.
        guard deviceMenuIsOpen else { return }
        updateGroupSeparatorVisibility()
    }

    // MARK: - Device menu ordering

    /// Ensure the group separator and scanning indicator menu items exist.
    /// Safe to call before menu tracking starts (e.g. during menuWillOpen).
    func ensureGroupSeparatorExists() {
        if groupSeparatorItem == nil {
            groupSeparatorItem = NSMenuItem.separator()
        }
        if scanningMenuItem == nil {
            let si = NSMenuItem(title: t("scanning"), action: nil, keyEquivalent: "")
            si.isEnabled = false
            scanningMenuItem = si
        }
    }

    /// Persistent separator between monitored and unmonitored device groups.
    /// Always present in the menu; visibility is toggled via isHidden instead of add/remove
    /// so that it can be updated during NSMenuTrackingSession without crashing.
    var groupSeparatorItem: NSMenuItem?
    /// The "Scanning…" item, placed right after the group separator as a header
    /// for the unmonitored section.
    var scanningMenuItem: NSMenuItem?

    /// Full rebuild of the device menu: monitored first, inter-group separator, then unmonitored.
    /// The separator item itself is persistent — it is never removed, only hidden/shown.
    /// During menu tracking only the separator visibility is updated to avoid NSMenu corruption.
    /// Layout: hint(0) + fixed-sep(1) + monitored devices + group-sep + "Scanning…" + unmonitored devices.
    /// Uses a diff-based approach: only removes stale items and inserts missing ones,
    /// avoiding the wholesale remove+rebuild that can crash NSMenu internals.
    func performDeviceMenuReorder() {
        // Legacy NSMenu device list is unused when ModernUIController is active.
        guard modernUI == nil else { return }
        guard !deviceMenuIsOpen else {
            updateGroupSeparatorVisibility()
            return
        }
        let monitoredSet = ble.monitoredUUIDs
        let orderedUUIDs = deviceInsertionOrder.filter { deviceDict[$0] != nil }
        let snapshot = orderedUUIDs.compactMap { uuid -> (UUID, NSMenuItem)? in
            guard let item = deviceDict[uuid] else { return nil }
            return (uuid, item)
        }
        // Monitored sorted by stable key (MAC > UUID) to prevent reordering as names resolve
        let monitoredFirst = snapshot
            .filter { monitoredSet.contains($0.0) }
            .sorted {
                let keyA = ble.devices[$0.0]?.macAddr ?? $0.0.uuidString
                let keyB = ble.devices[$1.0]?.macAddr ?? $1.0.uuidString
                return keyA.localizedStandardCompare(keyB) == .orderedAscending
            }
        let unmonitoredAfter = snapshot.filter { !monitoredSet.contains($0.0) }
        let wantsSeparator = !monitoredFirst.isEmpty && !unmonitoredAfter.isEmpty

        // Build desired items list (flat)
        var desired: [NSMenuItem] = []
        for (_, item) in monitoredFirst { desired.append(item) }
        if groupSeparatorItem == nil { groupSeparatorItem = NSMenuItem.separator() }
        desired.append(groupSeparatorItem!)
        if scanningMenuItem == nil {
            let si = NSMenuItem(title: t("scanning"), action: nil, keyEquivalent: "")
            si.isEnabled = false
            scanningMenuItem = si
        }
        desired.append(scanningMenuItem!)
        for (_, item) in unmonitoredAfter { desired.append(item) }

        // Full rebuild: preserve optional hint(0)+fixed-sep(1) header if present,
        // otherwise rebuild from index 0, and always detach before re-adding.
        let hasPairHintHeader = deviceMenu.numberOfItems >= 2 && deviceMenu.item(at: 0)?.tag == 999
        let devStart = hasPairHintHeader ? 2 : 0
        while deviceMenu.numberOfItems > devStart {
            deviceMenu.removeItem(at: devStart)
        }
        for item in desired {
            item.menu?.removeItem(item)
            deviceMenu.addItem(item)
        }

        // Sync visibility
        groupSeparatorItem?.isHidden = !wantsSeparator
        scanningMenuItem?.isHidden = unmonitoredAfter.isEmpty
    }

    /// Toggle the persistent group separator and scanning item visibility.
    /// Safe to call during NSMenuTrackingSession (only isHidden is touched).
    func updateGroupSeparatorVisibility() {
        let monitoredSet = ble.monitoredUUIDs
        let orderedUUIDs = deviceInsertionOrder.filter { deviceDict[$0] != nil }
        let hasMonitored = orderedUUIDs.contains(where: { monitoredSet.contains($0) })
        let hasUnmonitored = orderedUUIDs.contains(where: { !monitoredSet.contains($0) })
        let shouldShow = hasMonitored && hasUnmonitored
        groupSeparatorItem?.isHidden = !shouldShow
        scanningMenuItem?.isHidden = !hasUnmonitored
    }

    /// Move a single device between groups and update the inter-group separator visibility.
    /// During menu tracking only the moved item and the separator's isHidden are touched —
    /// no menu structure changes that would corrupt NSMenuTrackingSession.
    func moveDeviceInMenu(uuid: UUID, nowMonitored: Bool) {
        guard modernUI == nil else { return }
        guard let menuItem = deviceDict[uuid] else { return }
        guard menuItem.menu == deviceMenu else { return }
        let monitoredSet = ble.monitoredUUIDs

        // ── 1. Find current position of item and separator ──
        let oldIdx = deviceMenu.index(of: menuItem)
        var sepIdx: Int?
        if deviceMenu.numberOfItems > 2 {
            for i in 2..<deviceMenu.numberOfItems {
                if let item = deviceMenu.item(at: i), item === groupSeparatorItem { sepIdx = i; break }
            }
        }

        // ── 2. Remove item from its current position ──
        deviceMenu.removeItem(menuItem)
        // Adjust separator index if item was before it
        var adjSepIdx = sepIdx
        if let si = sepIdx, oldIdx < si { adjSepIdx = si - 1 }

        // ── 3. Compute insert position ──
        let insertIdx: Int
        if let si = adjSepIdx {
            if nowMonitored {
                insertIdx = si
            } else {
                // Insert after the scanning item (right after separator)
                let scanIdx = scanningMenuItem.flatMap { deviceMenu.index(of: $0) } ?? (si + 1)
                insertIdx = scanIdx + 1
            }
        } else {
            // Separator exists but was hidden — count visible monitored items
            var monitoredCount = 0
            if deviceMenu.numberOfItems > 3 {
                for i in 3..<deviceMenu.numberOfItems {
                    if let item = deviceMenu.item(at: i), !item.isSeparatorItem,
                       let itemUUID = uuidForMenuItem(item), monitoredSet.contains(itemUUID) {
                        monitoredCount += 1
                    }
                }
            }
            insertIdx = 3 + monitoredCount
        }
        deviceMenu.insertItem(menuItem, at: min(insertIdx, deviceMenu.numberOfItems))

        // ── 4. Toggle separator visibility ──
        let orderedUUIDs = deviceInsertionOrder.filter { deviceDict[$0] != nil }
        let hasMonitored = orderedUUIDs.contains(where: { monitoredSet.contains($0) })
        let hasUnmonitored = orderedUUIDs.contains(where: { !monitoredSet.contains($0) })
        groupSeparatorItem?.isHidden = !(hasMonitored && hasUnmonitored)
        scanningMenuItem?.isHidden = !hasUnmonitored
    }

    /// Reverse lookup: find the UUID for a menu item currently in the device menu.
    private func uuidForMenuItem(_ item: NSMenuItem) -> UUID? {
        for (uuid, candidate) in deviceDict where candidate === item { return uuid }
        return nil
    }

    func displayedRSSI(for uuid: UUID) -> Int? {
        if let monitoredRSSI = ble.monitoredStates[uuid]?.lastRSSI, monitoredRSSI < 0 {
            return monitoredRSSI
        }
        if let device = ble.devices[uuid], device.isVisible, device.rssi < 0 {
            return ble.calibratedRSSI(device.rssi, for: uuid)
        }
        return nil
    }

    func configuredDeviceCheckbox(uuid: UUID) -> NSButton {
        let checkbox = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleDeviceCheckbox(_:)))
        checkbox.identifier = NSUserInterfaceItemIdentifier(uuid.uuidString)
        checkbox.state = ble.isMonitoring(uuid: uuid) ? .on : .off
        checkbox.font = NSFont.menuFont(ofSize: 0)
        checkbox.alignment = .left
        return checkbox
    }

    func menuItemWidth(for title: String) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.menuFont(ofSize: 0)]
        return (title as NSString).size(withAttributes: attrs).width
    }
    func labelColorForDevice(uuid: UUID) -> NSColor {
        let resolved = ble.devices[uuid]?.macAddr != nil
        guard !resolved else { return NSColor.controlTextColor }
        // disabledControlTextColor renders near-invisible in dark mode on macOS < 26
        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        if osVer.majorVersion >= 26 {
            return NSColor.disabledControlTextColor
        }
        if #available(macOS 10.14, *) {
            return NSColor.secondaryLabelColor
        }
        return NSColor.disabledControlTextColor
    }


    func configuredDeviceLabel(title: String, uuid: UUID) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.menuFont(ofSize: 0)
        label.textColor = labelColorForDevice(uuid: uuid)
        label.identifier = NSUserInterfaceItemIdentifier("label-" + uuid.uuidString)
        return label
    }

    func configureDeviceMenuView(_ menuItem: NSMenuItem, uuid: UUID, title: String) -> DeviceMenuItemView {
        let checkbox = configuredDeviceCheckbox(uuid: uuid)
        let label = configuredDeviceLabel(title: title, uuid: uuid)
        let checkboxFit = checkbox.fittingSize
        let labelFit = label.fittingSize
        let totalWidth = checkboxFit.width + labelFit.width + 8
        let height = max(24, max(checkboxFit.height, labelFit.height) + 4)
        let currentWidth = max(300, totalWidth + 28)
        let width = deviceMaxTitleWidth[uuid] ?? currentWidth
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        checkbox.frame = NSRect(x: 14, y: (height - checkboxFit.height) / 2, width: checkboxFit.width, height: checkboxFit.height)
        label.frame = NSRect(x: 14 + checkboxFit.width + 4, y: (height - labelFit.height) / 2, width: labelFit.width, height: labelFit.height)
        container.addSubview(checkbox)
        container.addSubview(label)
        menuItem.view = container
        return DeviceMenuItemView(checkbox: checkbox, label: label)
    }

    func updateDeviceCheckbox(_ view: DeviceMenuItemView, uuid: UUID, title: String) {
        view.checkbox.identifier = NSUserInterfaceItemIdentifier(uuid.uuidString)
        view.checkbox.state = ble.isMonitoring(uuid: uuid) ? .on : .off
        view.label.stringValue = title
        view.label.textColor = labelColorForDevice(uuid: uuid)
        view.label.sizeToFit()
        let checkboxFit = view.checkbox.fittingSize
        let labelFit = view.label.fittingSize
        let totalWidth = checkboxFit.width + labelFit.width + 8
        if let container = view.checkbox.superview {
            let height = max(24, max(checkboxFit.height, labelFit.height) + 4)
            let currentWidth = max(300, totalWidth + 28)
            if let cached = deviceMaxTitleWidth[uuid] {
                deviceMaxTitleWidth[uuid] = max(cached, currentWidth)
            } else {
                deviceMaxTitleWidth[uuid] = currentWidth
            }
            let width = deviceMaxTitleWidth[uuid]!
            container.frame.size = NSSize(width: width, height: height)
            view.checkbox.frame = NSRect(x: 14, y: (height - checkboxFit.height) / 2, width: checkboxFit.width, height: checkboxFit.height)
            view.label.frame = NSRect(x: 14 + checkboxFit.width + 4, y: (height - labelFit.height) / 2, width: labelFit.width, height: labelFit.height)
        }
    }

    func ensureMonitoredDeviceMenuItems() {
        let orderedUUIDs = ble.monitoredUUIDs.sorted {
            monitoredDeviceTitle(uuid: $0).localizedStandardCompare(monitoredDeviceTitle(uuid: $1)) == .orderedAscending
        }
        if modernUI != nil {
            for uuid in orderedUUIDs where !deviceInsertionOrder.contains(uuid) {
                deviceInsertionOrder.append(uuid)
            }
            return
        }
        for uuid in orderedUUIDs where deviceDict[uuid] == nil {
            let menuItem = addDeviceMenuItem(title: "", uuid: uuid)
            let view = configureDeviceMenuView(menuItem,
                                                   uuid: uuid,
                                                   title: menuItemTitleNotDetected(title: monitoredDeviceTitle(uuid: uuid)))
            deviceDict[uuid] = menuItem
            deviceCheckboxDict[uuid] = view
            if !deviceInsertionOrder.contains(uuid) {
                deviceInsertionOrder.append(uuid)
            }
        }
    }
    
    /// Add a menu item at the end (non-tracking) or insert it at the correct
    /// group-relative position when the menu is being tracked. During tracking
    /// monitored items go before the persistent separator, unmonitored after
    /// the "Scanning…" indicator.
    func addDeviceMenuItem(title: String, uuid: UUID) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if deviceMenuIsOpen, let sep = groupSeparatorItem {
            let sepIdx = deviceMenu.index(of: sep)
            if ble.isMonitoring(uuid: uuid) {
                deviceMenu.insertItem(item, at: sepIdx)
            } else {
                // Unmonitored: append to end; reorder fixes on menu close
                deviceMenu.addItem(item)
            }
        } else {
            deviceMenu.addItem(item)
        }
        return item
    }

    func addDeviceRow(for device: Device) {
        guard modernUI == nil else { return }
        let menuItem = addDeviceMenuItem(title: "", uuid: device.uuid)
        let checkbox = configureDeviceMenuView(menuItem, uuid: device.uuid, title: menuItemTitle(device: device, showDetails: deviceMenuShowDetails))
        deviceDict[device.uuid] = menuItem
        deviceCheckboxDict[device.uuid] = checkbox
    }

    /// Builds the rows that newDevice and updateDevice skip while the menu is closed.
    func addMissingDeviceRows() {
        guard modernUI == nil else { return }
        for uuid in deviceInsertionOrder where deviceDict[uuid] == nil {
            guard let device = ble.devices[uuid] else { continue }
            addDeviceRow(for: device)
        }
    }

    func newDevice(device: Device) {
        rememberFriendlyDeviceName(for: device)
        if let checkbox = deviceCheckboxDict[device.uuid] {
            // NOTE: menuWillOpen refreshes every row, so a closed menu skips the per-advertisement layout.
            if deviceMenuIsOpen {
                updateDeviceCheckbox(checkbox, uuid: device.uuid, title: menuItemTitle(device: device, showDetails: deviceMenuShowDetails))
            }
            updateMonitorStatusItems()
            return
        }
        // MAC correlation: if unmonitored device shares MAC with a monitored one, merge.
        // Try resolving MAC first (cached Bluetooth plist lookup, near-zero cost).
        if !ble.isMonitoring(uuid: device.uuid) {
            var mac = device.macAddr
            let leLookupResult: String? = getMACFromUUID(device.uuid.uuidString)
            if mac == nil && leLookupResult != nil {
                mac = leLookupResult
                device.macAddr = mac
            }
            // Fallback: check persistence for exact match only.
            // Never inject MACs from other devices — correlation is done in BLE discovery.
            if mac == nil {
                let persisted = loadPersistedMACs()
                for (pmac, puuid) in persisted {
                    if puuid == device.uuid.uuidString {
                        mac = pmac
                        device.macAddr = pmac
                        macInheritLog("newDevice: uuid=\(device.uuid.uuidString) got MAC=\(pmac) from persistence (exact match)")
                        break
                    }
                }
                if mac == nil {
                    macInheritLog("newDevice: uuid=\(device.uuid.uuidString) NO MAC (LE=\(leLookupResult ?? "nil") persistedKeys=\(persisted.keys.joined(separator: ", ")))")
                }
            }
            if let mac = mac {
                let normalized = canonicalMAC(mac)
                macInheritLog("newDevice: uuid=\(device.uuid.uuidString) MAC=\(mac) normalized=\(normalized) checking monitored devices...")
                for (monUUID, monDev) in ble.devices where ble.isMonitoring(uuid: monUUID) {
                    if let m = monDev.macAddr, canonicalMAC(m) == normalized {
                        macInheritLog("newDevice: MERGE \(device.uuid.uuidString) (MAC=\(mac)) into monitored \(monUUID.uuidString) (MAC=\(m))")
                        if ble.remapMonitoredUUID(from: monUUID, to: device.uuid, peripheral: device.peripheral) {
                            replaceMonitoredDevice(oldUUID: monUUID, with: device)
                        }
                        return
                    }
                }
                macInheritLog("newDevice: no monitored device matched MAC=\(normalized)")
            }
            // Suppress unmonitored device if its real identifying name matches a monitored device
            // that already has a confirmed MAC address, skip adding — likely a
            // UUID rotation awaiting correlation.
            if mac == nil, let name = device.resolvedIdentifyingName() {
                for (monUUID, monDev) in ble.devices where ble.isMonitoring(uuid: monUUID) && monDev.macAddr != nil {
                    if monDev.resolvedIdentifyingName() == name {
                        macInheritLog("newDevice: suppressing name-match duplicate \(device.uuid.uuidString) (\(name)) for monitored \(monUUID.uuidString)")
                        return
                    }
                }
            }
        }
        if !deviceInsertionOrder.contains(device.uuid) {
            deviceInsertionOrder.append(device.uuid)
        }
        if deviceMenuIsOpen {
            addDeviceRow(for: device)
        }
        updateMonitorStatusItems()
        scheduleDeviceMenuReorder()
        if ble.isMonitoring(uuid: device.uuid), device.macAddr != nil {
            persistDeviceMACs()
        }
    }
    
    func updateDevice(device: Device) {
        rememberFriendlyDeviceName(for: device)
        macInheritLog("updateDevice: uuid=\(device.uuid.uuidString) mac=\(device.macAddr ?? "nil") isMonitored=\(ble.isMonitoring(uuid: device.uuid))")
        // MAC-based merge: unmonitored device that just resolved MAC matching a monitored one
        if !ble.isMonitoring(uuid: device.uuid), let mac = device.macAddr {
            let normalized = canonicalMAC(mac)
            for (monUUID, monDev) in ble.devices where ble.isMonitoring(uuid: monUUID) {
                if let m = monDev.macAddr, canonicalMAC(m) == normalized {
                    macInheritLog("updateDevice: MERGE \(device.uuid.uuidString) (MAC=\(mac)) into monitored \(monUUID.uuidString)")
                    if ble.remapMonitoredUUID(from: monUUID, to: device.uuid, peripheral: device.peripheral) {
                        replaceMonitoredDevice(oldUUID: monUUID, with: device)
                    }
                    return
                }
            }
        }
        // Suppress unmonitored device if its real identifying name matches a monitored device
        // that already has a confirmed MAC address (awaiting MAC correlation).
        if !ble.isMonitoring(uuid: device.uuid), let name = device.resolvedIdentifyingName() {
            for (monUUID, monDev) in ble.devices where ble.isMonitoring(uuid: monUUID) && monDev.macAddr != nil {
                if monDev.resolvedIdentifyingName() == name {
                    macInheritLog("updateDevice: suppressing name-match duplicate \(device.uuid.uuidString) (\(name)) for monitored \(monUUID.uuidString)")
                    // Remove if already in list
                    if let menuItem = deviceDict.removeValue(forKey: device.uuid) {
                        menuItem.menu?.removeItem(menuItem)
                    }
                    deviceCheckboxDict.removeValue(forKey: device.uuid)
                    deviceInsertionOrder.removeAll { $0 == device.uuid }
                    return
                }
            }
        }
        if let checkbox = deviceCheckboxDict[device.uuid] {
            // NOTE: menuWillOpen refreshes every row, so a closed menu skips the per-advertisement layout.
            if deviceMenuIsOpen {
                updateDeviceCheckbox(checkbox, uuid: device.uuid, title: menuItemTitle(device: device, showDetails: deviceMenuShowDetails))
            }
        } else {
            if !deviceInsertionOrder.contains(device.uuid) {
                deviceInsertionOrder.append(device.uuid)
            }
            if deviceMenuIsOpen {
                addDeviceRow(for: device)
            }
        }
        updateMonitorStatusItems()
        scheduleDeviceMenuReorder()
        if ble.isMonitoring(uuid: device.uuid), device.macAddr != nil {
            persistDeviceMACs()
        }
    }
    
    func removeDevice(device: Device) {
        if ble.isMonitoring(uuid: device.uuid) {
            if let checkbox = deviceCheckboxDict[device.uuid] {
                let title: String
                if displayedRSSI(for: device.uuid) != nil {
                    title = menuItemTitle(device: device, showDetails: deviceMenuShowDetails)
                } else {
                    title = menuItemTitleNotDetected(device: device)
                }
                updateDeviceCheckbox(checkbox, uuid: device.uuid, title: title)
            }
            updateMonitorStatusItems()
            return
        }
        if let menuItem = deviceDict[device.uuid] {
            menuItem.menu?.removeItem(menuItem)
        }
        deviceDict.removeValue(forKey: device.uuid)
        deviceCheckboxDict.removeValue(forKey: device.uuid)
        deviceInsertionOrder.removeAll { $0 == device.uuid }
        updateMonitorStatusItems()
    }

    func replaceMonitoredDevice(oldUUID: UUID, with newDevice: Device) {
        rssiHistory.remap(from: oldUUID, to: newDevice.uuid)
        rememberFriendlyDeviceName(for: newDevice)
        macInheritLog("replaceMonitoredDevice: old=\(oldUUID.uuidString) -> new=\(newDevice.uuid.uuidString) mac=\(newDevice.macAddr ?? "nil") isMonitored=\(ble.isMonitoring(uuid: oldUUID)) menuOpen=\(deviceMenuIsOpen)")
        // Clean up insertion order: remove any prior entry for newUUID (from newDevice)
        // before replacing oldUUID's position, preventing duplicates.
        deviceInsertionOrder.removeAll { $0 == newDevice.uuid }
        replaceUUIDInInsertionOrder(old: oldUUID, new: newDevice.uuid)
        
        if deviceMenuIsOpen, let oldItem = deviceDict[oldUUID] {
            // During tracking: repurpose the existing menu item in-place.
            // Remove any stale menu item that newDevice already created for newUUID first,
            // then remap the old item to the new UUID without touching menu structure.
            if let staleItem = deviceDict.removeValue(forKey: newDevice.uuid) {
                staleItem.menu?.removeItem(staleItem)
                deviceCheckboxDict.removeValue(forKey: newDevice.uuid)
            }
            deviceDict.removeValue(forKey: oldUUID)
            deviceDict[newDevice.uuid] = oldItem
            if let checkbox = deviceCheckboxDict.removeValue(forKey: oldUUID) {
                updateDeviceCheckbox(checkbox, uuid: newDevice.uuid, title: menuItemTitle(device: newDevice, showDetails: deviceMenuShowDetails))
                deviceCheckboxDict[newDevice.uuid] = checkbox
            }
            updateMonitorStatusItems()
            persistDeviceMACs()
            return
        }
        
        // Not tracking: safe full rebuild
        // Remove old menu entry
        if let menuItem = deviceDict.removeValue(forKey: oldUUID) {
            menuItem.menu?.removeItem(menuItem)
        }
        deviceCheckboxDict.removeValue(forKey: oldUUID)
        // Remove any existing entry for new UUID (may exist from newDevice before MAC resolved)
        if let existingItem = deviceDict.removeValue(forKey: newDevice.uuid) {
            existingItem.menu?.removeItem(existingItem)
        }
        deviceCheckboxDict.removeValue(forKey: newDevice.uuid)
        // Add new menu entry
        addDeviceRow(for: newDevice)
        scheduleDeviceMenuReorder()
        updateMonitorStatusItems()
        persistDeviceMACs()
    }

    func loadMonitoredUUIDs() -> Set<UUID> {
        if let values = prefs.array(forKey: "devices") as? [String] {
            return Set(values.compactMap(UUID.init(uuidString:)))
        }
        if let value = prefs.string(forKey: "device"), let uuid = UUID(uuidString: value) {
            let uuids: Set<UUID> = [uuid]
            saveMonitoredUUIDs(uuids)
            return uuids
        }
        return []
    }

    func saveMonitoredUUIDs(_ uuids: Set<UUID>) {
        prefs.set(uuids.map(\.uuidString).sorted(), forKey: "devices")
        prefs.removeObject(forKey: "device")
        persistDeviceMACs()
    }

    /// Persist MAC→UUID mappings for currently monitored devices so they survive
    /// app restarts and UUID rotations. Keyed by MAC address (one MAC = one monitored
    /// device at any time; the latest monitored UUID wins).
    /// Merges with existing entries to avoid losing mappings written by other code paths.
    func persistDeviceMACs() {
        var dict = prefs.dictionary(forKey: "deviceMACs") as? [String: String] ?? [:]
        let monitoredUUIDStrings = Set(ble.monitoredUUIDs.map { $0.uuidString })
        for uuid in ble.monitoredUUIDs {
            guard let mac = ble.devices[uuid]?.macAddr else { continue }
            dict[canonicalMAC(mac)] = uuid.uuidString
        }
        // Prune entries for UUIDs that are no longer monitored
        dict = dict.filter { _, uuidStr in monitoredUUIDStrings.contains(uuidStr) }
        prefs.set(dict, forKey: "deviceMACs")
    }


    /// Load persisted MAC→UUID mappings from previous sessions.
    /// Returns [MAC: UUIDString] for efficient MAC-keyed lookup.
    func loadPersistedMACs() -> [String: String] {
        return prefs.dictionary(forKey: "deviceMACs") as? [String: String] ?? [:]
    }


    /// Refresh all device menu item titles (called on Option-key toggle).
    func setDeviceMenuShowDetails(_ showDetails: Bool, forceRefresh: Bool = false) {
        guard forceRefresh || deviceMenuShowDetails != showDetails else { return }
        deviceMenuShowDetails = showDetails
        deviceMaxTitleWidth.removeAll()
        refreshAllDeviceTitles(rebuildViews: true)
    }

    func refreshAllDeviceTitles(rebuildViews: Bool = false) {
        for (uuid, _) in deviceDict {
            if let device = ble.devices[uuid] {
                let title = menuItemTitle(device: device, showDetails: deviceMenuShowDetails)
                if rebuildViews, let menuItem = deviceDict[uuid] {
                    menuItem.view = nil
                    deviceCheckboxDict[uuid] = configureDeviceMenuView(menuItem, uuid: uuid, title: title)
                } else if let checkbox = deviceCheckboxDict[uuid] {
                    updateDeviceCheckbox(checkbox, uuid: uuid, title: title)
                }
            }
        }
        deviceMenu.minimumWidth = 0
        deviceMenu.update()
    }

    func replaceDeviceMenuInstancePreservingItems() {
        let oldMenu = deviceMenu
        let replacement = NSMenu()
        replacement.delegate = self
        replacement.autoenablesItems = oldMenu.autoenablesItems
        replacement.minimumWidth = 0

        while oldMenu.numberOfItems > 0 {
            guard let item = oldMenu.item(at: 0) else { break }
            oldMenu.removeItem(at: 0)
            replacement.addItem(item)
        }

        deviceMenu = replacement
        deviceMenuItem?.submenu = replacement
    }

    func refreshDeviceMenuSelectionStates(removeStale: Bool = true) {
        ensureMonitoredDeviceMenuItems()
        guard modernUI == nil else { return }
        var staleUUIDs: [UUID] = []
        for (uuid, menuItem) in deviceDict {
            let monitoring = ble.isMonitoring(uuid: uuid)
            menuItem.state = monitoring ? .on : .off
            if let device = ble.devices[uuid] {
                if !monitoring && !device.isVisible {
                    staleUUIDs.append(uuid)
                } else if let checkbox = deviceCheckboxDict[uuid] {
                    updateDeviceCheckbox(checkbox, uuid: uuid, title: menuItemTitle(device: device, showDetails: deviceMenuShowDetails))
                }
                // Dedup: stale unmonitored if MAC/name matches a monitored device
                if !monitoring, let device = ble.devices[uuid] {
                    let hasMonitoredMAC: Bool = {
                        if let mac = device.macAddr {
                            let n = canonicalMAC(mac)
                            for (mUUID, mDev) in ble.devices where ble.isMonitoring(uuid: mUUID) {
                                if let m = mDev.macAddr, canonicalMAC(m) == n { return true }
                            }
                        }
                        return false
                    }()
                    let hasMonitoredName: Bool = {
                        if let name = device.resolvedIdentifyingName() {
                            for (mUUID, mDev) in ble.devices where ble.isMonitoring(uuid: mUUID) && mDev.macAddr != nil {
                                if mDev.resolvedIdentifyingName() == name { return true }
                            }
                        }
                        return false
                    }()
                    if hasMonitoredMAC || hasMonitoredName {
                        staleUUIDs.append(uuid)
                    }
                }
            } else if let checkbox = deviceCheckboxDict[uuid] {
                if monitoring {
                    let title: String
                    if let rssi = displayedRSSI(for: uuid) {
                        title = menuItemTitle(title: monitoredDeviceTitle(uuid: uuid), rssi: rssi)
                    } else {
                        title = menuItemTitleNotDetected(title: monitoredDeviceTitle(uuid: uuid))
                    }
                    updateDeviceCheckbox(checkbox, uuid: uuid, title: title)
                } else {
                    staleUUIDs.append(uuid)
                }
            }
        }
        if removeStale {
            for uuid in staleUUIDs {
                if let menuItem = deviceDict.removeValue(forKey: uuid) {
                    menuItem.menu?.removeItem(menuItem)
                }
                deviceCheckboxDict.removeValue(forKey: uuid)
                deviceInsertionOrder.removeAll { $0 == uuid }
            }
        }
    }

    func monitoredDeviceTitle(uuid: UUID) -> String {
        if let device = ble.devices[uuid] {
            return device.description
        }
        if let name = ble.monitoredStates[uuid]?.peripheral?.name?.trimmingCharacters(in: .whitespaces),
           !name.isEmpty {
            return name
        }
        return uuid.uuidString
    }

    func monitoredDeviceIdentifier(uuid: UUID) -> String {
        if let mac = ble.devices[uuid]?.macAddr, mac.isEmpty == false {
            return mac
        }
        if let mac = getLEDeviceInfoFromUUID(uuid.uuidString)?.macAddr, mac.isEmpty == false {
            return mac
        }
        return uuid.uuidString
    }

    func monitoredDeviceStatusTitle(uuid: UUID) -> String {
        let title = monitoredDeviceTitle(uuid: uuid)
        if let rssi = displayedRSSI(for: uuid) {
            let state = ble.monitoredStates[uuid]
            let activeSuffix = state?.active == true ? t("monitor_status_active_suffix") : ""
            return String(format: t("monitor_status_device_detected"), title, rssi, activeSuffix)
        }
        return String(format: t("monitor_status_device_not_detected"), title, t("not_detected"))
    }

    func monitoredSummaryTitle() -> String {
        let orderedUUIDs = ble.monitoredUUIDs.sorted {
            monitoredDeviceTitle(uuid: $0).localizedStandardCompare(monitoredDeviceTitle(uuid: $1)) == .orderedAscending
        }
        guard !orderedUUIDs.isEmpty else {
            return t("device_not_set")
        }

        let visibleDevices = orderedUUIDs.compactMap { uuid -> (UUID, Int)? in
            guard let rssi = displayedRSSI(for: uuid) else { return nil }
            return (uuid, rssi)
        }

        if let strongest = visibleDevices.max(by: { $0.1 < $1.1 }) {
            let detected = visibleDevices.count
            return String(format: t("monitor_status_strongest_detected"), detected, orderedUUIDs.count, strongest.1)
        }
        return String(format: t("monitor_status_not_detected"), 0, orderedUUIDs.count)
    }

    func notifyModernUI(signalsOnly: Bool = false) {
        if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
            ui.notifyDataChanged(signalsOnly: signalsOnly)
        }
        exportExternalStatusIfNeeded(force: !signalsOnly)
    }

    @objc func handleStatusItemAction(_ sender: NSStatusBarButton) {
        if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
            ui.handleStatusItemClick(button: sender)
        }
    }

    func handleGlobalHotKey(_ action: HotKeyAction) {
        AppLogger.shared.log(.hotkey, "触发全局快捷键：\(action.rawValue)")
        switch action {
        case .lockNow:
            lockNow()
        case .togglePopover:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.togglePopover(relativeTo: statusItem.button, triggeredByHotKey: true)
            } else {
                statusItem.button?.performClick(nil)
            }
        case .openSettings:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.closePopover()
                ui.toggleSettingsWindow(tab: .proximity)
            }
        case .togglePauseAutoLock:
            togglePauseAutoLock(showHUD: true)
        case .togglePassiveMode:
            let next = !prefs.bool(forKey: "passiveMode")
            setPassiveModeValue(next)
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.showStatusToast(
                    symbol: next ? "eye.fill" : "lock.shield.fill",
                    isGreen: !next,
                    title: next ? t("ui_toast_passive_on_title") : t("ui_toast_passive_off_title"),
                    subtitle: next ? t("ui_toast_passive_on_subtitle") : t("ui_toast_passive_off_subtitle")
                )
            }
        case .rescanDevices:
            ble.scanForPeripherals()
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.showStatusToast(
                    symbol: "dot.radiowaves.left.and.right",
                    isGreen: true,
                    title: t("ui_toast_rescan_title"),
                    subtitle: t("ui_toast_rescan_subtitle")
                )
            }
        case .openLogs:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.closePopover()
                ui.toggleDiagnosticLogsWindow()
            }
        case .openActivityHistory:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.closePopover()
                ui.toggleActivityHistoryWindow()
            }
        case .openScriptsManager:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.closePopover()
                ui.toggleCustomScriptsWindow()
            }
        case .openNotificationsManager:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.closePopover()
                ui.toggleEventNotificationsWindow()
            }
        }
    }

    func updateMonitorStatusItems() {
        notifyModernUI(signalsOnly: true)
        // NOTE: menuWillOpen refreshes the summary, so a closed menu skips the per-advertisement rebuild.
        guard mainMenuIsOpen else { return }
        monitorMenuItem?.title = monitoredSummaryTitle()
    }

    func updateRSSI(rssi: Int?, active: Bool) {
        if let r = rssi {
            lastRSSI = r
            connected = true
            updateMonitorStatusItems()
            updateStatusBarAppearance()
        } else {
            lastRSSI = nil
            connected = false
            updateMonitorStatusItems()
            updateStatusBarAppearance()
        }
    }

    func bluetoothPowerWarn() {
        errorModal(t("bluetooth_power_warn"))
    }

    func notifyUser(_ reason: String) {
        var subtitle: String?
        if reason == "lost" {
            subtitle = t("notification_lost_signal")
        } else if reason == "away" {
            subtitle = t("notification_device_away")
        }
        enqueueNotification(identifier: lockNotificationID,
                            kind: .lock,
                            title: "BLEUnlock",
                            subtitle: subtitle,
                            informativeText: t("notification_locked"),
                            after: 1)
        userNotificationID = lockNotificationID
    }

    func userNotificationCenter(_ center: NSUserNotificationCenter,
                                shouldPresent notification: NSUserNotification) -> Bool {
        return true
    }

    func userNotificationCenter(_ center: NSUserNotificationCenter,
                                didActivate notification: NSUserNotification) {
        if notification != userNotification {
            NSWorkspace.shared.open(RepositoryLinks.releases)
            NSUserNotificationCenter.default.removeDeliveredNotification(notification)
        }
    }

    @available(macOS 10.14, *)
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let kind = notification.request.content.userInfo[notificationKindKey] as? String
        if #available(macOS 11.0, *) {
            if kind == AppNotificationKind.update.rawValue {
                completionHandler([.banner, .list])
            } else {
                completionHandler([.banner, .list, .sound])
            }
        } else {
            if kind == AppNotificationKind.update.rawValue {
                completionHandler([.alert])
            } else {
                completionHandler([.alert, .sound])
            }
        }
    }

    @available(macOS 10.14, *)
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let kind = response.notification.request.content.userInfo[notificationKindKey] as? String
        if kind == AppNotificationKind.update.rawValue {
            NSWorkspace.shared.open(RepositoryLinks.releases)
            removeDeliveredNotification(identifier: updateNotificationID)
        }
        completionHandler()
    }

    func runScript(_ arg: String, device: UUID? = nil, deviceRSSI: Int? = nil) {
        dispatchEventNotifications(eventArg: arg, device: device, deviceRSSI: deviceRSSI)
        guard isCustomScriptEnabled() else { return }
        let rssiStr = lastRSSI.map(String.init) ?? ""
        let devName = device.map { effectiveDisplayTitle(for: $0) } ?? ""
        let devID = device.map { monitoredDeviceIdentifier(uuid: $0) } ?? ""
        let devRSSIStr = deviceRSSI.map(String.init) ?? ""

        var defaultArguments = [arg]
        if let r = lastRSSI {
            defaultArguments.append(String(r))
        }
        if let _ = device {
            if lastRSSI == nil {
                defaultArguments.append("")
            }
            defaultArguments.append(devName)
            defaultArguments.append(devID)
            defaultArguments.append(devRSSIStr)
        }

        let env: [String: String] = [
            "BLEUNLOCK_EVENT": arg,
            "BLEUNLOCK_RSSI": rssiStr,
            "BLEUNLOCK_DEVICE": devName,
            "BLEUNLOCK_DEVICE_ID": devID,
            "BLEUNLOCK_DEVICE_RSSI": devRSSIStr
        ]

        let items = customScripts()
        if !items.isEmpty {
            let triggerEvent = ScriptTriggerEvent.from(arg: arg)
            let nowUp = ProcessInfo.processInfo.systemUptime
            for item in items where item.enabled {
                if let ev = triggerEvent, !item.triggers.contains(ev) {
                    continue
                }
                if item.cooldownSeconds > 0,
                   let lastRun = scriptLastTriggerUptime[item.id],
                   nowUp - lastRun < Double(item.cooldownSeconds) {
                    let remain = Int(ceil(Double(item.cooldownSeconds) - (nowUp - lastRun)))
                    AppLogger.shared.log(.system, "跳过脚本（冷却中，剩余 \(remain)s）：\(item.displayName)")
                    continue
                }
                scriptLastTriggerUptime[item.id] = nowUp
                let customArgs = ScriptArgumentParser.parse(
                    item.arguments,
                    event: arg,
                    rssi: rssiStr,
                    device: devName,
                    deviceID: devID
                )
                let finalArgs = customArgs.isEmpty ? defaultArguments : customArgs
                let url = URL(fileURLWithPath: (item.path as NSString).expandingTildeInPath)
                var itemEnv = env
                if !item.customEnv.isEmpty {
                    for (k, v) in ScriptEnvParser.parse(item.customEnv) {
                        itemEnv[k] = v
                    }
                }
                _ = launchTrackedScript(
                    url: url,
                    scriptId: item.id,
                    eventLabel: arg,
                    arguments: finalArgs,
                    extraEnvironment: itemEnv,
                    useLoginShell: item.useLoginShell,
                    timeoutSeconds: item.timeoutSeconds
                )
            }
        } else if let legacy = defaultLegacyScriptURL(),
                  FileManager.default.isExecutableFile(atPath: legacy.path) {
            _ = launchTrackedScript(
                url: legacy,
                scriptId: nil,
                eventLabel: arg,
                arguments: defaultArguments,
                extraEnvironment: env
            )
        }
    }

    func isRunning(_ app: ManagedMediaApp) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier).isEmpty
    }

    @discardableResult
    func runAppleScript(_ source: String, label: String) -> String? {
        guard let script = NSAppleScript(source: source) else {
            bleDebugLog("AppleScript compile failed for \(label)")
            return nil
        }

        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            bleDebugLog("AppleScript \(label) failed: \(error)")
            return nil
        }

        if let stringValue = result.stringValue {
            return stringValue
        }
        if result.descriptorType == typeSInt32 {
            return String(result.int32Value)
        }
        return nil
    }

    func automationPermissionStatus(for app: ManagedMediaApp, askUserIfNeeded: Bool) -> OSStatus {
        guard #available(macOS 10.14, *) else { return noErr }
        return BLEUnlockDeterminePermissionToAutomateBundleID(app.bundleIdentifier as CFString, askUserIfNeeded)
    }

    func hasAutomationPermission(for app: ManagedMediaApp) -> Bool {
        let status = automationPermissionStatus(for: app, askUserIfNeeded: false)
        if status == noErr {
            return true
        }

        if status == OSStatus(procNotFound) {
            return false
        }

        if #available(macOS 10.14, *) {
            let consentRequired = OSStatus(errAEEventWouldRequireUserConsent)
            let eventNotPermitted = OSStatus(errAEEventNotPermitted)
            let targetNotPermitted = OSStatus(errAETargetAddressNotPermitted)
            if status == consentRequired || status == eventNotPermitted || status == targetNotPermitted {
                return false
            }
        }

        bleDebugLog("Automation permission check for \(app.displayName) returned \(status)")
        return false
    }

    func requestAutomationPermissionsIfNeeded() {
        guard prefs.bool(forKey: "pauseItunes") else { return }

        for app in ManagedMediaApp.allCases where isRunning(app) && !hasAutomationPermission(for: app) {
            guard !automationPermissionPromptedApps.contains(app) else { continue }
            automationPermissionPromptedApps.insert(app)

            let status = automationPermissionStatus(for: app, askUserIfNeeded: true)
            if status == noErr {
                bleDebugLog("Automation permission granted for \(app.displayName)")
            } else {
                bleDebugLog("Automation permission request for \(app.displayName) returned \(status)")
            }
        }
    }

    func pauseScript(for app: ManagedMediaApp) -> String {
        switch app {
        case .music:
            return """
            tell application "Music"
                if player state is playing then
                    pause
                    return "paused"
                end if
                return "noop"
            end tell
            """
        case .quickTimePlayer:
            return """
            tell application "QuickTime Player"
                set didPause to false
                repeat with aDocument in documents
                    try
                        if playing of aDocument then
                            pause aDocument
                            set didPause to true
                        end if
                    end try
                end repeat
                if didPause then
                    return "paused"
                end if
                return "noop"
            end tell
            """
        case .spotify:
            return """
            tell application "Spotify"
                if player state is playing then
                    pause
                    return "paused"
                end if
                return "noop"
            end tell
            """
        case .safari:
            return """
            tell application "Safari"
                set pausedCount to 0
                repeat with aWindow in windows
                    repeat with aTab in tabs of aWindow
                        try
                            set tabResult to do JavaScript "
                                (() => {
                                    let paused = 0;
                                    for (const media of document.querySelectorAll('video, audio')) {
                                        if (!media.paused) {
                                            media.dataset.bleunlockPaused = '1';
                                            media.pause();
                                            paused += 1;
                                        }
                                    }
                                    return String(paused);
                                })();
                            " in aTab
                            set pausedCount to pausedCount + (tabResult as integer)
                        end try
                    end repeat
                end repeat
                return pausedCount as string
            end tell
            """
        }
    }

    func resumeScript(for app: ManagedMediaApp) -> String {
        switch app {
        case .music:
            return """
            tell application "Music"
                if player state is paused then
                    play
                    return "played"
                end if
                return "noop"
            end tell
            """
        case .quickTimePlayer:
            return """
            tell application "QuickTime Player"
                set didPlay to false
                repeat with aDocument in documents
                    try
                        if not playing of aDocument then
                            play aDocument
                            set didPlay to true
                        end if
                    end try
                end repeat
                if didPlay then
                    return "played"
                end if
                return "noop"
            end tell
            """
        case .spotify:
            return """
            tell application "Spotify"
                if player state is paused then
                    play
                    return "played"
                end if
                return "noop"
            end tell
            """
        case .safari:
            return """
            tell application "Safari"
                set resumedCount to 0
                repeat with aWindow in windows
                    repeat with aTab in tabs of aWindow
                        try
                            set tabResult to do JavaScript "
                                (() => {
                                    let resumed = 0;
                                    for (const media of document.querySelectorAll('video, audio')) {
                                        if (media.dataset.bleunlockPaused === '1') {
                                            delete media.dataset.bleunlockPaused;
                                            media.play();
                                            resumed += 1;
                                        }
                                    }
                                    return String(resumed);
                                })();
                            " in aTab
                            set resumedCount to resumedCount + (tabResult as integer)
                        end try
                    end repeat
                end repeat
                return resumedCount as string
            end tell
            """
        }
    }

    func didPauseMediaApp(_ app: ManagedMediaApp, result: String?) -> Bool {
        guard let result else { return false }
        switch app {
        case .safari:
            return (Int(result.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        default:
            return result == "paused"
        }
    }

    func didResumeMediaApp(_ app: ManagedMediaApp, result: String?) -> Bool {
        guard let result else { return false }
        switch app {
        case .safari:
            return (Int(result.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        default:
            return result == "played"
        }
    }

    func pauseNowPlaying() {
        guard prefs.bool(forKey: "pauseItunes") else { return }

        mediaControlQueue.async {
            self.pausedMediaAppsLock.lock()
            self.pausedMediaApps.removeAll()
            self.pausedMediaAppsLock.unlock()
            for app in ManagedMediaApp.allCases {
                guard self.isRunning(app) else { continue }
                guard self.hasAutomationPermission(for: app) else { continue }
                let result = self.runAppleScript(self.pauseScript(for: app), label: "pause \(app.displayName)")
                if self.didPauseMediaApp(app, result: result) {
                    self.pausedMediaAppsLock.lock()
                    self.pausedMediaApps.insert(app)
                    self.pausedMediaAppsLock.unlock()
                    bleDebugLog("Paused \(app.displayName)")
                }
            }
        }
    }
    
    func playNowPlaying() {
        guard prefs.bool(forKey: "pauseItunes") else { return }
        mediaControlQueue.asyncAfter(deadline: .now() + 0.5) {
            self.pausedMediaAppsLock.lock()
            let appsToResume = self.pausedMediaApps
            self.pausedMediaApps.removeAll()
            self.pausedMediaAppsLock.unlock()
            guard !appsToResume.isEmpty else { return }

            for app in ManagedMediaApp.allCases where appsToResume.contains(app) && self.isRunning(app) {
                guard self.hasAutomationPermission(for: app) else { continue }
                let result = self.runAppleScript(self.resumeScript(for: app), label: "resume \(app.displayName)")
                if self.didResumeMediaApp(app, result: result) {
                    bleDebugLog("Resumed \(app.displayName)")
                }
            }
        }
    }

    func lockOrSaveScreenAsync() {
        DispatchQueue.main.async {
            self.lockOrSaveScreen()
        }
    }

    func lockOrSaveScreen() {
        if prefs.bool(forKey: "screensaver") {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"))
        } else {
            if SACLockScreenImmediate() != 0 {
                bleDebugLog("Failed to lock screen")
            }
            if prefs.bool(forKey: "sleepDisplay") {
                bleDebugLog("sleep display")
                sleepDisplay()
            }
        }
    }

    func updatePresence(shouldUnlock: Bool, shouldLock: Bool, reason: String, device: UUID?, deviceRSSI: Int?) {
        let devLabel = device.map { effectiveDisplayTitle(for: $0) } ?? "aggregate"
        AppLogger.shared.log(.bluetooth, "接近状态变化：shouldUnlock=\(shouldUnlock), shouldLock=\(shouldLock), reason=\(reason), device=\(devLabel), rssi=\(deviceRSSI.map { "\($0) dBm" } ?? "nil")", dedupWindow: 2)
        if manualLock && shouldLock {
            manualLock = false
            manualLockGraceUntil = 0
            if shouldUnlock {
                return
            }
        }

        // Lock takes precedence when both rules fire together. This is required
        // for "anyAway" with multiple monitored devices.
        if shouldLock {
            pendingUnlockDevice = nil
            pendingUnlockDeviceRSSI = nil
            pendingLockDevice = device
            pendingLockDeviceRSSI = deviceRSSI
            cancelUnlockTimers()
            startAutomaticLockChecks()
            manualLock = false
            manualLockGraceUntil = 0
        } else if shouldUnlock {
            pendingLockDevice = nil
            pendingLockDeviceRSSI = nil
            cancelAutomaticLockChecks()
            guard ble.hasStableUnlockEvidence() else { return }
            if ble.unlockRSSI != ble.UNLOCK_DISABLED {
                if let identifier = userNotificationID {
                    removeDeliveredNotification(identifier: identifier)
                    userNotificationID = nil
                }
                if let notification = userNotification {
                    NSUserNotificationCenter.default.removeDeliveredNotification(notification)
                    userNotification = nil
                }
                if displaySleep && !systemSleep && prefs.bool(forKey: "wakeOnProximity") {
                    pendingUnlockDevice = device
                    pendingUnlockDeviceRSSI = deviceRSSI
                    let now = Date().timeIntervalSince1970
                    if now - lastDisplayWakeRequestAt >= minimumWakeRequestInterval {
                        bleDebugLog("Waking display")
                        lastDisplayWakeRequestAt = now
                        wakeDisplay()
                    } else {
                        bleDebugLog("Skipping wake display retry while display wake is still pending")
                    }
                }
                tryUnlockScreen(device: device, deviceRSSI: deviceRSSI)
            }
        } else {
            pendingLockDevice = nil
            pendingLockDeviceRSSI = nil
            cancelAutomaticLockChecks()
        }
    }

    func cancelAutomaticLockChecks() {
        automaticLockTimer?.invalidate()
        automaticLockTimer = nil
        cancelPreLockCountdownIfNeeded()
    }

    func startAutomaticLockChecks() {
        guard automaticLockTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.evaluateAutomaticLock()
        }
        automaticLockTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        evaluateAutomaticLock()
    }

    private func executeConfirmedAutomaticLock(reason: ProximityLockReason, device: UUID?, deviceRSSI: Int?) {
        preLockCountdownActive = false
        pendingLockDevice = nil
        pendingLockDeviceRSSI = nil
        cancelAutomaticLockChecks()
        pauseNowPlaying()
        muteAudioIfConfigured()
        lockOrSaveScreen()
        notifyUser(reason.rawValue)
        runScript(reason.rawValue, device: device, deviceRSSI: deviceRSSI)
        recordActivity(reason == .lost ? .lockedSignalLost : .lockedAway, device: device, rssi: deviceRSSI)
    }

    func evaluateAutomaticLock() {
        guard !systemSleep, !manualLock, ble.shouldLock,
              ble.lockRSSI != ble.LOCK_DISABLED, !isScreenLocked() else {
            pendingLockDevice = nil
            pendingLockDeviceRSSI = nil
            cancelAutomaticLockChecks()
            return
        }
        // Reconcile wall-clock pause expiration before evaluating auto-lock.
        syncAutoLockPauseExpiration()
        // Defer automatic lock when user explicitly paused auto-lock, outside schedule, snoozed a countdown,
        // is on a trusted Wi-Fi network, is in an active call, or is presenting/watching fullscreen video.
        if autoLockPaused {
            AppLogger.shared.log(.lock, "暂缓锁屏：自动锁屏当前处于暂停状态", dedupWindow: 15)
            cancelPreLockCountdownIfNeeded()
            return
        }
        let schedule = autoLockSchedule()
        if !schedule.isActive(at: Date()) {
            AppLogger.shared.log(.lock, "暂缓锁屏：当前不在自动锁屏生效时段内（\(schedule.formattedRange)）", dedupWindow: 30)
            cancelPreLockCountdownIfNeeded()
            return
        }
        if ProcessInfo.processInfo.systemUptime < preLockSnoozeUntil {
            let rem = Int(ceil(preLockSnoozeUntil - ProcessInfo.processInfo.systemUptime))
            AppLogger.shared.log(.lock, "暂缓锁屏：手动取消倒计时后的冷静期（剩余 \(rem)s）", dedupWindow: 15)
            cancelPreLockCountdownIfNeeded()
            return
        }
        if let ssid = activeTrustedWiFiSSID() {
            AppLogger.shared.log(.lock, "暂缓锁屏：当前已连接受信任 Wi-Fi（\(ssid)）", dedupWindow: 15)
            cancelPreLockCountdownIfNeeded()
            return
        }
        if let appRule = activeAppLockGuardRule() {
            AppLogger.shared.log(.lock, "暂缓锁屏：应用白名单命中「\(appRule.appName)」（\(appRule.matchMode.rawValue)）", dedupWindow: 15)
            cancelPreLockCountdownIfNeeded()
            return
        }
        if isPreventLockDuringCallEnabled(), let media = activeCallMediaDescription() {
            AppLogger.shared.log(.lock, "暂缓锁屏：检测到通话设备占用（\(media)）", dedupWindow: 15)
            cancelPreLockCountdownIfNeeded()
            return
        }
        if prefs.bool(forKey: preventLockDuringPresentationKey),
           let assertion = activeDisplaySleepAssertion() {
            AppLogger.shared.log(.lock, "暂缓锁屏：检测到防休眠断言 \(assertion.processName)（\(assertion.assertionName)）", dedupWindow: 15)
            cancelPreLockCountdownIfNeeded()
            return
        }
        // Countdown HUD is already running; wait for it to finish or cancel.
        if preLockCountdownActive {
            return
        }

        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                         eventType: CGEventType(rawValue: UInt32.max)!)
        let protectWhileActive = prefs.bool(forKey: "preventLockWhileActive")
        if let reason = ble.automaticLockReason(idleSeconds: idle, protectWhileActive: protectWhileActive) {
            let device = pendingLockDevice
            let deviceRSSI = pendingLockDeviceRSSI
            let countdownSecs = preLockCountdownSeconds()
            AppLogger.shared.log(.lock, "满足自动锁屏条件（原因=\(reason.rawValue), 空闲=\(Int(idle))s, 倒计时=\(isPreLockCountdownEnabled() ? "\(countdownSecs)s" : "关")）")
            if isPreLockCountdownEnabled(), #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                preLockCountdownActive = true
                ui.showPreLockCountdown(
                    seconds: countdownSecs,
                    onCancel: { [weak self] in
                        guard let self = self else { return }
                        self.preLockCountdownActive = false
                        let snoozeSecs = self.preLockSnoozeSeconds()
                        self.preLockSnoozeUntil = ProcessInfo.processInfo.systemUptime + Double(snoozeSecs)
                        AppLogger.shared.log(.lock, "用户取消了锁屏倒计时，暂缓自动锁屏 \(snoozeSecs) 秒")
                        self.recordActivity(.lockCanceled, device: device, rssi: deviceRSSI)
                    },
                    onComplete: { [weak self] in
                        guard let self = self, self.preLockCountdownActive else { return }
                        self.syncAutoLockPauseExpiration()
                        guard !self.systemSleep, !self.manualLock, !self.autoLockPaused,
                              self.ble.shouldLock, !self.isScreenLocked() else {
                            self.preLockCountdownActive = false
                            AppLogger.shared.log(.lock, "倒计时结束时状态已变更，放弃锁屏")
                            return
                        }
                        if !self.autoLockSchedule().isActive(at: Date()) {
                            self.preLockCountdownActive = false
                            AppLogger.shared.log(.lock, "倒计时结束时不在生效时段内，放弃锁屏")
                            return
                        }
                        if let ssid = self.activeTrustedWiFiSSID() {
                            self.preLockCountdownActive = false
                            AppLogger.shared.log(.lock, "倒计时结束时已连接受信任 Wi-Fi（\(ssid)），放弃锁屏")
                            return
                        }
                        if let appRule = self.activeAppLockGuardRule() {
                            self.preLockCountdownActive = false
                            AppLogger.shared.log(.lock, "倒计时结束时命中应用白名单「\(appRule.appName)」，放弃锁屏")
                            return
                        }
                        if self.isPreventLockDuringCallEnabled(), let media = self.activeCallMediaDescription() {
                            self.preLockCountdownActive = false
                            AppLogger.shared.log(.lock, "倒计时结束时检测到通话占用（\(media)），放弃锁屏")
                            return
                        }
                        if self.prefs.bool(forKey: preventLockDuringPresentationKey),
                           let assertion = self.activeDisplaySleepAssertion() {
                            self.preLockCountdownActive = false
                            AppLogger.shared.log(.lock, "倒计时结束时检测到防休眠断言 \(assertion.processName)，放弃锁屏")
                            return
                        }
                        AppLogger.shared.log(.lock, "倒计时结束，执行锁屏（\(reason.rawValue)）")
                        self.executeConfirmedAutomaticLock(reason: reason, device: device, deviceRSSI: deviceRSSI)
                    }
                )
            } else {
                AppLogger.shared.log(.lock, "立即执行锁屏（\(reason.rawValue)）")
                executeConfirmedAutomaticLock(reason: reason, device: device, deviceRSSI: deviceRSSI)
            }
            return
        }
        if protectWhileActive && idle < ble.proximityTimeout && ble.automaticLockReason(idleSeconds: 999, protectWhileActive: false) != nil {
            AppLogger.shared.log(.lock, "暂缓锁屏：正在使用键鼠（空闲 \(Int(idle))s < 需 \(Int(ble.proximityTimeout))s）", dedupWindow: 10)
        }
        // Keep polling while an away timer is still accumulating, or while
        // activity protection is merely deferring an already-confirmed lock.
        // Otherwise cancel the timer; disabling signal-loss locking must not
        // leave a 1 Hz timer running forever.
        let hasPotentialReason = ble.automaticLockReason(idleSeconds: 0, protectWhileActive: false) != nil
        if !hasPotentialReason && !ble.hasFreshWeakEvidence() {
            AppLogger.shared.log(.lock, "弱信号条件已中断（无持续弱信号或广播间隔超时），停止锁屏轮询", dedupWindow: 10)
            pendingLockDevice = nil
            pendingLockDeviceRSSI = nil
            cancelAutomaticLockChecks()
        }
    }

    func fakeKeyStrokes(_ string: String) {
        let src = CGEventSource(stateID: .hidSystemState)
        // Send 20 characters per keyboard event. That seems to be the limit.
        let PER = 20
        let uniCharCount = string.utf16.count
        var strIndex = string.utf16.startIndex
        for offset in stride(from: 0, to: uniCharCount, by: PER) {
            let pressEvent = CGEvent(keyboardEventSource: src, virtualKey: 49, keyDown: true)
            let len = offset + PER < uniCharCount ? PER : uniCharCount - offset
            let buffer = UnsafeMutablePointer<UniChar>.allocate(capacity: len)
            for i in 0..<len {
                buffer[i] = string.utf16[strIndex]
                strIndex = string.utf16.index(after: strIndex)
            }
            pressEvent?.keyboardSetUnicodeString(stringLength: len, unicodeString: buffer)
            pressEvent?.post(tap: .cghidEventTap)
            CGEvent(keyboardEventSource: src, virtualKey: 49, keyDown: false)?.post(tap: .cghidEventTap)
            buffer.deallocate()
        }
        
        // Return key
        CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: false)?.post(tap: .cghidEventTap)
    }

    func sendEscapeKey() {
        let src = CGEventSource(stateID: .hidSystemState)
        CGEvent(keyboardEventSource: src, virtualKey: 0x35, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: src, virtualKey: 0x35, keyDown: false)?.post(tap: .cghidEventTap)
    }

    /// Harmless input event used to nudge the lock screen so that Apple Watch
    /// offers to unlock it. Synthetic mouse moves (both a one-pixel nudge and
    /// a larger shake) did not trigger Apple Watch unlock in testing, while a
    /// key event does, so this sends Escape.
    func sendWakeInputEvent() {
        sendEscapeKey()
    }

    func isScreenLocked() -> Bool {
        if let dict = CGSessionCopyCurrentDictionary() as? [String : Any] {
            if let locked = dict["CGSSessionScreenIsLocked"] as? Int {
                return locked == 1
            }
        }
        return false
    }

    func recentlyWoke() -> Bool {
        Date().timeIntervalSince1970 - lastWakeAt < 5
    }

    func conservativeWakeUnlockNeeded() -> Bool {
        guard recentlyWoke() else { return false }
        let now = Date().timeIntervalSince1970
        let sleepReference = max(lastSystemSleepStartedAt, lastScreensaverStartedAt)
        guard sleepReference > 0 else { return false }
        return now - sleepReference >= conservativeWakeSleepThreshold
    }
    
    func currentProximityUnlockMode() -> ProximityUnlockMode {
        ProximityUnlockMode.from(
            wakeWithoutUnlocking: prefs.bool(forKey: "wakeWithoutUnlocking"),
            triggerWatchUnlock: prefs.bool(forKey: "triggerWatchUnlock"),
            adaptiveWatchFallback: prefs.bool(forKey: adaptiveUnlockFallbackKey)
        )
    }

    func adaptiveWatchFallbackSeconds() -> Int {
        AdaptiveUnlockPolicy.clampedFallbackDelay(prefs.integer(forKey: adaptiveWatchFallbackSecondsKey))
    }

    func tryUnlockScreen(retryCount: Int = 0, device: UUID? = nil, deviceRSSI: Int? = nil) {
        if ProcessInfo.processInfo.systemUptime < manualLockGraceUntil {
            AppLogger.shared.log(.lock, "手动锁屏缓冲期内，跳过自动解锁", dedupWindow: 5)
            return
        }
        guard !manualLock else { return }
        guard ble.presence else { return }
        guard ble.hasStableUnlockEvidence() else { return }
        guard ble.unlockRSSI != ble.UNLOCK_DISABLED else { return }
        guard !systemSleep else { return }
        guard !displaySleep else { return }
        let unlockMode = currentProximityUnlockMode()
        guard unlockMode != .wakeOnly else { return }
        let triggerWatchUnlock = unlockMode.usesWatchUnlock
        // Repeated close observations must not postpone queued input indefinitely.
        guard wakeUnlockTimer == nil, postUnlockRetryTimer == nil else { return }
        guard checkAccessibility(showPrompt: false) else {
            startPermissionRecovery(promptAccessibility: false)
            return
        }
        let recentlyWoke = recentlyWoke()
        let conservativeWakeUnlock = conservativeWakeUnlockNeeded()

        if inScreensaver && !recentlyWoke && retryCount == 0 {
            // Only dismiss a live screensaver outside the fragile wake window.
            if triggerWatchUnlock {
                // Counted and throttled like every other Watch-unlock input.
                triggerWatchUnlockInput(retryCount: retryCount, device: device, deviceRSSI: deviceRSSI)
                return
            }
            sendEscapeKey()
            scheduleWakeUnlock(after: screensaverEscapeRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
            return
        } else if inScreensaver && recentlyWoke {
            bleDebugLog("Skipping Escape key during wake recovery")
        }

        guard isScreenLocked() else {
            if (recentlyWoke || inScreensaver) && retryCount < wakeUnlockMaxRetries {
                scheduleWakeUnlock(after: wakeUnlockRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
            }
            return
        }

        if triggerWatchUnlock {
            triggerWatchUnlockInput(retryCount: retryCount, device: device, deviceRSSI: deviceRSSI)
            return
        }

        let unlockDelay = conservativeWakeUnlock ? conservativeWakeUnlockDelay : (recentlyWoke ? 0.75 : 0.5)
        wakeUnlockTimer?.invalidate()
        wakeUnlockTimer = Timer.scheduledTimer(withTimeInterval: unlockDelay, repeats: false, block: { [weak self] _ in
            guard let self = self else { return }
            self.wakeUnlockTimer = nil
            guard !self.manualLock, !self.systemSleep, !self.displaySleep,
                  self.ble.presence, self.ble.hasStableUnlockEvidence(),
                  self.ble.unlockRSSI != self.ble.UNLOCK_DISABLED,
                  self.currentProximityUnlockMode() == .password,
                  self.checkAccessibility(showPrompt: false) else { return }
            guard self.isScreenLocked() else {
                if (recentlyWoke || self.inScreensaver) && retryCount < self.wakeUnlockMaxRetries {
                    self.scheduleWakeUnlock(after: self.wakeUnlockRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
                }
                return
            }
            self.performPasswordUnlock(
                retryCount: retryCount,
                device: device,
                deviceRSSI: deviceRSSI,
                recentlyWoke: recentlyWoke,
                conservativeWakeUnlock: conservativeWakeUnlock,
                isAdaptiveFallback: false
            )
        })
    }

    func performPasswordUnlock(
        retryCount: Int,
        device: UUID?,
        deviceRSSI: Int?,
        recentlyWoke: Bool,
        conservativeWakeUnlock: Bool,
        isAdaptiveFallback: Bool
    ) {
        guard let password = fetchPassword(warn: !isAdaptiveFallback) else { return }
        if isAdaptiveFallback {
            // Clear Watch trigger timestamp before typing password so onUnlock()
            // will not duplicate the unlocked activity/script/media actions.
            lastWatchUnlockTriggerAt = 0
        }
        unlockedAt = Date().timeIntervalSince1970
        fakeKeyStrokes(password)
        playNowPlaying()
        runScript("unlocked", device: device, deviceRSSI: deviceRSSI)
        recordActivity(.unlocked, device: device, rssi: deviceRSSI)

        if isAdaptiveFallback {
            guard retryCount < 2 else { return }
            postUnlockRetryTimer?.invalidate()
            postUnlockRetryTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false, block: { [weak self] _ in
                guard let self = self else { return }
                self.postUnlockRetryTimer = nil
                guard !self.manualLock, !self.systemSleep, !self.displaySleep,
                      self.ble.presence, self.ble.hasStableUnlockEvidence(),
                      self.ble.unlockRSSI != self.ble.UNLOCK_DISABLED,
                      self.currentProximityUnlockMode() == .adaptive,
                      self.checkAccessibility(showPrompt: false),
                      self.isScreenLocked() else { return }
                self.performPasswordUnlock(
                    retryCount: retryCount + 1,
                    device: device,
                    deviceRSSI: deviceRSSI,
                    recentlyWoke: recentlyWoke,
                    conservativeWakeUnlock: conservativeWakeUnlock,
                    isAdaptiveFallback: true
                )
            })
            return
        }

        // On wake, the first attempt can land before the login UI is fully ready.
        if (recentlyWoke || inScreensaver) && retryCount < wakeUnlockMaxRetries {
            postUnlockRetryTimer?.invalidate()
            let retryDelay = conservativeWakeUnlock ? 2.0 : 1.5
            postUnlockRetryTimer = Timer.scheduledTimer(withTimeInterval: retryDelay, repeats: false, block: { [weak self] _ in
                guard let self = self else { return }
                self.postUnlockRetryTimer = nil
                guard self.isScreenLocked() else { return }
                self.scheduleWakeUnlock(after: self.wakeUnlockRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
            })
        }
    }

    /// "Apple Watch" or "Adaptive (Watch → Password)": send harmless input
    /// events so the lock screen notices user activity and Apple Watch can
    /// unlock the Mac. In Adaptive mode, if the screen remains locked after
    /// the Watch grace window expires, automatically fall back to typing the
    /// saved Keychain password.
    func triggerWatchUnlockInput(retryCount: Int, device: UUID?, deviceRSSI: Int?) {
        let now = Date().timeIntervalSince1970
        let unlockMode = currentProximityUnlockMode()
        let sessionWindow = unlockMode == .adaptive
            ? max(watchUnlockSessionWindow, TimeInterval(adaptiveWatchFallbackSeconds()) + 6.0)
            : watchUnlockSessionWindow
        if now - lastWatchUnlockTriggerAt >= sessionWindow {
            watchUnlockAttempts = 0
            watchUnlockSessionStartedAt = 0
            watchFallbackTriggeredForSession = false
            watchFallbackTimer?.invalidate()
            watchFallbackTimer = nil
        }
        guard !watchFallbackTriggeredForSession else { return }
        if watchUnlockAttempts >= watchUnlockMaxAttempts {
            if unlockMode == .adaptive && watchFallbackTimer == nil {
                scheduleWatchFallbackCheck(device: device, deviceRSSI: deviceRSSI)
            }
            return
        }

        if inScreensaver && recentlyWoke() {
            bleDebugLog("Skipping Escape key during wake recovery")
            if retryCount < wakeUnlockMaxRetries {
                scheduleWakeUnlock(after: watchUnlockRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
            }
            return
        }

        // Several paths (presence, display wake, retries) can land here; keep
        // at most one input event per retry interval.
        let sinceLast = now - lastWatchUnlockTriggerAt
        if sinceLast < watchUnlockRetryDelay {
            scheduleWakeUnlock(after: watchUnlockRetryDelay - sinceLast, retryCount: retryCount, device: device, deviceRSSI: deviceRSSI)
            return
        }

        bleDebugLog("Sending input event to trigger Apple Watch unlock")
        if watchUnlockAttempts == 0 || watchUnlockSessionStartedAt == 0 {
            watchUnlockSessionStartedAt = now
        }
        watchUnlockAttempts += 1
        lastWatchUnlockTriggerAt = now
        sendWakeInputEvent()
        if unlockMode == .adaptive {
            scheduleWatchFallbackCheck(device: device, deviceRSSI: deviceRSSI)
        }
        if watchUnlockAttempts < watchUnlockMaxAttempts {
            // tryUnlockScreen re-checks isScreenLocked() and stops once unlocked.
            scheduleWakeUnlock(after: watchUnlockRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
        }
    }

    func scheduleWatchFallbackCheck(device: UUID?, deviceRSSI: Int?) {
        guard currentProximityUnlockMode() == .adaptive, !watchFallbackTriggeredForSession else { return }
        let now = Date().timeIntervalSince1970
        let elapsed = watchUnlockSessionStartedAt > 0 ? max(0, now - watchUnlockSessionStartedAt) : 0
        let decision = AdaptiveUnlockPolicy.evaluateFallback(
            mode: .adaptive,
            screenLocked: isScreenLocked(),
            elapsedSinceFirstWatchTrigger: elapsed,
            fallbackDelaySeconds: adaptiveWatchFallbackSeconds(),
            hasStoredPassword: hasStoredPassword(),
            alreadyFellBack: watchFallbackTriggeredForSession
        )
        switch decision {
        case .waitForWatch(let remaining):
            guard watchFallbackTimer == nil else { return }
            watchFallbackTimer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false, block: { [weak self] _ in
                guard let self = self else { return }
                self.watchFallbackTimer = nil
                self.evaluateWatchFallbackNow(device: device, deviceRSSI: deviceRSSI)
            })
        case .fallbackToPassword, .skipNoPassword:
            evaluateWatchFallbackNow(device: device, deviceRSSI: deviceRSSI)
        case .stop:
            break
        }
    }

    func evaluateWatchFallbackNow(device: UUID?, deviceRSSI: Int?) {
        guard !manualLock, !systemSleep, !displaySleep,
              ble.presence, ble.hasStableUnlockEvidence(),
              ble.unlockRSSI != ble.UNLOCK_DISABLED,
              checkAccessibility(showPrompt: false) else { return }
        let now = Date().timeIntervalSince1970
        let elapsed = watchUnlockSessionStartedAt > 0 ? max(0, now - watchUnlockSessionStartedAt) : 0
        let delaySec = adaptiveWatchFallbackSeconds()
        let decision = AdaptiveUnlockPolicy.evaluateFallback(
            mode: currentProximityUnlockMode(),
            screenLocked: isScreenLocked(),
            elapsedSinceFirstWatchTrigger: elapsed,
            fallbackDelaySeconds: delaySec,
            hasStoredPassword: hasStoredPassword(),
            alreadyFellBack: watchFallbackTriggeredForSession
        )
        switch decision {
        case .stop:
            return
        case .waitForWatch(let remaining):
            watchFallbackTimer?.invalidate()
            watchFallbackTimer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false, block: { [weak self] _ in
                guard let self = self else { return }
                self.watchFallbackTimer = nil
                self.evaluateWatchFallbackNow(device: device, deviceRSSI: deviceRSSI)
            })
        case .skipNoPassword:
            watchFallbackTriggeredForSession = true
            AppLogger.shared.log(.lock, "Apple Watch 未在 \(delaySec) 秒内解锁，但尚未保存解锁密码，已跳过密码回退", dedupWindow: 10)
        case .fallbackToPassword:
            watchFallbackTriggeredForSession = true
            wakeUnlockTimer?.invalidate()
            wakeUnlockTimer = nil
            AppLogger.shared.log(.lock, "Apple Watch 未在 \(delaySec) 秒内解锁，已自动回退为密码解锁")
            performPasswordUnlock(
                retryCount: 0,
                device: device,
                deviceRSSI: deviceRSSI,
                recentlyWoke: recentlyWoke(),
                conservativeWakeUnlock: conservativeWakeUnlockNeeded(),
                isAdaptiveFallback: true
            )
        }
    }

    func resetWatchUnlockAttempts() {
        watchUnlockAttempts = 0
        lastWatchUnlockTriggerAt = 0
        watchUnlockSessionStartedAt = 0
        watchFallbackTriggeredForSession = false
    }

    func cancelUnlockTimers() {
        wakeUnlockTimer?.invalidate()
        wakeUnlockTimer = nil
        postUnlockRetryTimer?.invalidate()
        postUnlockRetryTimer = nil
        watchFallbackTimer?.invalidate()
        watchFallbackTimer = nil
    }

    func cancelAllWakeTimers() {
        systemWakeTimer?.invalidate()
        systemWakeTimer = nil
        cancelUnlockTimers()
    }

    /// Complete the work that normally runs about one second after system wake.
    ///
    /// A fast screen unlock can arrive before `systemWakeTimer` fires. If that
    /// unlock path merely cancels every wake-related timer, monitoring remains
    /// suspended forever. This method is idempotent and can be called from both
    /// the timer and the unlock notification.
    func completeSystemWakeRecovery() {
        let hadPendingWork = systemWakeTimer != nil || systemSleep || ble.monitoringSuspended
        systemWakeTimer?.invalidate()
        systemWakeTimer = nil
        guard hadPendingWork else { return }

        bleDebugLog("complete system wake recovery")
        systemSleep = false
        applyDockIconVisibility()
        ble.resumeMonitoringAfterSystemWake()
        lastWakeAt = Date().timeIntervalSince1970
    }

    func completePendingSystemWakeRecoveryIfNeeded() {
        guard systemWakeTimer != nil || systemSleep || ble.monitoringSuspended else { return }
        completeSystemWakeRecovery()
    }

    func scheduleWakeUnlock(after delay: TimeInterval, retryCount: Int = 0, device: UUID? = nil, deviceRSSI: Int? = nil) {
        wakeUnlockTimer?.invalidate()
        wakeUnlockTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false, block: { [weak self] _ in
            guard let self = self else { return }
            self.wakeUnlockTimer = nil
            self.tryUnlockScreen(retryCount: retryCount, device: device, deviceRSSI: deviceRSSI)
        })
    }

    @objc func onDisplayWake() {
        bleDebugLog("display wake")
        //unlockedAt = Date().timeIntervalSince1970
        displaySleep = false
        lastWakeAt = Date().timeIntervalSince1970
        lastDisplayWakeRequestAt = 0
        let device = pendingUnlockDevice
        let deviceRSSI = pendingUnlockDeviceRSSI
        pendingUnlockDevice = nil
        pendingUnlockDeviceRSSI = nil
        scheduleWakeUnlock(after: 0.75, device: device, deviceRSSI: deviceRSSI)
    }

    @objc func onDisplaySleep() {
        bleDebugLog("display sleep")
        pendingUnlockDevice = nil
        pendingUnlockDeviceRSSI = nil
        displaySleep = true
        cancelUnlockTimers()
        resetWatchUnlockAttempts()
        // Do not cancel systemWakeTimer here. It owns the BLE monitoring
        // resume path and the Dock icon restoration. If display sleep happens
        // while wake recovery is still pending, complete it immediately so the
        // later timer cannot schedule an unlock attempt after the display is off.
        if systemWakeTimer != nil {
            completeSystemWakeRecovery()
        }
    }

    @objc func onSystemWake() {
        bleDebugLog("system wake")
        syncAutoLockPauseExpiration()
        systemWakeTimer?.invalidate()
        systemWakeTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false, block: { [weak self] _ in
            guard let self = self else { return }
            bleDebugLog("delayed system wake job")
            self.syncAutoLockPauseExpiration()
            self.completeSystemWakeRecovery()
            self.scheduleWakeUnlock(after: 1.0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.evaluateActiveWiFiProfile(showToast: true)
            }
        })
    }
    
    @objc func onSystemSleep() {
        bleDebugLog("system sleep")
        pendingUnlockDevice = nil
        pendingUnlockDeviceRSSI = nil
        pendingLockDevice = nil
        pendingLockDeviceRSSI = nil
        systemSleep = true
        lastSystemSleepStartedAt = Date().timeIntervalSince1970
        cancelPreLockCountdownIfNeeded()
        cancelAllWakeTimers()
        resetWatchUnlockAttempts()
        cancelAutomaticLockChecks()
        ble.suspendMonitoringForSystemSleep()
        // Set activation policy to regular, so the CBCentralManager can scan for peripherals
        // when the Bluetooth will become on again.
        // This enables Dock icon but the screen is off anyway.
        NSApp.setActivationPolicy(.regular)
        exportExternalStatusIfNeeded(force: true)
    }

    @objc func onScreenLocked() {
        bleDebugLog("screen locked")
        cancelUnlockTimers()
        resetWatchUnlockAttempts()
        cancelPreLockCountdownIfNeeded()
        exportExternalStatusIfNeeded(force: true)
    }

    @objc func onUnlock() {
        let unlockedDevice = pendingUnlockDevice
        let unlockedDeviceRSSI = pendingUnlockDeviceRSSI
        let unlockMode = currentProximityUnlockMode()
        let triggeredByWatchUnlock = lastWatchUnlockTriggerAt > 0
            && (Date().timeIntervalSince1970 - lastWatchUnlockTriggerAt) <= 25.0
        pendingUnlockDevice = nil
        pendingUnlockDeviceRSSI = nil
        cancelUnlockTimers()
        resetWatchUnlockAttempts()
        // The system can unlock before the delayed wake-recovery timer fires.
        // Finish that recovery now instead of cancelling it; otherwise BLE
        // monitoring stays suspended until the app is restarted.
        completePendingSystemWakeRecoveryIfNeeded()
        inScreensaver = false
        lastSystemSleepStartedAt = 0
        lastScreensaverStartedAt = 0
        if triggeredByWatchUnlock {
            unlockedAt = Date().timeIntervalSince1970
            recordActivity(.unlocked, device: unlockedDevice, rssi: unlockedDeviceRSSI)
            runScript("unlocked", device: unlockedDevice, deviceRSSI: unlockedDeviceRSSI)
            playNowPlaying()
        }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: false, block: { [weak self] _ in
            guard let self = self else { return }
            bleDebugLog("onUnlock")
            if Date().timeIntervalSince1970 >= self.unlockedAt + 10 {
                let deviceNearby = self.ble.presence || self.ble.hasStableUnlockEvidence()
                let shouldEmitIntruded = self.ble.unlockRSSI != self.ble.UNLOCK_DISABLED
                    && unlockMode != .wakeOnly
                    && (!self.isIntrudedOnlyWhenAwayEnabled() || !deviceNearby)
                if shouldEmitIntruded {
                    self.recordActivity(.intruded)
                    self.runScript("intruded")
                    self.captureIntruderSnapshotIfEnabled()
                } else if self.ble.unlockRSSI != self.ble.UNLOCK_DISABLED && deviceNearby {
                    AppLogger.shared.log(.lock, "屏幕已手动/Watch 解锁，且监控设备就在附近，已跳过非蓝牙解锁告警")
                }
                self.playNowPlaying()
            }
        })
        manualLock = false
        manualLockGraceUntil = 0
        restoreAudioMuteIfNeeded()
        // A manual unlock must not be immediately undone just because the
        // device is still away. Wait for a fresh proximity/lock transition.
        pendingLockDevice = nil
        pendingLockDeviceRSSI = nil
        cancelAutomaticLockChecks()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: false, block: { [weak self] _ in
            self?.runAutomaticUpdateCheck()
        })
        exportExternalStatusIfNeeded(force: true)
    }

    @objc func onScreensaverStart() {
        bleDebugLog("screensaver start")
        inScreensaver = true
        lastScreensaverStartedAt = Date().timeIntervalSince1970
        exportExternalStatusIfNeeded(force: true)
    }

    @objc func onScreensaverStop() {
        bleDebugLog("screensaver stop")
        inScreensaver = false
        lastScreensaverStartedAt = 0
        exportExternalStatusIfNeeded(force: true)
    }

    func toggleMonitoredDevice(uuid: UUID) {
        var uuids = ble.monitoredUUIDs
        if uuids.contains(uuid) {
            uuids.remove(uuid)
        } else {
            uuids.insert(uuid)
        }
        saveMonitoredUUIDs(uuids)
        persistDeviceMACs()
        monitorDevices(uuids: uuids)
        scheduleWebDAVAutoBackupIfNeeded()
        // If legacy menu is open, move the toggled item in real time
        if deviceMenuIsOpen {
            moveDeviceInMenu(uuid: uuid, nowMonitored: uuids.contains(uuid))
        }
    }

    @objc func toggleDeviceCheckbox(_ sender: NSButton) {
        guard let rawValue = sender.identifier?.rawValue, let uuid = UUID(uuidString: rawValue) else { return }
        toggleMonitoredDevice(uuid: uuid)
    }

    func monitorDevice(uuid: UUID) {
        monitorDevices(uuids: Set([uuid]))
    }

    func monitorDevices(uuids: Set<UUID>) {
        connected = false
        statusItem.button?.image = NSImage(named: "StatusBarDisconnected")
        ble.startMonitor(uuids: uuids)
        refreshDeviceMenuSelectionStates()
        refreshSettingsMenus()
        updateMonitorStatusItems()
        performDeviceMenuReorder()
    }

    func errorModal(_ msg: String, info: String? = nil) {
        let alert = NSAlert()
        alert.messageText = msg
        alert.informativeText = info ?? ""
        alert.window.title = "BLEUnlock"
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func infoModal(_ msg: String, info: String? = nil) {
        let alert = NSAlert()
        alert.messageText = msg
        alert.informativeText = info ?? ""
        alert.window.title = "BLEUnlock"
        alert.addButton(withTitle: t("ok"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func showPauseNowPlayingNoticeIfNeeded() {
        guard !prefs.bool(forKey: pauseNowPlayingNoticeShownKey) else { return }

        let alert = NSAlert()
        alert.messageText = "Pause Now Playing Setup"
        alert.informativeText = """
        BLEUnlock can pause Music, QuickTime Player, Spotify, and Safari when your Mac locks.

        macOS may ask you to allow BLEUnlock to control those apps. Safari also requires enabling:
        Develop > Allow JavaScript from Apple Events
        """
        alert.window.title = "BLEUnlock"
        alert.addButton(withTitle: t("ok"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()

        prefs.set(true, forKey: pauseNowPlayingNoticeShownKey)
    }

    func keychainQuery(service: String) -> [String: Any] {
        [
            String(kSecClass): kSecClassGenericPassword,
            String(kSecAttrAccount): NSUserName(),
            String(kSecAttrService): service,
        ]
    }

    func currentKeychainServiceIdentifier() -> String {
        Bundle.main.bundleIdentifier ?? currentAppBundleIdentifier
    }

    func keychainServiceIdentifiersForLookup() -> [String] {
        [currentKeychainServiceIdentifier()] + legacyMainBundleIdentifiers
    }

    func retrievePasswordData(service: String) -> (status: OSStatus, data: Data?) {
        var query = keychainQuery(service: service)
        query[String(kSecReturnData)] = kCFBooleanTrue!
        query[String(kSecMatchLimit)] = kSecMatchLimitOne

        var item: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        return (status, item as? Data)
    }
    
    /// Check whether a password entry exists in Keychain using attributes only
    /// (never reads secret data, so it will not trigger a Keychain auth prompt).
    func hasStoredPassword() -> Bool {
        for service in keychainServiceIdentifiersForLookup() {
            var query = keychainQuery(service: service)
            query[String(kSecReturnAttributes)] = kCFBooleanTrue!
            query[String(kSecMatchLimit)] = kSecMatchLimitOne
            let status = SecItemCopyMatching(query as CFDictionary, nil)
            if status == errSecSuccess {
                return true
            }
        }
        return false
    }

    func updatePasswordMenuItem() {
        let configured = hasStoredPassword()
        setPasswordMenuItem?.title = configured ? t("set_password_configured") : t("set_password")
        notifyModernUI()
    }

    func deleteStoredPassword() {
        for service in keychainServiceIdentifiersForLookup() {
            let query = keychainQuery(service: service)
            SecItemDelete(query as CFDictionary)
        }
        updatePasswordMenuItem()
    }

    func storePassword(_ password: String) {
        guard let pw = password.data(using: .utf8) else {
            errorModal("Failed to encode password")
            return
        }
        
        let deleteQuery = keychainQuery(service: currentKeychainServiceIdentifier())
        SecItemDelete(deleteQuery as CFDictionary)

        let query: [String: Any] = [
            String(kSecClass): kSecClassGenericPassword,
            String(kSecAttrAccount): NSUserName(),
            String(kSecAttrService): currentKeychainServiceIdentifier(),
            String(kSecAttrLabel): "BLEUnlock",
            String(kSecAttrAccessible): kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            String(kSecValueData): pw,
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            let err = SecCopyErrorMessageString(status, nil)
            errorModal("Failed to store password to Keychain", info: err as String? ?? "Status \(status)")
            return
        }
        updatePasswordMenuItem()
    }

    func fetchPassword(warn: Bool = false) -> String? {
        var lastFailureStatus: OSStatus?

        for service in keychainServiceIdentifiersForLookup() {
            let result = retrievePasswordData(service: service)
            if result.status == errSecItemNotFound {
                continue
            }
            guard result.status == errSecSuccess else {
                lastFailureStatus = result.status
                continue
            }
            guard let data = result.data else {
                errorModal("Failed to convert password")
                return nil
            }
            guard let password = String(data: data, encoding: .utf8) else {
                errorModal("Stored password is unreadable", info: "The Keychain item may be corrupted. Please set the password again.")
                return nil
            }

            if service != currentKeychainServiceIdentifier() {
                storePassword(password)
            }
            return password
        }

        if let status = lastFailureStatus {
            let info = SecCopyErrorMessageString(status, nil)
            errorModal("Failed to retrieve password", info: info as String? ?? "Status \(status)")
            return nil
        }

        bleDebugLog("Password is not stored")
        if warn {
            errorModal(t("password_not_set"))
        }
        return nil
    }

    func migrateLegacyDefaultsIfNeeded() {
        guard !prefs.bool(forKey: legacyBundleIDMigrationKey) else { return }

        for legacyBundleIdentifier in legacyMainBundleIdentifiers {
            guard let legacyDefaults = UserDefaults(suiteName: legacyBundleIdentifier),
                  let legacyDomain = legacyDefaults.persistentDomain(forName: legacyBundleIdentifier) else {
                continue
            }

            for (key, value) in legacyDomain where prefs.object(forKey: key) == nil {
                prefs.set(value, forKey: key)
            }
        }

        prefs.set(true, forKey: legacyBundleIDMigrationKey)
    }

    func legacyLauncherBundleIdentifiers() -> [String] {
        legacyMainBundleIdentifiers.map { $0 + launcherBundleIDSuffix }
    }

    func disableLegacyLoginItems() {
        for legacyLauncherBundleIdentifier in legacyLauncherBundleIdentifiers() {
            _ = SMLoginItemSetEnabled(legacyLauncherBundleIdentifier as CFString, false)
            if #available(macOS 13.0, *) {
                let service = SMAppService.loginItem(identifier: legacyLauncherBundleIdentifier)
                try? service.unregister()
            }
        }
    }

    func migrateLegacyAppDataIfNeeded() {
        migrateLegacyDefaultsIfNeeded()
    }
    
    @objc func askPassword() {
        if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
            ui.openPasswordDialog()
            return
        }
        let alreadySet = hasStoredPassword()
        let msg = NSAlert()
        msg.addButton(withTitle: t("ok"))
        msg.addButton(withTitle: t("cancel"))
        if alreadySet {
            msg.addButton(withTitle: t("clear_password"))
            msg.messageText = t("password_already_set_title")
            msg.informativeText = t("password_already_set_info")
        } else {
            msg.messageText = t("enter_password")
            msg.informativeText = t("password_info")
        }
        msg.window.title = "BLEUnlock"

        let txt = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        if alreadySet {
            txt.placeholderString = t("password_already_set_placeholder")
        }
        msg.accessoryView = txt
        msg.window.initialFirstResponder = txt
        NSApp.activate(ignoringOtherApps: true)
        let response = msg.runModal()
        
        if response == .alertFirstButtonReturn {
            let pw = txt.stringValue
            if !pw.isEmpty {
                storePassword(pw)
            }
        } else if alreadySet && response == .alertThirdButtonReturn {
            deleteStoredPassword()
        }
    }
    
    @objc func setRSSIThreshold() {
        let msg = NSAlert()
        msg.addButton(withTitle: t("ok"))
        msg.addButton(withTitle: t("cancel"))
        msg.messageText = t("enter_rssi_threshold")
        msg.informativeText = t("enter_rssi_threshold_info")
        msg.window.title = "BLEUnlock"
        
        let txt = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 20))
        txt.placeholderString = String(ble.thresholdRSSI)
        msg.accessoryView = txt
        txt.becomeFirstResponder()
        NSApp.activate(ignoringOtherApps: true)
        let response = msg.runModal()
        
        if (response == .alertFirstButtonReturn) {
            let val = txt.intValue
            ble.thresholdRSSI = Int(val)
            prefs.set(val, forKey: "thresholdRSSI")
        }
    }

    // MARK: - Programmatic Settings Setters (shared by Modern UI & legacy menus)

    func setUnlockRSSIValue(_ value: Int) {
        prefs.set(value, forKey: "unlockRSSI")
        ble.unlockRSSI = value
        AppLogger.shared.log(.lock, "更新解锁阈值：\(value == ble.UNLOCK_DISABLED ? "禁用" : "\(value) dBm")")
        ble.recheckProximityAfterThresholdChange()
        refreshSettingsMenus()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setLockRSSIValue(_ value: Int) {
        prefs.set(value, forKey: "lockRSSI")
        ble.lockRSSI = value
        AppLogger.shared.log(.lock, "更新锁定阈值：\(value == ble.LOCK_DISABLED ? "禁用" : "\(value) dBm")")
        ble.recheckProximityAfterThresholdChange()
        refreshSettingsMenus()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setUnlockDeviceLogicValue(_ logic: UnlockDeviceLogic) {
        prefs.set(logic.rawValue, forKey: "unlockDeviceLogic")
        ble.setUnlockDeviceLogic(logic)
        refreshSettingsMenus()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setLockDeviceLogicValue(_ logic: LockDeviceLogic) {
        prefs.set(logic.rawValue, forKey: "lockDeviceLogic")
        ble.setLockDeviceLogic(logic)
        refreshSettingsMenus()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setLockDelayValue(_ value: Int) {
        prefs.set(value, forKey: "lockDelay")
        ble.proximityTimeout = Double(value)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setSignalTimeoutValue(_ value: Int) {
        prefs.set(value, forKey: "timeout")
        ble.signalTimeout = Double(value)
        ble.lockOnSignalLoss = true
        prefs.set(true, forKey: "lockOnSignalLoss")
        if ble.shouldLock { startAutomaticLockChecks() }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setSignalLossLockingDisabled() {
        ble.lockOnSignalLoss = false
        prefs.set(false, forKey: "lockOnSignalLoss")
        if ble.shouldLock {
            if automaticLockTimer == nil {
                startAutomaticLockChecks()
            } else {
                evaluateAutomaticLock()
            }
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setPreventLockWhileActiveValue(_ enabled: Bool) {
        prefs.set(enabled, forKey: "preventLockWhileActive")
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setWakeOnProximityValue(_ value: Bool) {
        prefs.set(value, forKey: "wakeOnProximity")
        wakeOnProximityMenuItem?.state = value ? .on : .off
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setWakeWithoutUnlockingValue(_ value: Bool) {
        prefs.set(value, forKey: "wakeWithoutUnlocking")
        wakeWithoutUnlockingMenuItem?.state = value ? .on : .off
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setTriggerWatchUnlockValue(_ value: Bool) {
        prefs.set(value, forKey: "triggerWatchUnlock")
        triggerWatchUnlockMenuItem?.state = value ? .on : .off
        if value {
            startPermissionRecovery(promptAccessibility: false)
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setAdaptiveUnlockFallbackValue(_ value: Bool) {
        prefs.set(value, forKey: adaptiveUnlockFallbackKey)
        if value {
            startPermissionRecovery(promptAccessibility: false)
        } else {
            watchFallbackTimer?.invalidate()
            watchFallbackTimer = nil
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setAdaptiveWatchFallbackSeconds(_ seconds: Int) {
        let clamped = AdaptiveUnlockPolicy.clampedFallbackDelay(seconds)
        prefs.set(clamped, forKey: adaptiveWatchFallbackSecondsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setProximityUnlockMode(_ mode: ProximityUnlockMode) {
        let flags = mode.flags
        setWakeWithoutUnlockingValue(flags.wakeWithoutUnlocking)
        setTriggerWatchUnlockValue(flags.triggerWatchUnlock)
        setAdaptiveUnlockFallbackValue(flags.adaptiveWatchFallback)
    }

    func setPauseNowPlayingValue(_ value: Bool) {
        prefs.set(value, forKey: "pauseItunes")
        if value {
            showPauseNowPlayingNoticeIfNeeded()
            requestAutomationPermissionsIfNeeded()
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setUseScreensaverValue(_ value: Bool) {
        prefs.set(value, forKey: "screensaver")
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setSleepDisplayValue(_ value: Bool) {
        prefs.set(value, forKey: "sleepDisplay")
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setPassiveModeValue(_ value: Bool) {
        prefs.set(value, forKey: "passiveMode")
        ble.setPassiveMode(value)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setThresholdRSSIValue(_ value: Int) {
        ble.thresholdRSSI = value
        prefs.set(value, forKey: "thresholdRSSI")
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setLaunchAtLoginValue(_ targetEnabled: Bool, completion: (() -> Void)? = nil) {
        smdQueue.async { [weak self] in
            guard let self = self else { return }
            let ok = self.setLaunchAtLogin(targetEnabled)
            if ok {
                self.prefs.set(targetEnabled, forKey: "launchAtLogin")
            }
            DispatchQueue.main.async {
                completion?()
                self.notifyModernUI()
            }
        }
    }

    func applyDockIconVisibility() {
        let showInDock = prefs.bool(forKey: "showInDock")
        let targetPolicy: NSApplication.ActivationPolicy = (systemSleep || showInDock) ? .regular : .accessory
        if NSApp.activationPolicy() != targetPolicy {
            NSApp.setActivationPolicy(targetPolicy)
        }
    }

    func setShowInDockValue(_ value: Bool) {
        prefs.set(value, forKey: "showInDock")
        applyDockIconVisibility()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setAutomaticUpdateChecksValue(_ enabled: Bool) {
        prefs.set(enabled, forKey: autoCheckUpdatesKey)
        if !enabled {
            clearPendingUpdate()
        }
        scheduleWebDAVAutoBackupIfNeeded()
        refreshUpdateMenuItems()
    }

    @objc func toggleWakeOnProximity(_ menuItem: NSMenuItem) {
        let value = !prefs.bool(forKey: "wakeOnProximity")
        menuItem.state = value ? .on : .off
        prefs.set(value, forKey: "wakeOnProximity")
    }

    @objc func setLockRSSI(_ menuItem: NSMenuItem) {
        let value = menuItem.tag
        prefs.set(value, forKey: "lockRSSI")
        ble.lockRSSI = value
    }
    
    @objc func setUnlockRSSI(_ menuItem: NSMenuItem) {
        let value = menuItem.tag
        prefs.set(value, forKey: "unlockRSSI")
        ble.unlockRSSI = value
    }

    @objc func setTimeout(_ menuItem: NSMenuItem) {
        let value = menuItem.tag
        prefs.set(value, forKey: "timeout")
        ble.signalTimeout = Double(value)
        ble.lockOnSignalLoss = true
        prefs.set(true, forKey: "lockOnSignalLoss")
        if ble.shouldLock { startAutomaticLockChecks() }
    }

    @objc func disableSignalLossLocking(_ menuItem: NSMenuItem) {
        ble.lockOnSignalLoss = false
        prefs.set(false, forKey: "lockOnSignalLoss")
        if ble.shouldLock {
            if automaticLockTimer == nil {
                startAutomaticLockChecks()
            } else {
                evaluateAutomaticLock()
            }
        }
    }

    @objc func togglePreventLockWhileActive(_ menuItem: NSMenuItem) {
        let enabled = !prefs.bool(forKey: "preventLockWhileActive")
        prefs.set(enabled, forKey: "preventLockWhileActive")
        menuItem.state = enabled ? .on : .off
    }

    @objc func setLockDelay(_ menuItem: NSMenuItem) {
        let value = menuItem.tag
        prefs.set(value, forKey: "lockDelay")
        ble.proximityTimeout = Double(value)
    }

    @objc func setUnlockDeviceLogic(_ menuItem: NSMenuItem) {
        guard let logic = UnlockDeviceLogic(rawValue: menuItem.tag) else { return }
        prefs.set(logic.rawValue, forKey: "unlockDeviceLogic")
        ble.setUnlockDeviceLogic(logic)
    }

    @objc func setLockDeviceLogic(_ menuItem: NSMenuItem) {
        guard let logic = LockDeviceLogic(rawValue: menuItem.tag) else { return }
        prefs.set(logic.rawValue, forKey: "lockDeviceLogic")
        ble.setLockDeviceLogic(logic)
    }

    @objc func toggleLaunchAtLogin(_ menuItem: NSMenuItem) {
        let targetEnabled = !isLaunchAtLoginEnabled()
        menuItem.state = targetEnabled ? .on : .off
        // SMAppService XPC — offload to serial queue. Revert on failure.
        smdQueue.async { [weak self, weak menuItem] in
            guard let self = self else { return }
            let ok = self.setLaunchAtLogin(targetEnabled)
            if ok {
                self.prefs.set(targetEnabled, forKey: "launchAtLogin")
            } else {
                DispatchQueue.main.async {
                    menuItem?.state = targetEnabled ? .off : .on
                }
            }
        }
    }

    @objc func togglePauseNowPlaying(_ menuItem: NSMenuItem) {
        let pauseNowPlaying = !prefs.bool(forKey: "pauseItunes")
        prefs.set(pauseNowPlaying, forKey: "pauseItunes")
        menuItem.state = pauseNowPlaying ? .on : .off
        if pauseNowPlaying {
            showPauseNowPlayingNoticeIfNeeded()
            requestAutomationPermissionsIfNeeded()
        }
    }
    
    @objc func toggleUseScreensaver(_ menuItem: NSMenuItem) {
        let value = !prefs.bool(forKey: "screensaver")
        prefs.set(value, forKey: "screensaver")
        menuItem.state = value ? .on : .off
    }

    @objc func toggleSleepDisplay(_ menuItem: NSMenuItem) {
        let value = !prefs.bool(forKey: "sleepDisplay")
        prefs.set(value, forKey: "sleepDisplay")
        menuItem.state = value ? .on : .off
    }
    
    @objc func togglePassiveMode(_ menuItem: NSMenuItem) {
        let passiveMode = !prefs.bool(forKey: "passiveMode")
        prefs.set(passiveMode, forKey: "passiveMode")
        menuItem.state = passiveMode ? .on : .off
        ble.setPassiveMode(passiveMode)
    }

    @objc func toggleWakeWithoutUnlocking(_ menuItem: NSMenuItem) {
        let wakeWithoutUnlocking = !prefs.bool(forKey: "wakeWithoutUnlocking")
        prefs.set(wakeWithoutUnlocking, forKey: "wakeWithoutUnlocking")
        prefs.set(false, forKey: adaptiveUnlockFallbackKey)
        menuItem.state = wakeWithoutUnlocking ? .on : .off
    }

    @objc func toggleTriggerWatchUnlock(_ menuItem: NSMenuItem) {
        let triggerWatchUnlock = !prefs.bool(forKey: "triggerWatchUnlock")
        prefs.set(triggerWatchUnlock, forKey: "triggerWatchUnlock")
        prefs.set(false, forKey: adaptiveUnlockFallbackKey)
        menuItem.state = triggerWatchUnlock ? .on : .off
        startPermissionRecovery(promptAccessibility: false)
    }

    @objc func toggleAutomaticUpdateChecks(_ menuItem: NSMenuItem) {
        let enabled = !automaticUpdateChecksEnabled()
        prefs.set(enabled, forKey: autoCheckUpdatesKey)
        menuItem.state = enabled ? .on : .off
        if !enabled {
            clearPendingUpdate()
        }
        refreshUpdateMenuItems()
    }

    @objc func lockNow() {
        guard !isScreenLocked() else { return }
        manualLock = true
        let grace = manualLockGraceSeconds()
        manualLockGraceUntil = grace > 0 ? ProcessInfo.processInfo.systemUptime + Double(grace) : 0
        cancelPreLockCountdownIfNeeded()
        pauseNowPlaying()
        muteAudioIfConfigured()
        lockOrSaveScreenAsync()
        runScript("manual")
        recordActivity(.lockedManual)
    }
    
    @objc func showAboutBox() {
        if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
            ui.openAboutDialog()
            return
        }
        AboutBox.showAboutBox()
    }

    @objc func checkForUpdates() {
        checkUpdate(force: true) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .available(let version, let downloadURL, let releaseURL):
                    savePendingUpdate(version: version, downloadURL: downloadURL, releaseURL: releaseURL)
                    self.refreshUpdateMenuItems()
                    let alert = NSAlert()
                    alert.messageText = t("update_available_title")
                    alert.informativeText = String(format: t("update_available_message"), version)
                    alert.window.title = "BLEUnlock"
                    if downloadURL != nil {
                        alert.addButton(withTitle: t("download_update"))
                    }
                    alert.addButton(withTitle: t("open_releases"))
                    alert.addButton(withTitle: t("cancel"))
                    NSApp.activate(ignoringOtherApps: true)
                    let response = alert.runModal()
                    if response == .alertFirstButtonReturn {
                        if let downloadURL {
                            NSWorkspace.shared.open(downloadURL)
                        } else {
                            NSWorkspace.shared.open(releaseURL)
                        }
                    } else if downloadURL != nil && response == .alertSecondButtonReturn {
                        NSWorkspace.shared.open(releaseURL)
                    }
                case .upToDate:
                    clearPendingUpdate()
                    self.refreshUpdateMenuItems()
                    self.infoModal(t("update_up_to_date"))
                case .failure(let message):
                    self.errorModal(t("update_check_failed"), info: message)
                }
            }
        }
    }

    func runAutomaticUpdateCheck() {
        checkUpdate { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard automaticUpdateChecksEnabled() else {
                    clearPendingUpdate()
                    self.refreshUpdateMenuItems()
                    return
                }

                switch result {
                case .available(let version, let downloadURL, let releaseURL):
                    savePendingUpdate(version: version, downloadURL: downloadURL, releaseURL: releaseURL)
                case .upToDate:
                    clearPendingUpdate()
                case .failure:
                    break
                }
                self.refreshUpdateMenuItems()
            }
        }
    }

    func refreshUpdateMenuItems() {
        let hasPendingUpdate = pendingUpdate() != nil
        updateMenuItem?.title = hasPendingUpdate ? t("updates_available") : t("updates")
        checkForUpdatesMenuItem?.title = t("check_for_updates")
        automaticUpdateChecksMenuItem?.state = automaticUpdateChecksEnabled() ? .on : .off
        notifyModernUI()
    }

    func updateSettingsMenu(_ menu: NSMenu, logicKind: String, selectedLogic: Int, rssiKind: String, selectedRSSI: Int) {
        let logicEnabled = ble.monitoredUUIDs.count > 1
        for item in menu.items {
            guard let kind = item.representedObject as? String else {
                item.state = .off
                continue
            }

            if kind == logicKind {
                item.state = item.tag == selectedLogic ? .on : .off
                item.isEnabled = logicEnabled
            } else if kind == rssiKind {
                item.state = item.tag == selectedRSSI ? .on : .off
                if kind == lockRSSIMenuItemKind {
                    item.isEnabled = item.tag <= ble.unlockRSSI
                } else if kind == unlockRSSIMenuItemKind {
                    item.isEnabled = item.tag >= ble.lockRSSI
                }
            } else {
                item.state = .off
            }
        }
    }

    func refreshSettingsMenus() {
        updateSettingsMenu(unlockSettingsMenu,
                           logicKind: unlockLogicMenuItemKind,
                           selectedLogic: ble.unlockDeviceLogic.rawValue,
                           rssiKind: unlockRSSIMenuItemKind,
                           selectedRSSI: ble.unlockRSSI)
        updateSettingsMenu(lockSettingsMenu,
                           logicKind: lockLogicMenuItemKind,
                           selectedLogic: ble.lockDeviceLogic.rawValue,
                           rssiKind: lockRSSIMenuItemKind,
                           selectedRSSI: ble.lockRSSI)
        unlockSettingsMenu.update()
        lockSettingsMenu.update()
    }

    @discardableResult
    func addSettingsItem(_ menu: NSMenu, title: String, action: Selector, tag: Int, kind: String) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.tag = tag
        item.representedObject = kind
        return item
    }

    func constructRSSISection(_ menu: NSMenu, _ action: Selector, kind: String, disabledTag: Int, disabledFirst: Bool) {
        if disabledFirst {
            addSettingsItem(menu, title: t("disabled"), action: action, tag: disabledTag, kind: kind)
        }

        menu.addItem(withTitle: t("closer"), action: nil, keyEquivalent: "")
        for proximity in stride(from: -30, to: -100, by: -5) {
            addSettingsItem(menu, title: String(format: "%ddBm", proximity), action: action, tag: proximity, kind: kind)
        }
        menu.addItem(withTitle: t("farther"), action: nil, keyEquivalent: "")

        if !disabledFirst {
            addSettingsItem(menu, title: t("disabled"), action: action, tag: disabledTag, kind: kind)
        }

        menu.delegate = self
    }
    
    func constructMenu() {
        monitorMenuItem = mainMenu.addItem(withTitle: t("device_not_set"), action: nil, keyEquivalent: "")
        
        var item: NSMenuItem

        item = mainMenu.addItem(withTitle: t("lock_now"), action: #selector(lockNow), keyEquivalent: "")
        lockNowMenuItem = item
        mainMenu.addItem(NSMenuItem.separator())

        item = mainMenu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        item.attributedTitle = deviceListAttributedTitle()
        item.submenu = deviceMenu
        deviceMenuItem = item
        deviceMenu.delegate = self
        // Hint at top (static, never reordered)
        let hint = NSMenuItem(title: t("pair_for_mac_hint"), action: #selector(openBluetoothSettings), keyEquivalent: "")
        hint.target = self
        hint.tag = 999
        hint.attributedTitle = NSAttributedString(
            string: t("pair_for_mac_hint"),
            attributes: [.font: NSFont.menuFont(ofSize: 0)]
        )
        deviceMenu.addItem(hint)
        deviceMenu.addItem(NSMenuItem.separator())
        // "Scanning…" is now managed by performDeviceMenuReorder (placed below group separator)
        let scanItem = NSMenuItem(title: t("scanning"), action: nil, keyEquivalent: "")
        scanItem.isEnabled = false
        deviceMenu.addItem(scanItem)
        scanningMenuItem = scanItem

        let unlockSettingsItem = mainMenu.addItem(withTitle: t("unlock_settings"), action: nil, keyEquivalent: "")
        unlockSettingsItem.submenu = unlockSettingsMenu
        addSettingsItem(unlockSettingsMenu, title: t("any_short"), action: #selector(setUnlockDeviceLogic), tag: UnlockDeviceLogic.anyClose.rawValue, kind: unlockLogicMenuItemKind)
        addSettingsItem(unlockSettingsMenu, title: t("all_short"), action: #selector(setUnlockDeviceLogic), tag: UnlockDeviceLogic.allClose.rawValue, kind: unlockLogicMenuItemKind)
        unlockSettingsMenu.addItem(NSMenuItem.separator())
        constructRSSISection(unlockSettingsMenu,
                             #selector(setUnlockRSSI),
                             kind: unlockRSSIMenuItemKind,
                             disabledTag: ble.UNLOCK_DISABLED,
                             disabledFirst: true)

        let lockSettingsItem = mainMenu.addItem(withTitle: t("lock_settings"), action: nil, keyEquivalent: "")
        lockSettingsItem.submenu = lockSettingsMenu
        addSettingsItem(lockSettingsMenu, title: t("any_short"), action: #selector(setLockDeviceLogic), tag: LockDeviceLogic.anyAway.rawValue, kind: lockLogicMenuItemKind)
        addSettingsItem(lockSettingsMenu, title: t("all_short"), action: #selector(setLockDeviceLogic), tag: LockDeviceLogic.allAway.rawValue, kind: lockLogicMenuItemKind)
        lockSettingsMenu.addItem(NSMenuItem.separator())
        constructRSSISection(lockSettingsMenu,
                             #selector(setLockRSSI),
                             kind: lockRSSIMenuItemKind,
                             disabledTag: ble.LOCK_DISABLED,
                             disabledFirst: false)

        let lockDelayItem = mainMenu.addItem(withTitle: t("lock_delay"), action: nil, keyEquivalent: "")
        lockDelayItem.submenu = lockDelayMenu
        lockDelayMenu.addItem(withTitle: "2 " + t("seconds"), action: #selector(setLockDelay), keyEquivalent: "").tag = 2
        lockDelayMenu.addItem(withTitle: "5 " + t("seconds"), action: #selector(setLockDelay), keyEquivalent: "").tag = 5
        lockDelayMenu.addItem(withTitle: "15 " + t("seconds"), action: #selector(setLockDelay), keyEquivalent: "").tag = 15
        lockDelayMenu.addItem(withTitle: "30 " + t("seconds"), action: #selector(setLockDelay), keyEquivalent: "").tag = 30
        lockDelayMenu.addItem(withTitle: "1 " + t("minute"), action: #selector(setLockDelay), keyEquivalent: "").tag = 60
        lockDelayMenu.addItem(withTitle: "2 " + t("minutes"), action: #selector(setLockDelay), keyEquivalent: "").tag = 120
        lockDelayMenu.addItem(withTitle: "5 " + t("minutes"), action: #selector(setLockDelay), keyEquivalent: "").tag = 300
        lockDelayMenu.delegate = self

        let timeoutItem = mainMenu.addItem(withTitle: t("timeout"), action: nil, keyEquivalent: "")
        timeoutItem.submenu = timeoutMenu
        let doNotLockItem = timeoutMenu.addItem(withTitle: NSLocalizedString("do_not_lock", value: "Do Not Lock", comment: "Disable locking when the no-signal timeout expires"),
                                                action: #selector(disableSignalLossLocking), keyEquivalent: "")
        doNotLockItem.tag = signalLossLockDisabledTag
        doNotLockItem.toolTip = NSLocalizedString("do_not_lock_help", value: "Missing advertisements only update device status. Sustained weak signals can still trigger distance-based locking.", comment: "No-signal timeout do-not-lock tradeoff")
        timeoutMenu.addItem(withTitle: "30 " + t("seconds"), action: #selector(setTimeout), keyEquivalent: "").tag = 30
        timeoutMenu.addItem(withTitle: "1 " + t("minute"), action: #selector(setTimeout), keyEquivalent: "").tag = 60
        timeoutMenu.addItem(withTitle: "2 " + t("minutes"), action: #selector(setTimeout), keyEquivalent: "").tag = 120
        timeoutMenu.addItem(withTitle: "5 " + t("minutes"), action: #selector(setTimeout), keyEquivalent: "").tag = 300
        timeoutMenu.addItem(withTitle: "10 " + t("minutes"), action: #selector(setTimeout), keyEquivalent: "").tag = 600
        timeoutMenu.delegate = self

        item = mainMenu.addItem(withTitle: NSLocalizedString("prevent_lock_while_active", value: "Prevent Locking While Mac Is in Use", comment: "Keyboard and mouse activity protection"),
                                action: #selector(togglePreventLockWhileActive), keyEquivalent: "")
        item.state = prefs.bool(forKey: "preventLockWhileActive") ? .on : .off

        item = mainMenu.addItem(withTitle: t("wake_on_proximity"), action: #selector(toggleWakeOnProximity), keyEquivalent: "")
        wakeOnProximityMenuItem = item
        if prefs.bool(forKey: "wakeOnProximity") {
            item.state = .on
        }

        let wakeSettingsItem = mainMenu.addItem(withTitle: t("wake_settings"), action: nil, keyEquivalent: "")
        wakeSettingsItem.submenu = wakeSettingsMenu
        wakeSettingsMenu.delegate = self

        item = wakeSettingsMenu.addItem(withTitle: t("wake_without_unlocking"), action: #selector(toggleWakeWithoutUnlocking), keyEquivalent: "")
        wakeWithoutUnlockingMenuItem = item
        if prefs.bool(forKey: "wakeWithoutUnlocking") {
            item.state = .on
        }

        item = wakeSettingsMenu.addItem(withTitle: t("trigger_watch_unlock"), action: #selector(toggleTriggerWatchUnlock), keyEquivalent: "")
        triggerWatchUnlockMenuItem = item
        if prefs.bool(forKey: "triggerWatchUnlock") {
            item.state = .on
        }

        item = mainMenu.addItem(withTitle: t("pause_now_playing"), action: #selector(togglePauseNowPlaying), keyEquivalent: "")
        if prefs.bool(forKey: "pauseItunes") {
            item.state = .on
        }

        item = mainMenu.addItem(withTitle: t("use_screensaver_to_lock"), action: #selector(toggleUseScreensaver), keyEquivalent: "")
        if prefs.bool(forKey: "screensaver") {
            item.state = .on
        }

        item = mainMenu.addItem(withTitle: t("sleep_display"), action: #selector(toggleSleepDisplay), keyEquivalent: "")
        if prefs.bool(forKey: "sleepDisplay") {
            item.state = .on
        }
        
        let passwordItem = mainMenu.addItem(withTitle: t("set_password"), action: #selector(askPassword), keyEquivalent: "")
        setPasswordMenuItem = passwordItem
        updatePasswordMenuItem()

        item = mainMenu.addItem(withTitle: t("passive_mode"), action: #selector(togglePassiveMode), keyEquivalent: "")
        item.state = prefs.bool(forKey: "passiveMode") ? .on : .off
        
        item = mainMenu.addItem(withTitle: t("launch_at_login"), action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        // Defer smd XPC to serial queue to avoid blocking main thread / concurrent smd calls.
        item.state = .off
        smdQueue.async { [weak self, weak item] in
            guard let self else { return }
            let enabled = self.isLaunchAtLoginEnabled()
            DispatchQueue.main.async { item?.state = enabled ? .on : .off }
        }
        
        mainMenu.addItem(withTitle: t("set_rssi_threshold"), action: #selector(setRSSIThreshold),
                         keyEquivalent: "")
        let updateItem = mainMenu.addItem(withTitle: t("updates"), action: nil, keyEquivalent: "")
        updateMenuItem = updateItem
        updateItem.submenu = updateMenu
        item = updateMenu.addItem(withTitle: t("automatically_check_for_updates"), action: #selector(toggleAutomaticUpdateChecks), keyEquivalent: "")
        automaticUpdateChecksMenuItem = item
        item.state = automaticUpdateChecksEnabled() ? .on : .off
        checkForUpdatesMenuItem = updateMenu.addItem(withTitle: t("check_for_updates"), action: #selector(checkForUpdates),
                                                     keyEquivalent: "")
        refreshUpdateMenuItems()

        mainMenu.addItem(NSMenuItem.separator())
        mainMenu.addItem(withTitle: t("about"), action: #selector(showAboutBox), keyEquivalent: "")
        mainMenu.addItem(NSMenuItem.separator())
        mainMenu.addItem(withTitle: t("quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        mainMenu.delegate = self
        statusItem.menu = mainMenu
    }

    @discardableResult
    func checkAccessibility(showPrompt: Bool = true) -> Bool {
        // AXIsProcessTrusted() queries tccd live and reflects System Settings changes immediately.
        // Do NOT gate on CGPreflightPostEventAccess(), because CoreGraphics caches a `false` result
        // in-process until app restart even after Accessibility has been granted.
        if AXIsProcessTrusted() {
            return true
        }
        guard showPrompt else {
            return false
        }

        let key = kAXTrustedCheckOptionPrompt.takeRetainedValue() as String
        let trusted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if !trusted {
            // Sometimes Prompt option above doesn't register the app in Accessibility.
            // Posting a harmless Fn key event ensures macOS adds the app entry.
            let src = CGEventSource(stateID: .hidSystemState)
            CGEvent(keyboardEventSource: src, virtualKey: 63, keyDown: true)?.post(tap: .cghidEventTap)
            CGEvent(keyboardEventSource: src, virtualKey: 63, keyDown: false)?.post(tap: .cghidEventTap)
        }
        return trusted || AXIsProcessTrusted()
    }

    func openAccessibilitySettings() {
        // Trigger silent registration prompt only if not yet trusted, then jump straight to Privacy -> Accessibility.
        if !checkAccessibility(showPrompt: false) {
            _ = checkAccessibility(showPrompt: true)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startPermissionRecovery(promptAccessibility: false)
    }

    func openBluetoothPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
            NSWorkspace.shared.open(url)
        }
        startPermissionRecovery(promptAccessibility: false)
    }

    func recheckPermissions() {
        refreshPermissionRecovery()
        hotKeyManager.refreshFallbackMonitors()
        notifyModernUI()
    }

    func requiresAccessibilityPermission() -> Bool {
        ble.unlockRSSI != ble.UNLOCK_DISABLED
            && currentProximityUnlockMode().requiresAccessibility
    }

    func refreshPermissionRecovery() {
        let accessibilityTrusted = !requiresAccessibilityPermission() || checkAccessibility(showPrompt: false)
        ble.recoverAfterPermissionChangeIfNeeded()
        updateStatusBarAppearance()
        notifyModernUI()
        guard !accessibilityTrusted || ble.needsPermissionRecovery else {
            let recovered = permissionRecoveryTimer != nil
            permissionRecoveryTimer?.invalidate()
            permissionRecoveryTimer = nil
            if recovered {
                hotKeyManager.refreshFallbackMonitors()
                tryUnlockScreen()
            }
            return
        }
        guard permissionRecoveryTimer == nil else { return }
        permissionRecoveryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true, block: { [weak self] _ in
            self?.refreshPermissionRecovery()
        })
        if let timer = permissionRecoveryTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func startPermissionRecovery(promptAccessibility: Bool) {
        if requiresAccessibilityPermission() {
            _ = checkAccessibility(showPrompt: promptAccessibility)
        }
        refreshPermissionRecovery()
    }

    func launcherBundleIdentifier() -> String {
        (Bundle.main.bundleIdentifier ?? currentAppBundleIdentifier) + launcherBundleIDSuffix
    }

    func disableLegacyLoginItem() {
        disableLegacyLoginItems()
        _ = SMLoginItemSetEnabled(launcherBundleIdentifier() as CFString, false)
    }

    func isLaunchAtLoginEnabled() -> Bool {
        return prefs.bool(forKey: "launchAtLogin")
    }

    // Clean up ALL legacy login items: old SMLoginItemSetEnabled entries
    // (both current and jp.sone bundle IDs) and old SMAppService.loginItem
    // registrations that used the Launcher helper instead of mainApp.
    func cleanupAllLegacyLoginItems() {
        let allLauncherIDs = legacyLauncherBundleIdentifiers() + [launcherBundleIdentifier()]
        for bid in allLauncherIDs {
            _ = SMLoginItemSetEnabled(bid as CFString, false)
        }
        if #available(macOS 13.0, *) {
            for bid in allLauncherIDs {
                let helperService = SMAppService.loginItem(identifier: bid)
                try? helperService.unregister()
            }
        }
    }

    @discardableResult
    func setLaunchAtLogin(_ enabled: Bool, showErrors: Bool = true) -> Bool {
        if #available(macOS 13.0, *) {
            // Clean up legacy helper registrations when enabling
            if enabled {
                cleanupAllLegacyLoginItems()
            }
            // Use mainApp — registers the main app itself, no Launcher helper needed.
            let service = SMAppService.mainApp
            do {
                if enabled {
                    try service.register()
                } else {
                    try service.unregister()
                    // Clean up any leftover legacy registrations on disable too
                    cleanupAllLegacyLoginItems()
                }
                return true
            } catch {
                if showErrors {
                    errorModal("Failed to update Launch at Login", info: error.localizedDescription)
                } else {
                    bleDebugLog("Launch at Login update failed: \(error.localizedDescription)")
                }
                return false
            }
        }

        let ok = SMLoginItemSetEnabled(launcherBundleIdentifier() as CFString, enabled)
        if !ok && showErrors {
            errorModal("Failed to update Launch at Login")
        }
        return ok
    }

    private func menuContainsAction(_ menu: NSMenu?, action: Selector) -> Bool {
        guard let menu = menu else { return false }
        for item in menu.items {
            if item.action == action { return true }
            if let sub = item.submenu, menuContainsAction(sub, action: action) { return true }
        }
        return false
    }

    private func installStandardApplicationMenuIfNeeded() {
        // Menu-bar apps without an Edit menu lose standard Cmd+C/V/X/A/Z/W shortcuts in text fields.
        if menuContainsAction(NSApp.mainMenu, action: #selector(NSText.paste(_:))) {
            return
        }
        let appMenuBar = NSApp.mainMenu ?? NSMenu()

        if appMenuBar.items.isEmpty {
            let appMenuItem = NSMenuItem()
            let appMenu = NSMenu()
            appMenu.addItem(withTitle: "Hide BLEUnlock", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
            appMenu.addItem(NSMenuItem.separator())
            appMenu.addItem(withTitle: t("quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            appMenuItem.submenu = appMenu
            appMenuBar.addItem(appMenuItem)
        }

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        appMenuBar.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        appMenuBar.addItem(editMenuItem)

        NSApp.mainMenu = appMenuBar
    }

    private func sendEditAction(_ selector: Selector, in window: NSWindow) -> Bool {
        var responder: NSResponder? = window.firstResponder
        while let current = responder {
            if current.responds(to: selector) {
                if NSApp.sendAction(selector, to: current, from: nil) {
                    return true
                }
            }
            responder = current.nextResponder
        }
        if let textView = window.firstResponder as? NSTextView, let undoManager = textView.undoManager {
            if selector == Selector(("undo:")) && undoManager.canUndo {
                undoManager.undo()
                return true
            }
            if selector == Selector(("redo:")) && undoManager.canRedo {
                undoManager.redo()
                return true
            }
        }
        return NSApp.sendAction(selector, to: nil, from: nil)
    }

    /// In `.accessory` (menu-bar) activation policy, AppKit often skips `NSApp.mainMenu` key equivalents
    /// for floating/secondary windows. Dispatch standard Edit/Close shortcuts directly to the window's
    /// responder chain so Cmd+C/V/X/A/Z/Shift+Cmd+Z/Cmd+W work reliably in all text fields.
    private func installEditShortcutMonitor() {
        if let existing = editKeyMonitor {
            NSEvent.removeMonitor(existing)
            editKeyMonitor = nil
        }
        editKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            if #available(macOS 12.0, *),
               let ui = self.modernUI as? ModernUIController,
               ui.store.recordingAction != nil {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == .command || flags == [.command, .shift],
                  let key = event.charactersIgnoringModifiers?.lowercased(),
                  let window = event.window ?? NSApp.keyWindow else {
                return event
            }

            if flags == .command {
                switch key {
                case "c":
                    if self.sendEditAction(#selector(NSText.copy(_:)), in: window) { return nil }
                case "v":
                    if self.sendEditAction(#selector(NSText.paste(_:)), in: window) { return nil }
                case "x":
                    if self.sendEditAction(#selector(NSText.cut(_:)), in: window) { return nil }
                case "a":
                    if self.sendEditAction(#selector(NSText.selectAll(_:)), in: window) { return nil }
                case "z":
                    if self.sendEditAction(Selector(("undo:")), in: window) { return nil }
                case "w":
                    if !event.isARepeat && window.styleMask.contains(.closable) {
                        window.performClose(nil)
                        return nil
                    }
                default:
                    break
                }
            } else if flags == [.command, .shift] && key == "z" {
                if self.sendEditAction(Selector(("redo:")), in: window) { return nil }
            }
            return event
        }
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        installStandardApplicationMenuIfNeeded()
        installEditShortcutMonitor()
        migrateLegacyAppDataIfNeeded()
        if prefs.object(forKey: "lockOnSignalLoss") != nil {
            ble.lockOnSignalLoss = prefs.bool(forKey: "lockOnSignalLoss")
        }
        // Clean up all legacy login items and sync pref with actual registration state.
        smdQueue.async { [weak self] in
            guard let self = self else { return }
            self.cleanupAllLegacyLoginItems()
            if #available(macOS 13.0, *) {
                let status = SMAppService.mainApp.status
                let registered = (status == .enabled || status == .requiresApproval)
                if registered != self.prefs.bool(forKey: "launchAtLogin") {
                    self.prefs.set(registered, forKey: "launchAtLogin")
                }
            }
        }

        if let button = statusItem.button {
            button.image = NSImage(named: "StatusBarDisconnected")
            if #available(macOS 12.0, *) {
                modernUI = ModernUIController(appDelegate: self)
                button.target = self
                button.action = #selector(handleStatusItemAction(_:))
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            } else {
                constructMenu()
            }
        }
        ble.delegate = self
        ble.rssiOffsetProvider = { [weak self] uuid in
            self?.deviceRSSIOffset(for: uuid) ?? 0
        }
        ble.deviceRoleProvider = { [weak self] uuid in
            self?.deviceRole(for: uuid) ?? .both
        }
        ble.onCalibratedRSSI = { [weak self] uuid, rssi in
            self?.rssiHistory.append(uuid: uuid, rssi: rssi, uptime: ProcessInfo.processInfo.systemUptime)
        }
        loadPersistedActivityHistory()
        loadPersistedScriptHistory()
        loadPersistedNotificationHistory()
        updateWiFiProfileMonitorTimer()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.evaluateActiveWiFiProfile(showToast: false)
        }
        let monitoredUUIDs = loadMonitoredUUIDs()
        // Resolve MAC addresses for monitored devices at startup so cross-correlation works
        if !monitoredUUIDs.isEmpty {
            resolveMonitoredMACsOnStartup(uuids: monitoredUUIDs)
        }
        if !monitoredUUIDs.isEmpty {
            monitorDevices(uuids: monitoredUUIDs)
        }
        if prefs.object(forKey: "unlockDeviceLogic") != nil,
           let logic = UnlockDeviceLogic(rawValue: prefs.integer(forKey: "unlockDeviceLogic")) {
            ble.unlockDeviceLogic = logic
        } else if prefs.object(forKey: "multiDeviceLogic") != nil,
                  let legacyLogic = UnlockDeviceLogic(rawValue: prefs.integer(forKey: "multiDeviceLogic")) {
            ble.unlockDeviceLogic = legacyLogic
        }
        if prefs.object(forKey: "lockDeviceLogic") != nil,
           let logic = LockDeviceLogic(rawValue: prefs.integer(forKey: "lockDeviceLogic")) {
            ble.lockDeviceLogic = logic
        } else if prefs.object(forKey: "multiDeviceLogic") != nil {
            let legacyValue = prefs.integer(forKey: "multiDeviceLogic")
            ble.lockDeviceLogic = legacyValue == 0 ? .allAway : .anyAway
        }
        let lockRSSI = prefs.integer(forKey: "lockRSSI")
        if lockRSSI != 0 {
            ble.lockRSSI = lockRSSI
        }
        let unlockRSSI = prefs.integer(forKey: "unlockRSSI")
        if unlockRSSI != 0 {
            ble.unlockRSSI = unlockRSSI
        }
        let timeout = prefs.integer(forKey: "timeout")
        if timeout != 0 {
            ble.signalTimeout = Double(timeout)
        }
        ble.setPassiveMode(prefs.bool(forKey: "passiveMode"))
        let thresholdRSSI = prefs.integer(forKey: "thresholdRSSI")
        if thresholdRSSI != 0 {
            ble.thresholdRSSI = thresholdRSSI
        }
        let lockDelay = prefs.integer(forKey: "lockDelay")
        if lockDelay != 0 {
            ble.proximityTimeout = Double(lockDelay)
        }

        if #available(macOS 10.14, *) {
            let notificationCenter = UNUserNotificationCenter.current()
            notificationCenter.delegate = self
            requestNotificationAuthorization()
        } else {
            NSUserNotificationCenter.default.delegate = self
        }

        let nc = NSWorkspace.shared.notificationCenter;
        nc.addObserver(self, selector: #selector(onDisplaySleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(onDisplayWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(onSystemSleep), name: NSWorkspace.willSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(onSystemWake), name: NSWorkspace.didWakeNotification, object: nil)

        let dnc = DistributedNotificationCenter.default
        dnc.addObserver(self, selector: #selector(onScreenLocked), name: NSNotification.Name(rawValue: "com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(onUnlock), name: NSNotification.Name(rawValue: "com.apple.screenIsUnlocked"), object: nil)
        dnc.addObserver(self, selector: #selector(onScreensaverStart), name: NSNotification.Name(rawValue: "com.apple.screensaver.didstart"), object: nil)
        dnc.addObserver(self, selector: #selector(onScreensaverStop), name: NSNotification.Name(rawValue: "com.apple.screensaver.didstop"), object: nil)

        if ble.unlockRSSI != ble.UNLOCK_DISABLED && !prefs.bool(forKey: "wakeWithoutUnlocking") && fetchPassword() == nil {
            askPassword()
        }
        if prefs.bool(forKey: "launchAtLogin") {
            // setLaunchAtLogin may block on smd XPC; use serial queue to avoid concurrent smd calls.
            smdQueue.async { [weak self] in
                _ = self?.setLaunchAtLogin(true, showErrors: false)
            }
        }
        // Check permissions silently on launch; missing permissions are surfaced in the UI
        // instead of popping up a blocking system dialog on every launch/rebuild.
        startPermissionRecovery(promptAccessibility: false)
        runAutomaticUpdateCheck()
        if prefs.bool(forKey: "pauseItunes") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.requestAutomationPermissionsIfNeeded()
            }
        }

        // Apply Dock icon preference (default: hidden / .accessory) before starting hotkeys.
        // We can't set LSUIElement=true in Info.plist because system sleep needs
        // temporary .regular policy for CBCentralManager scan recovery.
        applyDockIconVisibility()

        hotKeyManager.onTrigger = { [weak self] action in
            self?.handleGlobalHotKey(action)
        }
        hotKeyManager.start()
        startPowerSourceMonitoringIfNeeded()
        exportExternalStatusIfNeeded(force: true)
        updateStatusBarAppearance()
        AppLogger.shared.log(.system, "BLEUnlock 启动完成（监控设备 \(ble.monitoredUUIDs.count) 台，解锁=\(ble.unlockRSSI) dBm，锁定=\(ble.lockRSSI) dBm，延迟=\(Int(ble.proximityTimeout))s）")

        DispatchQueue.main.async { [weak self] in
            self?.applyDockIconVisibility()
            self?.updateStatusBarAppearance()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleExternalURL(url)
        }
    }

    func handleExternalURL(_ url: URL) {
        guard let action = BLEUnlockURLAction.parse(url) else {
            AppLogger.shared.log(.system, "忽略未知 URL 指令：\(url.absoluteString)")
            return
        }
        AppLogger.shared.log(.system, "收到外部 URL 指令：\(url.absoluteString)")
        switch action {
        case .lock:
            lockNow()
        case .pause(let minutes):
            if let mins = minutes {
                pauseAutoLock(duration: mins > 0 ? TimeInterval(mins * 60) : nil)
                if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                    let subtitle = mins > 0
                        ? String(format: t("ui_pause_remaining_mins"), mins)
                        : t("ui_pause_indefinite_short")
                    ui.showStatusToast(symbol: "pause.circle.fill", isGreen: false, title: t("ui_pause_banner_title"), subtitle: subtitle)
                }
            } else {
                let preset = defaultPausePreset()
                pauseAutoLock(duration: preset.durationSeconds)
            }
        case .resume:
            if autoLockPaused {
                resumeAutoLock()
                if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                    ui.showStatusToast(symbol: "play.circle.fill", isGreen: true, title: t("ui_toast_autolock_resumed_title"), subtitle: t("ui_toast_autolock_resumed_subtitle"))
                }
            }
        case .togglePause:
            togglePauseAutoLock(showHUD: true)
        case .openLogs:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.openDiagnosticLogs()
            }
        case .openSettings:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.openSettings(tab: .proximity)
            }
        case .togglePopover:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.togglePopover(relativeTo: statusItem.button, triggeredByHotKey: true)
            }
        case .runScript(let name):
            let matched = customScripts().first {
                $0.displayName.caseInsensitiveCompare(name) == .orderedSame
                    || $0.path.caseInsensitiveCompare(name) == .orderedSame
            }
            if let item = matched {
                _ = testCustomScript(at: item.path, id: item.id)
                if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                    ui.showStatusToast(
                        symbol: "terminal.fill",
                        isGreen: true,
                        title: t("ui_url_script_triggered"),
                        subtitle: item.displayName
                    )
                }
            } else {
                AppLogger.shared.log(.system, "URL 指令未找到匹配脚本：\(name)")
            }
        case .passive(let enabled):
            let target = enabled ?? !prefs.bool(forKey: "passiveMode")
            setPassiveModeValue(target)
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.showStatusToast(
                    symbol: target ? "eye.fill" : "lock.shield.fill",
                    isGreen: !target,
                    title: target ? t("ui_toast_passive_on_title") : t("ui_toast_passive_off_title"),
                    subtitle: target ? t("ui_toast_passive_on_subtitle") : t("ui_toast_passive_off_subtitle")
                )
            }
        case .webdavBackup:
            let cfg = webDAVConfig()
            guard !cfg.serverURL.isEmpty else { return }
            uploadBackupToWebDAV(config: cfg, passwordInput: "", passphraseInput: "") { [weak self] result in
                guard let self = self else { return }
                if #available(macOS 12.0, *), let ui = self.modernUI as? ModernUIController {
                    switch result {
                    case .success:
                        ui.showStatusToast(symbol: "icloud.and.arrow.up.fill", isGreen: true, title: t("ui_webdav_upload_ok"), subtitle: cfg.normalizedFileName)
                    case .failure(let err):
                        ui.showStatusToast(symbol: "exclamationmark.icloud.fill", isGreen: false, title: t("ui_webdav_upload_failed"), subtitle: err.localizedDescription)
                    }
                }
            }
        case .profile(let name):
            activateManualWiFiProfile(name: name)
        case .openScripts:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.openCustomScriptsDialog()
            }
        case .openNotifications:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.openEventNotificationsDialog()
            }
        case .openActivityHistory:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.openActivityHistoryDialog()
            }
        case .openCalibration:
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.openCalibrationWizardDialog()
            }
        case .exportStatus:
            exportExternalStatusIfNeeded(force: true)
            if let url = externalStatusFileURL(),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            if #available(macOS 12.0, *), let ui = modernUI as? ModernUIController {
                ui.showStatusToast(
                    symbol: "doc.text.fill",
                    isGreen: true,
                    title: t("ui_status_exported_toast"),
                    subtitle: "status.json"
                )
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refreshPermissionRecovery()
        hotKeyManager.refreshFallbackMonitors()
    }
    
    func applicationWillTerminate(_ aNotification: Notification) {
        if let monitor = editKeyMonitor {
            NSEvent.removeMonitor(monitor)
            editKeyMonitor = nil
        }
        webDAVAutoBackupWorkItem?.cancel()
        webDAVAutoBackupWorkItem = nil
        wifiProfileTimer?.invalidate()
        wifiProfileTimer = nil
        powerSourceMonitor?.stop()
        powerSourceMonitor = nil
        stopAllRunningScripts()
        hotKeyManager.unregisterAll()
        autoLockPauseTimer?.invalidate()
        autoLockPauseTimer = nil
        cancelAutomaticLockChecks()
        permissionRecoveryTimer?.invalidate()
        permissionRecoveryTimer = nil
    }
}
