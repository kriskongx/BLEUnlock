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

let currentAppBundleIdentifier = "com.github.Skyearn.BLEUnlock"
let legacyMainBundleIdentifiers = ["jp.sone.BLEUnlock"]
private let lockNotificationID = "com.github.Skyearn.BLEUnlock.lock"
private let updateNotificationID = "com.github.Skyearn.BLEUnlock.update"
private let notificationKindKey = "kind"
private let launcherBundleIDSuffix = ".Launcher"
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
let localSyncBackupFolderPathKey = "localSyncBackupFolderPath"
let localSyncAutoBackupEnabledKey = "localSyncAutoBackupEnabled"
let hasCompletedOnboardingKey = "hasCompletedOnboarding"
let userActivityGraceSecondsKey = "userActivityGraceSeconds"
let trustedAudioDevicesKey = "trustedAudioDevices"
let trustedAudioGuardEnabledKey = "trustedAudioGuardEnabled"
let enabledMediaAppsKey = "enabledMediaApps"
let antiTamperPlayAlarmSoundKey = "antiTamperPlayAlarmSound"
let antiTamperRelockOnIntruderKey = "antiTamperRelockOnIntruder"
let prePresetSnapshotKey = "prePresetSnapshot"

private func requestNotificationAuthorization() {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
        if let error = error {
            bleDebugLog("Notification authorization failed: \(error.localizedDescription)")
            return
        }
        bleDebugLog("Notification authorization granted: \(granted)")
    }
}

private func removeDeliveredNotification(identifier: String) {
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: [identifier])
    center.removeDeliveredNotifications(withIdentifiers: [identifier])
}

private func enqueueNotification(identifier: String,
                                 kind: AppNotificationKind,
                                 title: String,
                                 subtitle: String? = nil,
                                 informativeText: String? = nil,
                                 after delay: TimeInterval? = nil,
                                 sound: Bool = true)
{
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
}

func notifyUpdateAvailable() {
    enqueueNotification(identifier: updateNotificationID,
                        kind: .update,
                        title: "BLEUnlock",
                        subtitle: t("notification_update_available"),
                        sound: false)
}

@NSApplicationMain
class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, BLEDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let ble = BLE()
    var deviceInsertionOrder: [UUID] = []
    /// Apple Control Center popover + native Settings window controller.
    var modernUI: ModernUIController?
    let hotKeyManager = HotKeyManager()
    private var editKeyMonitor: Any?
    /// Serial queue for ServiceManagement XPC calls to avoid concurrent smd requests.
    let smdQueue = DispatchQueue(label: "com.github.Skyearn.BLEUnlock.smd")
    let prefs = UserDefaults.standard
    var displaySleep = false
    var systemSleep = false
    var connected = false
    var userNotificationID: String?
    var pausedMediaApps: Set<ManagedMediaApp> = []
    let pausedMediaAppsLock = NSLock()
    var manualLock = false
    var unlockedAt = 0.0
    var inScreensaver = false
    var lastRSSI: Int? = nil
    var pendingUnlockDevice: UUID?
    var pendingUnlockDeviceRSSI: Int?
    var pendingLockDevice: UUID?
    var pendingLockDeviceRSSI: Int?
    var automationPermissionPromptedApps: Set<ManagedMediaApp> = []
    let mediaControlQueue = DispatchQueue(label: "com.github.Skyearn.BLEUnlock.media-control", qos: .userInitiated)
    let keystrokeQueue = DispatchQueue(label: "com.github.Skyearn.BLEUnlock.keystrokes", qos: .userInteractive)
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
    var pendingPasswordUnlockAt = 0.0
    var pendingPasswordUnlockUsedFallback = false
    var passwordUnlockBreaker = PasswordUnlockCircuitBreaker()
    var lastTriggeredUnlockDevice: UUID?
    var lastTriggeredUnlockDeviceRSSI: Int?
    // Enhanced features state
    var autoLockPaused = false
    var autoLockPauseUntil: Date? = nil
    var autoLockPauseTimer: Timer? = nil
    var preLockSnoozeUntil: TimeInterval = 0
    var manualLockGraceUntil: TimeInterval = 0
    var preLockCountdownActive = false
    var didMuteAudioOnLock = false
    var activityHistory: [ActivityEvent] = []
    let maxActivityHistoryCount = 100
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
    let rssiHistory = RSSIHistoryStore(windowSeconds: RSSIChartTimeRange.maxWindowSeconds, maxSamplesPerDevice: 3600)
    var notificationLastStatuses: [UUID: (ok: Bool, message: String)] = [:]
    var deviceAliasesCache: [String: String]? = nil
    var deviceCachedNamesCache: [String: String]? = nil
    var deviceRSSIOffsetsCache: [String: Int]? = nil
    var deviceRolesCache: [String: String]? = nil
    var ignoredAssertionProcessesCache: [String]? = nil
    var trustedAudioDevicesCache: [String]? = nil
    var enabledMediaAppsCache: Set<ManagedMediaApp>? = nil
    var falseLockAdvisor = FalseLockAdvisor()
    var lastAutoLockAt: TimeInterval = 0
    var lastAutoLockRSSI: Int? = nil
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
    static let csvExportDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()
    static let iso8601Formatter = ISO8601DateFormatter()
    var webDAVAutoBackupWorkItem: DispatchWorkItem? = nil
    var suppressAutoBackupScheduling = false
    var webDAVPasswordCache: String? = nil
    var backupCryptoPassphraseCache: String? = nil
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

    @objc func openBluetoothSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!
        NSWorkspace.shared.open(url)
    }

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

    func displayedRSSI(for uuid: UUID) -> Int? {
        if let monitoredRSSI = ble.monitoredStates[uuid]?.lastRSSI, monitoredRSSI < 0 {
            return monitoredRSSI
        }
        if let device = ble.devices[uuid], device.isVisible, device.rssi < 0 {
            return ble.calibratedRSSI(device.rssi, for: uuid)
        }
        return nil
    }

    func newDevice(device: Device) {
        rememberFriendlyDeviceName(for: device)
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
        updateMonitorStatusItems()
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
                    deviceInsertionOrder.removeAll { $0 == device.uuid }
                    return
                }
            }
        }
        if !deviceInsertionOrder.contains(device.uuid) {
            deviceInsertionOrder.append(device.uuid)
        }
        updateMonitorStatusItems()
        if ble.isMonitoring(uuid: device.uuid), device.macAddr != nil {
            persistDeviceMACs()
        }
    }
    
    func removeDevice(device: Device) {
        if !ble.isMonitoring(uuid: device.uuid) {
            deviceInsertionOrder.removeAll { $0 == device.uuid }
        }
        updateMonitorStatusItems()
    }

    func replaceMonitoredDevice(oldUUID: UUID, with newDevice: Device) {
        rssiHistory.remap(from: oldUUID, to: newDevice.uuid)
        migrateDeviceCustomizations(from: oldUUID, to: newDevice)
        rememberFriendlyDeviceName(for: newDevice)
        macInheritLog("replaceMonitoredDevice: old=\(oldUUID.uuidString) -> new=\(newDevice.uuid.uuidString) mac=\(newDevice.macAddr ?? "nil") isMonitored=\(ble.isMonitoring(uuid: oldUUID))")
        deviceInsertionOrder.removeAll { $0 == newDevice.uuid }
        replaceUUIDInInsertionOrder(old: oldUUID, new: newDevice.uuid)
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
        modernUI?.notifyDataChanged(signalsOnly: signalsOnly)
        exportExternalStatusIfNeeded(force: !signalsOnly)
    }

    @objc func handleStatusItemAction(_ sender: NSStatusBarButton) {
        modernUI?.handleStatusItemClick(button: sender)
    }

    func handleGlobalHotKey(_ action: HotKeyAction) {
        AppLogger.shared.log(.hotkey, "触发全局快捷键：\(action.rawValue)")
        switch action {
        case .lockNow:
            lockNow()
        case .togglePopover:
            if let ui = modernUI {
                ui.togglePopover(relativeTo: statusItem.button, triggeredByHotKey: true)
            } else {
                statusItem.button?.performClick(nil)
            }
        case .openSettings:
            if let ui = modernUI {
                ui.closePopover()
                ui.toggleSettingsWindow(tab: .proximity)
            }
        case .togglePauseAutoLock:
            togglePauseAutoLock(showHUD: true)
        case .togglePassiveMode:
            let next = !prefs.bool(forKey: "passiveMode")
            setPassiveModeValue(next)
            if let ui = modernUI {
                ui.showStatusToast(
                    symbol: next ? "eye.fill" : "lock.shield.fill",
                    isGreen: !next,
                    title: next ? t("ui_toast_passive_on_title") : t("ui_toast_passive_off_title"),
                    subtitle: next ? t("ui_toast_passive_on_subtitle") : t("ui_toast_passive_off_subtitle")
                )
            }
        case .rescanDevices:
            ble.scanForPeripherals()
            if let ui = modernUI {
                ui.showStatusToast(
                    symbol: "dot.radiowaves.left.and.right",
                    isGreen: true,
                    title: t("ui_toast_rescan_title"),
                    subtitle: t("ui_toast_rescan_subtitle")
                )
            }
        case .openLogs:
            if let ui = modernUI {
                ui.closePopover()
                ui.toggleDiagnosticLogsWindow()
            }
        case .openActivityHistory:
            if let ui = modernUI {
                ui.closePopover()
                ui.toggleActivityHistoryWindow()
            }
        case .openScriptsManager:
            if let ui = modernUI {
                ui.closePopover()
                ui.toggleCustomScriptsWindow()
            }
        case .openNotificationsManager:
            if let ui = modernUI {
                ui.closePopover()
                ui.toggleEventNotificationsWindow()
            }
        }
    }

    func updateMonitorStatusItems() {
        notifyModernUI(signalsOnly: true)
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

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let kind = notification.request.content.userInfo[notificationKindKey] as? String
        if kind == AppNotificationKind.update.rawValue {
            completionHandler([.banner, .list])
        } else {
            completionHandler([.banner, .list, .sound])
        }
    }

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
        let screenAlreadyLocked = isScreenLocked()
        let isIdleUnlockedCloseHeartbeat = (reason == "close" && shouldUnlock && !shouldLock && !screenAlreadyLocked && !displaySleep && !inScreensaver)
        if !isIdleUnlockedCloseHeartbeat {
            let devLabel = device.map { effectiveDisplayTitle(for: $0) } ?? "aggregate"
            AppLogger.shared.log(.bluetooth, "接近状态变化：shouldUnlock=\(shouldUnlock), shouldLock=\(shouldLock), reason=\(reason), device=\(devLabel), rssi=\(deviceRSSI.map { "\($0) dBm" } ?? "nil")", dedupWindow: 2)
        }
        if manualLock && shouldLock {
            manualLock = false
            manualLockGraceUntil = 0
            if shouldUnlock {
                return
            }
        }

        // Lock takes precedence while unlocked (required for "anyAway" with
        // multiple monitored devices). When the screen is ALREADY locked and
        // unlock criteria are met, allow wake/unlock to proceed instead of
        // letting a no-op lock check cancel unlock timers.
        if shouldLock && !(screenAlreadyLocked && shouldUnlock) {
            pendingUnlockDevice = nil
            pendingUnlockDeviceRSSI = nil
            // Never attribute a lock event to a device that just reported "close".
            if reason != "close" {
                pendingLockDevice = device
                pendingLockDeviceRSSI = deviceRSSI
            }
            cancelUnlockTimers()
            startAutomaticLockChecks()
            manualLock = false
            manualLockGraceUntil = 0
        } else if shouldUnlock {
            pendingLockDevice = nil
            pendingLockDeviceRSSI = nil
            cancelAutomaticLockChecks()
            guard screenAlreadyLocked || displaySleep || inScreensaver else { return }
            guard ble.hasStableUnlockEvidence() else {
                AppLogger.shared.log(.lock, "跳过自动解锁：近处采样尚未稳定（或被动广播间隔超时）", dedupWindow: 10)
                return
            }
            if ble.unlockRSSI != ble.UNLOCK_DISABLED {
                if let identifier = userNotificationID {
                    removeDeliveredNotification(identifier: identifier)
                    userNotificationID = nil
                }
                if displaySleep && !systemSleep && prefs.bool(forKey: "wakeOnProximity") {
                    if SystemContextDetector.isClamshellClosedWithoutExternalDisplay() {
                        AppLogger.shared.log(.lock, "跳过靠近唤醒：笔记本处于合盖且未连接外接显示器状态", dedupWindow: 30)
                        return
                    }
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
        lastAutoLockAt = ProcessInfo.processInfo.systemUptime
        lastAutoLockRSSI = deviceRSSI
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
        if let audioDev = activeTrustedAudioDeviceName() {
            AppLogger.shared.log(.lock, "暂缓锁屏：当前已连接受信任音频设备（\(audioDev)）", dedupWindow: 15)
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

        let idle = SystemContextDetector.secondsSinceLastUserInput()
        let protectWhileActive = prefs.bool(forKey: "preventLockWhileActive")
        let activityGrace = userActivityGraceSeconds()
        if UserActivityIdleGuard.shouldDeferLock(
            enabled: protectWhileActive,
            idleSeconds: idle,
            graceSeconds: activityGrace,
            lockDelay: ble.proximityTimeout
        ) {
            let effectiveThreshold = Int(UserActivityIdleGuard.effectiveThreshold(graceSeconds: activityGrace, lockDelay: ble.proximityTimeout))
            if ble.automaticLockReason(idleSeconds: 999, protectWhileActive: false) != nil {
                AppLogger.shared.log(.lock, "暂缓锁屏：正在使用键鼠（空闲 \(Int(idle))s < 需 \(effectiveThreshold)s）", dedupWindow: 10)
            }
            return
        }
        if let trigger = ble.automaticLockTrigger(idleSeconds: idle, protectWhileActive: false) {
            let reason = trigger.reason
            let device = trigger.device ?? pendingLockDevice
            // Only borrow the pending RSSI when it belongs to the same device;
            // otherwise a fresh sample from another device (e.g. the iPhone coming
            // back) would be mislabeled as the lost device's signal.
            let deviceRSSI = trigger.rssi ?? (trigger.device == nil || trigger.device == pendingLockDevice ? pendingLockDeviceRSSI : nil)
            let countdownSecs = preLockCountdownSeconds()
            let devName = device.map { effectiveDisplayTitle(for: $0) } ?? "unknown"
            let rssiText = deviceRSSI.map { "\($0) dBm" } ?? "nil"
            AppLogger.shared.log(.lock, "满足自动锁屏条件（原因=\(reason.rawValue), 设备=\(devName), 信号=\(rssiText), 空闲=\(Int(idle))s, 倒计时=\(isPreLockCountdownEnabled() ? "\(countdownSecs)s" : "关")）")
            if isPreLockCountdownEnabled(), let ui = modernUI {
                preLockCountdownActive = true
                ui.showPreLockCountdown(
                    seconds: countdownSecs,
                    onCancel: { [weak self] in
                        guard let self = self else { return }
                        self.preLockCountdownActive = false
                        let snoozeSecs = self.preLockSnoozeSeconds()
                        if snoozeSecs > 0 {
                            self.preLockSnoozeUntil = ProcessInfo.processInfo.systemUptime + Double(snoozeSecs)
                            AppLogger.shared.log(.lock, "用户取消了锁屏倒计时，暂缓自动锁屏 \(snoozeSecs) 秒")
                        } else {
                            self.preLockSnoozeUntil = 0
                            AppLogger.shared.log(.lock, "用户取消了锁屏倒计时")
                        }
                        self.falseLockAdvisor.recordCountdownCanceled(
                            at: ProcessInfo.processInfo.systemUptime,
                            rssi: deviceRSSI
                        )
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
                        if let audioDev = self.activeTrustedAudioDeviceName() {
                            self.preLockCountdownActive = false
                            AppLogger.shared.log(.lock, "倒计时结束时已连接受信任音频设备（\(audioDev)），放弃锁屏")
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
                        if UserActivityIdleGuard.shouldDeferLock(
                            enabled: self.prefs.bool(forKey: "preventLockWhileActive"),
                            idleSeconds: SystemContextDetector.secondsSinceLastUserInput(),
                            graceSeconds: self.userActivityGraceSeconds(),
                            lockDelay: self.ble.proximityTimeout
                        ) {
                            self.preLockCountdownActive = false
                            AppLogger.shared.log(.lock, "倒计时期间检测到键鼠活跃输入，已自动放弃锁屏")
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
        // Keep polling while an away timer is still accumulating, or while
        // activity protection is merely deferring an already-confirmed lock.
        // Otherwise cancel the timer; disabling signal-loss locking must not
        // leave a 1 Hz timer running forever.
        let hasPotentialReason = ble.automaticLockReason(idleSeconds: 0, protectWhileActive: false) != nil
        if !hasPotentialReason && !ble.hasFreshWeakEvidence() && !ble.hasPendingSignalLoss() {
            AppLogger.shared.log(.lock, "弱信号条件已中断（无持续弱信号或广播间隔超时），停止锁屏轮询", dedupWindow: 10)
            pendingLockDevice = nil
            pendingLockDeviceRSSI = nil
            cancelAutomaticLockChecks()
        }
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
    }

    func monitorDevices(uuids: Set<UUID>) {
        connected = false
        statusItem.button?.image = NSImage(named: "StatusBarDisconnected")
        ble.startMonitor(uuids: uuids)
        notifyModernUI()
        updateMonitorStatusItems()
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
        alert.messageText = t("ui_pause_media_setup_title")
        alert.informativeText = t("ui_pause_media_setup_body")
        alert.window.title = "BLEUnlock"
        alert.addButton(withTitle: t("ok"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()

        prefs.set(true, forKey: pauseNowPlayingNoticeShownKey)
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

    // MARK: - Programmatic Settings Setters

    func setUnlockRSSIValue(_ value: Int) {
        prefs.set(value, forKey: "unlockRSSI")
        ble.unlockRSSI = value
        AppLogger.shared.log(.lock, "更新解锁阈值：\(value == ble.UNLOCK_DISABLED ? "禁用" : "\(value) dBm")")
        syncActiveWiFiProfileIfNeeded { $0.unlockRSSI = value }
        ble.recheckProximityAfterThresholdChange()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setLockRSSIValue(_ value: Int) {
        prefs.set(value, forKey: "lockRSSI")
        ble.lockRSSI = value
        falseLockAdvisor.reset()
        AppLogger.shared.log(.lock, "更新锁定阈值：\(value == ble.LOCK_DISABLED ? "禁用" : "\(value) dBm")")
        syncActiveWiFiProfileIfNeeded { $0.lockRSSI = value }
        ble.recheckProximityAfterThresholdChange()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setUnlockDeviceLogicValue(_ logic: UnlockDeviceLogic) {
        prefs.set(logic.rawValue, forKey: "unlockDeviceLogic")
        ble.setUnlockDeviceLogic(logic)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setLockDeviceLogicValue(_ logic: LockDeviceLogic) {
        prefs.set(logic.rawValue, forKey: "lockDeviceLogic")
        ble.setLockDeviceLogic(logic)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setLockDelayValue(_ value: Int) {
        prefs.set(value, forKey: "lockDelay")
        ble.proximityTimeout = Double(value)
        syncActiveWiFiProfileIfNeeded { $0.lockDelay = value }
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
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setWakeWithoutUnlockingValue(_ value: Bool) {
        prefs.set(value, forKey: "wakeWithoutUnlocking")
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setTriggerWatchUnlockValue(_ value: Bool) {
        prefs.set(value, forKey: "triggerWatchUnlock")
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
        syncActiveWiFiProfileIfNeeded { profile in
            if profile.unlockModeRaw != nil {
                profile.unlockModeRaw = mode.rawValue
            }
        }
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
        notifyModernUI()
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
        modernUI?.openAboutDialog()
    }

    func performCheckForUpdates(
        presentingWindow: NSWindow? = nil,
        suppressUpToDateModal: Bool = false,
        completion: ((UpdateCheckResult) -> Void)?
    ) {
        checkUpdate(force: true) { [weak self] result in
            DispatchQueue.main.async {
                completion?(result)
                guard let self = self else { return }
                let hostWindow: NSWindow? = (presentingWindow?.isVisible == true) ? presentingWindow : nil
                switch result {
                case .available(let package):
                    savePendingUpdate(package)
                    self.notifyModernUI()
                    self.modernUI?.openUpdateInstallerDialog(package: package)
                case .upToDate:
                    clearPendingUpdate()
                    self.notifyModernUI()
                    if !suppressUpToDateModal {
                        if let hostWindow {
                            let alert = NSAlert()
                            alert.messageText = t("update_up_to_date")
                            alert.window.title = "BLEUnlock"
                            alert.addButton(withTitle: t("ok"))
                            NSApp.activate(ignoringOtherApps: true)
                            alert.beginSheetModal(for: hostWindow, completionHandler: nil)
                        } else {
                            self.infoModal(t("update_up_to_date"))
                        }
                    }
                case .failure(let message):
                    if let hostWindow {
                        let alert = NSAlert()
                        alert.messageText = t("update_check_failed")
                        alert.informativeText = message
                        alert.window.title = "BLEUnlock"
                        alert.addButton(withTitle: t("ok"))
                        NSApp.activate(ignoringOtherApps: true)
                        alert.beginSheetModal(for: hostWindow, completionHandler: nil)
                    } else {
                        self.errorModal(t("update_check_failed"), info: message)
                    }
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
                    self.notifyModernUI()
                    return
                }

                switch result {
                case .available(let package):
                    savePendingUpdate(package)
                case .upToDate:
                    clearPendingUpdate()
                case .failure:
                    break
                }
                self.notifyModernUI()
            }
        }
    }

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
            if let ui = self.modernUI,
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
        migrateLegacyDefaultsIfNeeded()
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
            modernUI = ModernUIController(appDelegate: self)
            button.target = self
            button.action = #selector(handleStatusItemAction(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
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
            self?.verifyKeychainAuthorizationOnDesktopIfNeeded()
        }
        let monitoredUUIDs = loadMonitoredUUIDs()
        // Resolve MAC addresses for monitored devices at startup so cross-correlation works
        if !monitoredUUIDs.isEmpty {
            resolveMonitoredMACsOnStartup(uuids: monitoredUUIDs)
        }
        if !monitoredUUIDs.isEmpty {
            monitorDevices(uuids: monitoredUUIDs)
        } else if !prefs.bool(forKey: hasCompletedOnboardingKey) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.modernUI?.openOnboardingWizard()
            }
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

        let notificationCenter = UNUserNotificationCenter.current()
        notificationCenter.delegate = self
        requestNotificationAuthorization()

        let nc = NSWorkspace.shared.notificationCenter;
        nc.addObserver(self, selector: #selector(onDisplaySleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(onDisplayWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(onSystemSleep), name: NSWorkspace.willSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(onSystemWake), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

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
