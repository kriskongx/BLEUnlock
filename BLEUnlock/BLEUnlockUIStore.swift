import Cocoa
import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

struct UIDeviceRow: Identifiable, Equatable {
    let id: UUID
    let title: String
    let originalTitle: String
    let modelSubtitle: String?
    let subtitle: String?
    let detailSubtitle: String
    let rssi: Int?
    let rssiOffset: Int
    let customAlias: String?
    let role: DeviceRole
    let isMonitored: Bool
    let isPaired: Bool
    let isActiveConnection: Bool
    let symbolName: String
}

enum SettingsTab: Int, CaseIterable, Identifiable {
    case proximity = 0
    case behavior = 1
    case shortcuts = 2
    case general = 3

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .proximity: return t("ui_tab_proximity")
        case .behavior: return t("ui_tab_behavior")
        case .shortcuts: return t("ui_tab_shortcuts")
        case .general: return t("ui_tab_general")
        }
    }

    var symbolName: String {
        switch self {
        case .proximity: return "wave.3.right"
        case .behavior: return "bolt.fill"
        case .shortcuts: return "command"
        case .general: return "gearshape"
        }
    }
}

struct NotificationStatusBadge: Equatable {
    let ok: Bool
    let message: String
}

final class BLEUnlockUIStore: ObservableObject {
    weak var appDelegate: AppDelegate?

    @Published var monitoredDevices: [UIDeviceRow] = []
    @Published var recentDevices: [UIDeviceRow] = []
    @Published var nearbyDevices: [UIDeviceRow] = []
    @Published var summaryText: String = ""
    @Published var strongestRSSI: Int? = nil
    @Published var isConnected: Bool = false
    @Published var isScanning: Bool = false
    @Published var showDetails: Bool = false

    @Published var hasStoredPassword: Bool = false
    @Published var hasPendingUpdate: Bool = false
    @Published var selectedTab: SettingsTab = .proximity

    // Proximity settings
    @Published var unlockEnabled: Bool = true
    @Published var unlockRSSI: Int = -60
    @Published var unlockLogic: UnlockDeviceLogic = .anyClose
    @Published var lockEnabled: Bool = true
    @Published var lockRSSI: Int = -80
    @Published var lockLogic: LockDeviceLogic = .allAway
    @Published var lockDelay: Int = 5
    @Published var lockOnSignalLoss: Bool = true
    @Published var signalTimeout: Int = 60

    // Behavior settings
    @Published var preventLockWhileActive: Bool = false
    @Published var userActivityGraceSeconds: Int = UserActivityIdleGuard.defaultGraceSeconds
    @Published var preventLockDuringPresentation: Bool = false
    @Published var ignoredAssertionProcesses: [String] = []
    @Published var preventLockDuringCall: Bool = false
    @Published var trustedAudioGuardEnabled: Bool = false
    @Published var trustedAudioDevices: [String] = []
    @Published var connectedAudioDevices: [String] = []
    @Published var autoLockSchedule: AutoLockSchedule = .defaultSchedule
    @Published var showPreLockCountdown: Bool = true
    @Published var preLockCountdownSeconds: Int = 3
    @Published var preLockSnoozeSeconds: Int = 60
    @Published var manualLockGraceSeconds: Int = 15
    @Published var wakeOnProximity: Bool = false
    @Published var wakeWithoutUnlocking: Bool = false
    @Published var triggerWatchUnlock: Bool = false
    @Published var adaptiveUnlockFallback: Bool = false
    @Published var adaptiveWatchFallbackSeconds: Int = AdaptiveUnlockPolicy.defaultFallbackDelaySeconds
    @Published var pauseNowPlaying: Bool = false
    @Published var enabledMediaApps: Set<ManagedMediaApp> = ManagedMediaApp.defaultEnabled
    @Published var muteAudioOnLock: Bool = false
    @Published var useScreensaver: Bool = false
    @Published var sleepDisplay: Bool = false
    @Published var trustedWiFiSSIDs: [String] = []
    @Published var knownWiFiSSIDs: [String] = []
    @Published var currentWiFiSSID: String? = nil
    @Published var activeTrustedWiFi: String? = nil
    @Published var hasLocationPermissionForWiFi: Bool = false
    @Published var customScriptEnabled: Bool = false
    @Published var customScripts: [CustomScriptItem] = []
    @Published var notifyOnScriptFailure: Bool = false
    @Published var notifyOnScriptSuccess: Bool = false
    @Published var scriptExecutionHistory: [ScriptExecutionRecord] = []
    @Published var eventNotificationsEnabled: Bool = false
    @Published var eventNotificationChannels: [EventNotificationChannel] = []
    @Published var notificationQuietHours: NotificationQuietHours = .defaultQuietHours
    @Published var notificationTemplate: NotificationTemplateConfig = .defaultTemplate
    @Published var weeklyReportConfig: WeeklyReportConfig = .defaultConfig
    @Published var weeklyReportHistory: [WeeklyReportSnapshot] = []
    @Published var notificationDeliveryHistory: [NotificationDeliveryRecord] = []
    @Published var notificationLastStatuses: [UUID: NotificationStatusBadge] = [:]
    @Published var intrudedOnlyWhenAway: Bool = true
    @Published var appLockGuardRules: [AppLockGuardRule] = []
    @Published var intruderSnapshotEnabled: Bool = false
    @Published var intruderSnapshotSendToNotifications: Bool = true
    @Published var intruderSnapshotCount: Int = 0
    @Published var antiTamperPlayAlarmSound: Bool = false
    @Published var antiTamperRelockOnIntruder: Bool = false
    @Published var powerUnplugAlertEnabled: Bool = false
    @Published var externalStatusExportEnabled: Bool = true
    @Published var wifiProfiles: [WiFiProfile] = []
    @Published var activeWiFiProfileName: String? = nil
    @Published var connectedDisplayNames: [String] = []
    @Published var localSyncFolderPath: String = ""
    @Published var localSyncAutoBackupEnabled: Bool = false
    @Published var localSyncLastBackupAt: Date? = nil
    @Published var passwordBreakerTripped: Bool = false
    @Published var activeLockBlockerHint: String? = nil
    /// Compact variant of `activeLockBlockerHint` for the right-click menu,
    /// where a long sentence would stretch the whole menu.
    @Published var activeLockBlockerMenuHint: String? = nil
    @Published var falseLockSuggestion: FalseLockSuggestion? = nil

    // General settings
    @Published var passiveMode: Bool = false
    @Published var thresholdRSSI: Int = -70
    @Published var launchAtLogin: Bool = false
    @Published var showInDock: Bool = false
    @Published var menuBarDisplayStyle: MenuBarDisplayStyle = .iconOnly
    @Published var autoCheckUpdates: Bool = true
    @Published var quickActions: [QuickActionConfig] = QuickActionConfig.defaultConfigs

    // Pause auto-lock & activity history
    @Published var autoLockPaused: Bool = false
    @Published var remainingPauseMinutes: Int? = nil
    @Published var defaultPausePreset: PausePreset = .minutes30
    @Published var activityHistory: [ActivityEvent] = []

    // Global keyboard shortcuts
    @Published var shortcuts: [HotKeyAction: KeyCombo] = [:]
    @Published var shortcutErrors: Set<HotKeyAction> = []
    @Published var shortcutWarnings: Set<HotKeyAction> = []
    @Published var recordingAction: HotKeyAction? = nil

    // Runtime permissions
    @Published var hasBluetoothPermission: Bool = true
    @Published var hasAccessibilityPermission: Bool = true
    @Published var needsAccessibilityPermission: Bool = true
    @Published var hasKeychainSilentAccess: Bool = true

    var hasMissingPermissions: Bool {
        !hasBluetoothPermission
            || (needsAccessibilityPermission && !hasAccessibilityPermission)
            || !hasKeychainSilentAccess
    }

    var missingPermissionsSummary: String {
        var missing: [String] = []
        if !hasBluetoothPermission {
            missing.append(t("ui_permission_bluetooth"))
        }
        if needsAccessibilityPermission && !hasAccessibilityPermission {
            missing.append(t("ui_permission_accessibility"))
        }
        if !hasKeychainSilentAccess {
            missing.append(t("ui_permission_keychain"))
        }
        return missing.joined(separator: "、")
    }

    private var lastValidUnlockRSSI: Int = -60
    private var lastValidLockRSSI: Int = -80
    private var lastValidPreLockSnoozeSeconds: Int = 60
    private var lastValidManualLockGraceSeconds: Int = 15
    private var lastRefreshTime: TimeInterval = 0
    private var lastPermissionCheckTime: TimeInterval = 0
    private var lastBlockerCheckTime: TimeInterval = 0
    private var pendingRefreshWorkItem: DispatchWorkItem?
    private var pendingNeedsFullRefresh: Bool = false

    var appVersionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        if short.isEmpty { return "BLEUnlock" }
        return build.isEmpty ? "BLEUnlock \(short)" : "BLEUnlock \(short) (\(build))"
    }

    init(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
        refreshNow()
    }

    func scheduleRefresh(signalsOnly: Bool = false) {
        if !signalsOnly {
            pendingNeedsFullRefresh = true
        }
        let now = ProcessInfo.processInfo.systemUptime
        let minInterval: TimeInterval = 0.15
        if now - lastRefreshTime >= minInterval {
            pendingRefreshWorkItem?.cancel()
            pendingRefreshWorkItem = nil
            let full = pendingNeedsFullRefresh || !signalsOnly
            pendingNeedsFullRefresh = false
            if full {
                refreshNow()
            } else {
                refreshSignalsOnly()
            }
            return
        }
        guard pendingRefreshWorkItem == nil else { return }
        let delay = minInterval - (now - lastRefreshTime)
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.pendingRefreshWorkItem = nil
            let full = self.pendingNeedsFullRefresh
            self.pendingNeedsFullRefresh = false
            if full {
                self.refreshNow()
            } else {
                self.refreshSignalsOnly()
            }
        }
        pendingRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func setIfChanged<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<BLEUnlockUIStore, T>, to value: T) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }

    /// Lightweight refresh for high-frequency BLE RSSI/device callbacks (avoids re-reading 40+ prefs & histories).
    func refreshSignalsOnly() {
        guard let app = appDelegate else { return }
        lastRefreshTime = ProcessInfo.processInfo.systemUptime

        let ble = app.ble
        let monitoredSet = ble.monitoredUUIDs

        // Build monitored rows sorted stably by MAC/UUID to prevent jumping as RSSI fluctuates
        let sortedMonitored = monitoredSet.sorted { a, b in
            let keyA = ble.devices[a]?.macAddr ?? a.uuidString
            let keyB = ble.devices[b]?.macAddr ?? b.uuidString
            return keyA.localizedStandardCompare(keyB) == .orderedAscending
        }

        var monitoredRows: [UIDeviceRow] = []
        var bestRSSI: Int? = nil
        var detectedCount = 0

        for uuid in sortedMonitored {
            let device = ble.devices[uuid]
            let rssi = app.displayedRSSI(for: uuid)
            if let r = rssi {
                detectedCount += 1
                if bestRSSI == nil || r > bestRSSI! { bestRSSI = r }
            }
            let rawTitle = device?.displayPrimaryTitle() ?? app.monitoredDeviceTitle(uuid: uuid)
            let originalTitle: String
            if app.isRawIdentifierName(rawTitle), let cached = app.cachedFriendlyName(for: uuid) {
                originalTitle = cached
            } else {
                originalTitle = rawTitle
            }
            let customAlias = app.deviceAlias(for: uuid)
            let title = customAlias ?? originalTitle
            let offset = app.deviceRSSIOffset(for: uuid)
            let role = app.deviceRole(for: uuid)
            let modelSub = device?.displayModelSubtitle()
            var subtitleParts: [String] = []
            if customAlias != nil {
                subtitleParts.append(modelSub ?? originalTitle)
            } else if let m = modelSub {
                subtitleParts.append(m)
            }
            if role == .unlockOnly {
                subtitleParts.append(t("ui_role_unlock_only"))
            } else if role == .lockOnly {
                subtitleParts.append(t("ui_role_lock_only"))
            }
            if offset != 0 {
                subtitleParts.append(String(format: "%+d dBm", offset))
            }
            if rssi == nil {
                subtitleParts.append(t("not_detected"))
            }
            let subtitle: String? = subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · ")
            let active = ble.monitoredStates[uuid]?.active == true
            monitoredRows.append(UIDeviceRow(
                id: uuid,
                title: title,
                originalTitle: originalTitle,
                modelSubtitle: modelSub,
                subtitle: subtitle,
                detailSubtitle: Self.detailText(uuid: uuid, mac: device?.macAddr, model: modelSub),
                rssi: rssi,
                rssiOffset: offset,
                customAlias: customAlias,
                role: role,
                isMonitored: true,
                isPaired: device?.macAddr != nil,
                isActiveConnection: active,
                symbolName: Self.symbolName(for: device, fallbackTitle: originalTitle)
            ))
        }

        // Build nearby unmonitored rows preserving discovery order (with duplicate suppression)
        let recentRecords = app.recentDeviceRecords
        let recentUUIDs = Set(recentRecords.map(\.uuid))
        let recentMACs = Set(recentRecords.compactMap { $0.macAddr.map(canonicalMAC) })
        var nearbyRows: [UIDeviceRow] = []
        var seenUUIDs = Set<UUID>()
        let candidateUUIDs = app.deviceInsertionOrder + ble.devices.keys.filter { !app.deviceInsertionOrder.contains($0) }
        for uuid in candidateUUIDs {
            guard !monitoredSet.contains(uuid), !seenUUIDs.contains(uuid) else { continue }
            guard let device = ble.devices[uuid], device.isVisible else { continue }
            // Recently removed devices live in the Recent Devices section instead
            // of being duplicated under Nearby Devices.
            if recentUUIDs.contains(uuid) { continue }
            if let mac = device.macAddr, recentMACs.contains(canonicalMAC(mac)) { continue }
            // Skip if exact MAC or real identifying name duplicates a monitored device
            if let mac = device.macAddr {
                let norm = canonicalMAC(mac)
                if monitoredSet.contains(where: { ble.devices[$0]?.macAddr.map(canonicalMAC) == norm }) {
                    continue
                }
            }
            if let realName = device.resolvedIdentifyingName() {
                let devMAC = device.macAddr.map(canonicalMAC)
                if monitoredSet.contains(where: { mUUID in
                    guard let mDev = ble.devices[mUUID], let mMAC = mDev.macAddr else { return false }
                    // Two devices with distinct known MACs are physically separate even if they share a name.
                    if let devMAC, canonicalMAC(mMAC) != devMAC { return false }
                    return mDev.resolvedIdentifyingName() == realName
                }) {
                    continue
                }
            }
            seenUUIDs.insert(uuid)
            let originalTitle = device.displayPrimaryTitle()
            let customAlias = app.deviceAlias(for: uuid)
            let title = customAlias ?? originalTitle
            let offset = app.deviceRSSIOffset(for: uuid)
            let rssi = app.displayedRSSI(for: uuid)
            let modelSub = device.displayModelSubtitle()
            var subtitleParts: [String] = []
            if customAlias != nil {
                subtitleParts.append(modelSub ?? originalTitle)
            } else if let m = modelSub {
                subtitleParts.append(m)
            }
            if offset != 0 {
                subtitleParts.append(String(format: "%+d dBm", offset))
            }
            nearbyRows.append(UIDeviceRow(
                id: uuid,
                title: title,
                originalTitle: originalTitle,
                modelSubtitle: modelSub,
                subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
                detailSubtitle: Self.detailText(uuid: uuid, mac: device.macAddr, model: modelSub),
                rssi: rssi,
                rssiOffset: offset,
                customAlias: customAlias,
                role: .both,
                isMonitored: false,
                isPaired: device.macAddr != nil,
                isActiveConnection: false,
                symbolName: Self.symbolName(for: device, fallbackTitle: originalTitle)
            ))
        }

        // Recently removed devices: prefer live info when the device is still
        // around (or has rotated UUID but keeps the same MAC), otherwise fall
        // back to the snapshot captured when it was removed.
        var recentRows: [UIDeviceRow] = []
        for record in recentRecords {
            if monitoredSet.contains(record.uuid) { continue }
            let recordMAC = record.macAddr.map(canonicalMAC)
            if let recordMAC, monitoredSet.contains(where: { ble.devices[$0]?.macAddr.map(canonicalMAC) == recordMAC }) {
                continue
            }
            let liveMatch = ble.devices[record.uuid] ?? ble.devices.values.first { dev in
                guard let m = dev.macAddr, let recordMAC else { return false }
                return canonicalMAC(m) == recordMAC
            }
            let rowID = liveMatch?.uuid ?? record.uuid
            if monitoredSet.contains(rowID) { continue }
            let originalTitle = liveMatch?.displayPrimaryTitle() ?? record.title
            let customAlias = app.deviceAlias(for: rowID)
            let title = customAlias ?? originalTitle
            let offset = app.deviceRSSIOffset(for: rowID)
            let rssi = liveMatch?.isVisible == true ? app.displayedRSSI(for: rowID) : nil
            let modelSub = liveMatch?.displayModelSubtitle() ?? record.modelSubtitle
            var subtitleParts: [String] = []
            if customAlias != nil {
                subtitleParts.append(modelSub ?? originalTitle)
            } else if let modelSub {
                subtitleParts.append(modelSub)
            }
            if offset != 0 {
                subtitleParts.append(String(format: "%+d dBm", offset))
            }
            if rssi == nil {
                subtitleParts.append(t("not_detected"))
            }
            let mac = liveMatch?.macAddr ?? record.macAddr
            recentRows.append(UIDeviceRow(
                id: rowID,
                title: title,
                originalTitle: originalTitle,
                modelSubtitle: modelSub,
                subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
                detailSubtitle: Self.detailText(uuid: rowID, mac: mac, model: modelSub),
                rssi: rssi,
                rssiOffset: offset,
                customAlias: customAlias,
                role: .both,
                isMonitored: false,
                isPaired: mac != nil,
                isActiveConnection: false,
                symbolName: Self.symbolName(for: liveMatch, fallbackTitle: originalTitle)
            ))
        }

        setIfChanged(\.monitoredDevices, to: monitoredRows.sorted(by: Self.sortByNameLength))
        setIfChanged(\.recentDevices, to: recentRows)
        setIfChanged(\.nearbyDevices, to: nearbyRows.sorted(by: Self.sortByNameLength))
        setIfChanged(\.strongestRSSI, to: bestRSSI)
        setIfChanged(\.isConnected, to: detectedCount > 0)
        setIfChanged(\.isScanning, to: ble.menuScanning)
        setIfChanged(\.summaryText, to: app.monitoredSummaryTitle())
    }

    func refreshNow() {
        guard let app = appDelegate else { return }
        refreshSignalsOnly()
        let ble = app.ble

        // Settings state
        setIfChanged(\.hasStoredPassword, to: app.hasStoredPassword())
        setIfChanged(\.hasPendingUpdate, to: pendingUpdate() != nil)

        if ble.unlockRSSI != ble.UNLOCK_DISABLED {
            setIfChanged(\.unlockEnabled, to: true)
            setIfChanged(\.unlockRSSI, to: ble.unlockRSSI)
            self.lastValidUnlockRSSI = ble.unlockRSSI
        } else {
            setIfChanged(\.unlockEnabled, to: false)
        }
        setIfChanged(\.unlockLogic, to: ble.unlockDeviceLogic)

        if ble.lockRSSI != ble.LOCK_DISABLED {
            setIfChanged(\.lockEnabled, to: true)
            setIfChanged(\.lockRSSI, to: ble.lockRSSI)
            self.lastValidLockRSSI = ble.lockRSSI
        } else {
            setIfChanged(\.lockEnabled, to: false)
        }
        setIfChanged(\.lockLogic, to: ble.lockDeviceLogic)
        setIfChanged(\.lockDelay, to: Int(ble.proximityTimeout))
        setIfChanged(\.lockOnSignalLoss, to: ble.lockOnSignalLoss)
        setIfChanged(\.signalTimeout, to: Int(ble.signalTimeout))

        setIfChanged(\.preventLockWhileActive, to: app.prefs.bool(forKey: "preventLockWhileActive"))
        setIfChanged(\.userActivityGraceSeconds, to: app.userActivityGraceSeconds())
        setIfChanged(\.preventLockDuringPresentation, to: app.prefs.bool(forKey: "preventLockDuringPresentation"))
        setIfChanged(\.ignoredAssertionProcesses, to: app.ignoredAssertionProcesses())
        setIfChanged(\.preventLockDuringCall, to: app.isPreventLockDuringCallEnabled())
        setIfChanged(\.trustedAudioGuardEnabled, to: app.isTrustedAudioGuardEnabled())
        setIfChanged(\.trustedAudioDevices, to: app.trustedAudioDevices())
        setIfChanged(\.autoLockSchedule, to: app.autoLockSchedule())
        setIfChanged(\.showPreLockCountdown, to: app.isPreLockCountdownEnabled())
        setIfChanged(\.preLockCountdownSeconds, to: app.preLockCountdownSeconds())
        let snooze = app.preLockSnoozeSeconds()
        setIfChanged(\.preLockSnoozeSeconds, to: snooze)
        if snooze > 0 { lastValidPreLockSnoozeSeconds = snooze }
        let manualGrace = app.manualLockGraceSeconds()
        setIfChanged(\.manualLockGraceSeconds, to: manualGrace)
        if manualGrace > 0 { lastValidManualLockGraceSeconds = manualGrace }
        setIfChanged(\.wakeOnProximity, to: app.prefs.bool(forKey: "wakeOnProximity"))
        setIfChanged(\.wakeWithoutUnlocking, to: app.prefs.bool(forKey: "wakeWithoutUnlocking"))
        setIfChanged(\.triggerWatchUnlock, to: app.prefs.bool(forKey: "triggerWatchUnlock"))
        setIfChanged(\.adaptiveUnlockFallback, to: app.prefs.bool(forKey: adaptiveUnlockFallbackKey))
        setIfChanged(\.adaptiveWatchFallbackSeconds, to: app.adaptiveWatchFallbackSeconds())
        setIfChanged(\.pauseNowPlaying, to: app.prefs.bool(forKey: "pauseItunes"))
        setIfChanged(\.enabledMediaApps, to: app.enabledMediaApps())
        setIfChanged(\.muteAudioOnLock, to: app.isMuteAudioOnLockEnabled())
        setIfChanged(\.useScreensaver, to: app.prefs.bool(forKey: "screensaver"))
        setIfChanged(\.sleepDisplay, to: app.prefs.bool(forKey: "sleepDisplay"))
        setIfChanged(\.trustedWiFiSSIDs, to: app.trustedWiFiSSIDs())
        setIfChanged(\.customScriptEnabled, to: app.isCustomScriptEnabled())
        setIfChanged(\.customScripts, to: app.customScripts())
        setIfChanged(\.notifyOnScriptFailure, to: app.isNotifyOnScriptFailureEnabled())
        setIfChanged(\.notifyOnScriptSuccess, to: app.isNotifyOnScriptSuccessEnabled())
        setIfChanged(\.scriptExecutionHistory, to: app.scriptExecutionHistory)
        setIfChanged(\.eventNotificationsEnabled, to: app.isEventNotificationsEnabled())
        setIfChanged(\.eventNotificationChannels, to: app.eventNotificationChannels())
        setIfChanged(\.notificationQuietHours, to: app.notificationQuietHours())
        setIfChanged(\.notificationTemplate, to: app.notificationTemplate())
        setIfChanged(\.weeklyReportConfig, to: app.weeklyReportConfig())
        setIfChanged(\.weeklyReportHistory, to: app.weeklyReportHistory())
        setIfChanged(\.notificationDeliveryHistory, to: app.notificationDeliveryHistory)
        let mappedNotifStatuses = app.notificationLastStatuses.mapValues {
            NotificationStatusBadge(ok: $0.ok, message: $0.message)
        }
        setIfChanged(\.notificationLastStatuses, to: mappedNotifStatuses)
        setIfChanged(\.intrudedOnlyWhenAway, to: app.isIntrudedOnlyWhenAwayEnabled())
        setIfChanged(\.appLockGuardRules, to: app.appLockGuardRules())
        setIfChanged(\.intruderSnapshotEnabled, to: app.isIntruderSnapshotEnabled())
        setIfChanged(\.intruderSnapshotSendToNotifications, to: app.isIntruderSnapshotSendToNotificationsEnabled())
        setIfChanged(\.intruderSnapshotCount, to: app.intruderSnapshotCount())
        setIfChanged(\.antiTamperPlayAlarmSound, to: app.isAntiTamperPlayAlarmSoundEnabled())
        setIfChanged(\.antiTamperRelockOnIntruder, to: app.isAntiTamperRelockOnIntruderEnabled())
        setIfChanged(\.powerUnplugAlertEnabled, to: app.isPowerUnplugAlertEnabled())
        setIfChanged(\.externalStatusExportEnabled, to: app.isExternalStatusExportEnabled())
        setIfChanged(\.wifiProfiles, to: app.wifiProfiles())
        setIfChanged(\.activeWiFiProfileName, to: app.activeWiFiProfileName)

        setIfChanged(\.passiveMode, to: app.prefs.bool(forKey: "passiveMode"))
        setIfChanged(\.thresholdRSSI, to: ble.thresholdRSSI)
        setIfChanged(\.launchAtLogin, to: app.isLaunchAtLoginEnabled())
        setIfChanged(\.showInDock, to: app.prefs.bool(forKey: "showInDock"))
        setIfChanged(\.menuBarDisplayStyle, to: app.menuBarDisplayStyle())
        setIfChanged(\.autoCheckUpdates, to: automaticUpdateChecksEnabled())
        setIfChanged(\.quickActions, to: app.loadQuickActions())
        setIfChanged(\.connectedDisplayNames, to: SystemContextDetector.connectedDisplayNames())
        setIfChanged(\.localSyncFolderPath, to: app.localSyncBackupFolderPath())
        setIfChanged(\.localSyncAutoBackupEnabled, to: app.isLocalSyncAutoBackupEnabled())
        setIfChanged(\.localSyncLastBackupAt, to: app.localSyncLastBackupDate())
        setIfChanged(\.passwordBreakerTripped, to: app.passwordUnlockBreaker.isTripped)
        setIfChanged(\.falseLockSuggestion, to: app.currentFalseLockSuggestion())

        app.syncAutoLockPauseExpiration()
        setIfChanged(\.autoLockPaused, to: app.autoLockPaused)
        setIfChanged(\.remainingPauseMinutes, to: app.remainingPauseMinutes())
        setIfChanged(\.defaultPausePreset, to: app.defaultPausePreset())
        setIfChanged(\.activityHistory, to: app.activityHistory)

        var loadedShortcuts: [HotKeyAction: KeyCombo] = [:]
        var errored: Set<HotKeyAction> = []
        var warned: Set<HotKeyAction> = []
        for action in HotKeyAction.allCases {
            if let combo = app.hotKeyManager.combo(for: action) {
                loadedShortcuts[action] = combo
                if combo.isLikelySystemReserved {
                    warned.insert(action)
                }
            }
            if app.hotKeyManager.hasRegistrationError(for: action) {
                errored.insert(action)
            }
        }
        setIfChanged(\.shortcuts, to: loadedShortcuts)
        setIfChanged(\.shortcutErrors, to: errored)
        setIfChanged(\.shortcutWarnings, to: warned)

        let now = ProcessInfo.processInfo.systemUptime
        if now - lastPermissionCheckTime >= 1.5 || lastPermissionCheckTime == 0 {
            refreshPermissionsNow()
        }
        if now - lastBlockerCheckTime >= 1.5 || lastBlockerCheckTime == 0 {
            lastBlockerCheckTime = now
            setIfChanged(\.connectedAudioDevices, to: SystemContextDetector.connectedAudioOutputDeviceNames())
            var blocker: String? = nil
            var menuBlocker: String? = nil
            if let audioDev = app.activeTrustedAudioDeviceName() {
                blocker = String(format: t("ui_popover_status_audio_guard"), audioDev)
                menuBlocker = String(format: t("ui_menu_blocker_audio"), audioDev)
            } else if let rule = app.activeAppLockGuardRule() {
                blocker = String(format: t("ui_popover_status_app_guard"), rule.appName)
                menuBlocker = String(format: t("ui_menu_blocker_app"), rule.appName)
            } else if app.isPreventLockDuringCallEnabled(), let media = app.activeCallMediaDescription() {
                blocker = String(format: t("ui_popover_status_call"), media)
                menuBlocker = String(format: t("ui_menu_blocker_call"), media)
            } else if app.prefs.bool(forKey: preventLockDuringPresentationKey),
                      let assertion = app.activeDisplaySleepAssertion() {
                blocker = String(format: t("ui_popover_status_assertion"), assertion.processName)
                menuBlocker = String(format: t("ui_menu_blocker_assertion"), assertion.processName)
            }
            setIfChanged(\.activeLockBlockerHint, to: blocker)
            setIfChanged(\.activeLockBlockerMenuHint, to: menuBlocker)
        }
    }

    func refreshPermissionsNow() {
        guard let app = appDelegate else { return }
        lastPermissionCheckTime = ProcessInfo.processInfo.systemUptime
        setIfChanged(\.hasBluetoothPermission, to: app.ble.isBluetoothAuthorized)
        setIfChanged(\.needsAccessibilityPermission, to: app.requiresAccessibilityPermission())
        setIfChanged(\.hasAccessibilityPermission, to: app.checkAccessibility(showPrompt: false))
        setIfChanged(\.hasKeychainSilentAccess, to: !app.isKeychainSilentAuthorizationNeeded())
        setIfChanged(\.currentWiFiSSID, to: app.currentWiFiSSID())
        setIfChanged(\.activeTrustedWiFi, to: app.activeTrustedWiFiSSID())
        setIfChanged(\.hasLocationPermissionForWiFi, to: app.isLocationAuthorizedForWiFi())
    }

    func refreshKnownWiFiSSIDs() {
        appDelegate?.loadKnownWiFiSSIDs { [weak self] list in
            self?.setIfChanged(\.knownWiFiSSIDs, to: list)
        }
    }

    func requestLocationPermissionForWiFi() {
        appDelegate?.requestLocationPermissionForWiFi()
        refreshPermissionsNow()
    }

    func pauseAutoLock(duration: TimeInterval?) {
        appDelegate?.pauseAutoLock(duration: duration)
        refreshNow()
    }

    func resumeAutoLock() {
        appDelegate?.resumeAutoLock()
        refreshNow()
    }

    func setDefaultPausePreset(_ preset: PausePreset) {
        appDelegate?.setDefaultPausePreset(preset)
        refreshNow()
    }

    func setPreventLockDuringPresentation(_ enabled: Bool) {
        appDelegate?.setPreventLockDuringPresentation(enabled)
        refreshNow()
    }

    func setShowPreLockCountdown(_ enabled: Bool) {
        appDelegate?.setPreLockCountdownEnabled(enabled)
        refreshNow()
    }

    func setPreLockCountdownSeconds(_ seconds: Int) {
        appDelegate?.setPreLockCountdownSeconds(seconds)
        refreshNow()
    }

    func setPreLockSnoozeSeconds(_ seconds: Int) {
        if seconds > 0 { lastValidPreLockSnoozeSeconds = seconds }
        appDelegate?.setPreLockSnoozeSeconds(seconds)
        refreshNow()
    }

    func setPreLockSnoozeEnabled(_ enabled: Bool) {
        setPreLockSnoozeSeconds(enabled ? lastValidPreLockSnoozeSeconds : 0)
    }

    func setManualLockGraceSeconds(_ seconds: Int) {
        if seconds > 0 { lastValidManualLockGraceSeconds = seconds }
        appDelegate?.setManualLockGraceSeconds(seconds)
        refreshNow()
    }

    func setManualLockGraceEnabled(_ enabled: Bool) {
        setManualLockGraceSeconds(enabled ? lastValidManualLockGraceSeconds : 0)
    }

    func setPreventLockDuringCall(_ enabled: Bool) {
        appDelegate?.setPreventLockDuringCall(enabled)
        refreshNow()
    }

    func setMuteAudioOnLock(_ enabled: Bool) {
        appDelegate?.setMuteAudioOnLock(enabled)
        refreshNow()
    }

    func setAutoLockSchedule(_ schedule: AutoLockSchedule) {
        appDelegate?.setAutoLockSchedule(schedule)
        refreshNow()
    }

    func addIgnoredAssertionProcess(_ name: String) {
        appDelegate?.addIgnoredAssertionProcess(name)
        refreshNow()
    }

    func removeIgnoredAssertionProcess(_ name: String) {
        appDelegate?.removeIgnoredAssertionProcess(name)
        refreshNow()
    }

    func moveIgnoredAssertionProcess(from sourceIndex: Int, to destinationIndex: Int) {
        appDelegate?.moveIgnoredAssertionProcess(from: sourceIndex, to: destinationIndex)
        refreshNow()
    }

    func calibrateUnlockThresholdToCurrentRSSI() {
        _ = appDelegate?.calibrateUnlockThresholdToCurrentRSSI()
        refreshNow()
    }

    func calibrateLockThresholdToCurrentRSSI() {
        _ = appDelegate?.calibrateLockThresholdToCurrentRSSI()
        refreshNow()
    }

    func setDeviceRole(_ role: DeviceRole, for uuid: UUID) {
        appDelegate?.setDeviceRole(role, for: uuid)
        refreshNow()
    }

    func rssiSamples(for uuid: UUID) -> [RSSISamplePoint] {
        appDelegate?.rssiHistory.samples(for: uuid, now: ProcessInfo.processInfo.systemUptime, windowSeconds: 60.0) ?? []
    }

    func setCustomScriptItemTriggers(id: UUID, triggers: Set<ScriptTriggerEvent>) {
        appDelegate?.setCustomScriptItemTriggers(id: id, triggers: triggers)
        refreshNow()
    }

    func setCustomScriptItemArguments(id: UUID, arguments: String) {
        appDelegate?.setCustomScriptItemArguments(id: id, arguments: arguments)
        refreshNow()
    }

    func setCustomScriptItemUseLoginShell(id: UUID, useLoginShell: Bool) {
        appDelegate?.setCustomScriptItemUseLoginShell(id: id, useLoginShell: useLoginShell)
        refreshNow()
    }

    func setCustomScriptItemTimeout(id: UUID, timeoutSeconds: Int) {
        appDelegate?.setCustomScriptItemTimeout(id: id, timeoutSeconds: timeoutSeconds)
        refreshNow()
    }

    func setCustomScriptItemCooldown(id: UUID, cooldownSeconds: Int) {
        appDelegate?.setCustomScriptItemCooldown(id: id, cooldownSeconds: cooldownSeconds)
        refreshNow()
    }

    func setCustomScriptItemCustomEnv(id: UUID, customEnv: String) {
        appDelegate?.setCustomScriptItemCustomEnv(id: id, customEnv: customEnv)
        refreshNow()
    }

    func setNotifyOnScriptFailure(_ enabled: Bool) {
        appDelegate?.setNotifyOnScriptFailureEnabled(enabled)
        refreshNow()
    }

    func setNotifyOnScriptSuccess(_ enabled: Bool) {
        appDelegate?.setNotifyOnScriptSuccessEnabled(enabled)
        refreshNow()
    }

    func stopRunningScript(recordId: UUID) {
        appDelegate?.stopRunningScript(recordId: recordId)
        refreshNow()
    }

    func rerunScriptRecord(recordId: UUID) {
        _ = appDelegate?.rerunScriptRecord(recordId: recordId)
        refreshNow()
    }

    func clearScriptExecutionHistory() {
        appDelegate?.clearScriptExecutionHistory()
        refreshNow()
    }

    func setNotificationQuietHours(_ qh: NotificationQuietHours) {
        appDelegate?.setNotificationQuietHours(qh)
        refreshNow()
    }

    func setNotificationTemplate(_ tpl: NotificationTemplateConfig) {
        appDelegate?.setNotificationTemplate(tpl)
        refreshNow()
    }

    func saveWeeklyReportConfig(_ config: WeeklyReportConfig) {
        appDelegate?.saveWeeklyReportConfig(config)
        refreshNow()
    }

    func buildCurrentWeeklyReportSnapshot(periodDays: Int? = nil) -> WeeklyReportSnapshot? {
        appDelegate?.buildCurrentWeeklyReportSnapshot(periodDays: periodDays)
    }

    func generateWeeklyReport(includeAI: Bool, periodDays: Int? = nil, completion: @escaping (WeeklyReportSnapshot, String?) -> Void) {
        appDelegate?.generateWeeklyReport(includeAI: includeAI, periodDays: periodDays, saveToHistory: true) { [weak self] snap, aiErr in
            self?.refreshNow()
            completion(snap, aiErr)
        }
    }

    func analyzeExistingWeeklyReport(_ snapshot: WeeklyReportSnapshot, completion: @escaping (Result<WeeklyReportSnapshot, AIAnalysisError>) -> Void) {
        appDelegate?.analyzeExistingWeeklyReport(snapshot) { [weak self] result in
            self?.refreshNow()
            completion(result)
        }
    }

    func sendWeeklyReport(snapshot: WeeklyReportSnapshot, channelIDs: [UUID]? = nil, completion: @escaping (Result<Int, EventNotificationError>) -> Void) {
        appDelegate?.sendWeeklyReport(snapshot: snapshot, channelIDs: channelIDs) { [weak self] result in
            self?.refreshNow()
            completion(result)
        }
    }

    func testAIAnalysisConfig(_ config: AIAnalysisConfig, completion: @escaping (Result<String, AIAnalysisError>) -> Void) {
        appDelegate?.testAIAnalysisConfig(config, completion: completion)
    }

    func clearWeeklyReportHistory() {
        appDelegate?.clearWeeklyReportHistory()
        refreshNow()
    }

    // MARK: App Lock Guard, Anti-Tamper, Calibration & External Status

    func addAppLockGuardRule(bundleIdentifier: String, appName: String, matchMode: AppGuardMatchMode = .frontmost) {
        appDelegate?.addAppLockGuardRule(bundleIdentifier: bundleIdentifier, appName: appName, matchMode: matchMode)
        refreshNow()
    }

    func removeAppLockGuardRule(id: UUID) {
        appDelegate?.removeAppLockGuardRule(id: id)
        refreshNow()
    }

    func moveAppLockGuardRule(from sourceIndex: Int, to destinationIndex: Int) {
        appDelegate?.moveAppLockGuardRule(from: sourceIndex, to: destinationIndex)
        refreshNow()
    }

    func setAppLockGuardRuleEnabled(id: UUID, enabled: Bool) {
        appDelegate?.setAppLockGuardRuleEnabled(id: id, enabled: enabled)
        refreshNow()
    }

    func setAppLockGuardRuleMatchMode(id: UUID, mode: AppGuardMatchMode) {
        appDelegate?.setAppLockGuardRuleMatchMode(id: id, mode: mode)
        refreshNow()
    }

    func runningUserApplications() -> [(bundleIdentifier: String, appName: String)] {
        appDelegate?.runningUserApplications() ?? []
    }

    func pickApplicationForLockGuard() {
        appDelegate?.pickApplicationForLockGuard()
        refreshNow()
    }

    func activeDisplaySleepAssertionProcesses() -> [String] {
        appDelegate?.activeDisplaySleepAssertionProcesses() ?? []
    }

    func pickApplicationForAssertionWhitelist() {
        appDelegate?.pickApplicationForAssertionWhitelist()
        refreshNow()
    }

    func setIntruderSnapshotEnabled(_ enabled: Bool) {
        appDelegate?.setIntruderSnapshotEnabled(enabled)
        refreshNow()
    }

    func setIntruderSnapshotSendToNotifications(_ enabled: Bool) {
        appDelegate?.setIntruderSnapshotSendToNotificationsEnabled(enabled)
        refreshNow()
    }

    func testIntruderSnapshot(completion: @escaping (Result<URL, Error>) -> Void) {
        appDelegate?.captureIntruderSnapshot(isTest: true) { [weak self] result in
            self?.refreshNow()
            completion(result)
        }
    }

    func openIntruderSnapshotsFolder() {
        appDelegate?.openIntruderSnapshotsFolder()
    }

    func clearIntruderSnapshots() {
        appDelegate?.clearIntruderSnapshots()
        refreshNow()
    }

    func setPowerUnplugAlertEnabled(_ enabled: Bool) {
        appDelegate?.setPowerUnplugAlertEnabled(enabled)
        refreshNow()
    }

    func setExternalStatusExportEnabled(_ enabled: Bool) {
        appDelegate?.setExternalStatusExportEnabled(enabled)
        refreshNow()
    }

    func openExternalStatusFileInFinder() {
        appDelegate?.openExternalStatusFileInFinder()
    }

    func applyDistanceCalibration(_ rec: DistanceCalibrationRecommendation, targetProfileID: UUID?) {
        guard let app = appDelegate else { return }
        if let profileID = targetProfileID {
            var list = app.wifiProfiles()
            if let idx = list.firstIndex(where: { $0.id == profileID }) {
                list[idx].unlockRSSI = rec.recommendedUnlockRSSI
                list[idx].lockRSSI = rec.recommendedLockRSSI
                list[idx].lockDelay = rec.recommendedAwayDelay
                app.saveWiFiProfiles(list)
            }
        } else {
            app.setUnlockRSSIValue(rec.recommendedUnlockRSSI)
            app.setLockRSSIValue(rec.recommendedLockRSSI)
            app.setLockDelayValue(rec.recommendedAwayDelay)
        }
        AppLogger.shared.log(.bluetooth, "应用距离校准推荐：解锁=\(rec.recommendedUnlockRSSI) dBm，锁定=\(rec.recommendedLockRSSI) dBm，延迟=\(rec.recommendedAwayDelay)s")
        refreshNow()
    }

    func clearNotificationDeliveryHistory() {
        appDelegate?.clearNotificationDeliveryHistory()
        refreshNow()
    }

    func retryNotificationDelivery(recordId: UUID) {
        appDelegate?.retryNotificationDelivery(recordId: recordId)
        refreshNow()
    }

    func setIntrudedOnlyWhenAway(_ enabled: Bool) {
        appDelegate?.setIntrudedOnlyWhenAwayEnabled(enabled)
        refreshNow()
    }

    func upsertWiFiProfile(_ profile: WiFiProfile) {
        appDelegate?.upsertWiFiProfile(profile)
        refreshNow()
    }

    func removeWiFiProfile(id: UUID) {
        appDelegate?.removeWiFiProfile(id: id)
        refreshNow()
    }

    func moveWiFiProfile(from sourceIndex: Int, to destinationIndex: Int) {
        appDelegate?.moveWiFiProfile(from: sourceIndex, to: destinationIndex)
        refreshNow()
    }

    func activateManualWiFiProfile(name: String?) {
        appDelegate?.activateManualWiFiProfile(name: name)
        refreshNow()
    }

    func chooseLocalSyncBackupFolder() {
        appDelegate?.chooseLocalSyncBackupFolder()
        refreshNow()
    }

    func setLocalSyncAutoBackupEnabled(_ enabled: Bool) {
        appDelegate?.setLocalSyncAutoBackupEnabled(enabled)
        refreshNow()
    }

    func backupToLocalSyncFolder() {
        appDelegate?.backupToLocalSyncFolder(silent: false)
        refreshNow()
    }

    func restoreFromLocalSyncFolder() {
        appDelegate?.restoreFromLocalSyncFolder()
        refreshNow()
    }

    func resetPasswordUnlockBreaker() {
        appDelegate?.resetPasswordUnlockBreaker()
        refreshNow()
    }

    func setEventNotificationsEnabled(_ enabled: Bool) {
        appDelegate?.setEventNotificationsEnabled(enabled)
        refreshNow()
    }

    func upsertEventNotificationChannel(_ channel: EventNotificationChannel) {
        appDelegate?.upsertEventNotificationChannel(channel)
        refreshNow()
    }

    func setEventNotificationChannelEnabled(id: UUID, enabled: Bool) {
        appDelegate?.setEventNotificationChannelEnabled(id: id, enabled: enabled)
        refreshNow()
    }

    func setEventNotificationChannelTriggers(id: UUID, triggers: Set<ScriptTriggerEvent>) {
        appDelegate?.setEventNotificationChannelTriggers(id: id, triggers: triggers)
        refreshNow()
    }

    func removeEventNotificationChannel(id: UUID) {
        appDelegate?.removeEventNotificationChannel(id: id)
        refreshNow()
    }

    func moveEventNotificationChannel(from sourceIndex: Int, to destinationIndex: Int) {
        appDelegate?.moveEventNotificationChannel(from: sourceIndex, to: destinationIndex)
        refreshNow()
    }

    func testEventNotificationChannel(
        _ channel: EventNotificationChannel,
        completion: @escaping (Result<Int, EventNotificationError>) -> Void
    ) {
        appDelegate?.testEventNotificationChannel(channel, completion: completion)
    }

    func testCustomScript(at path: String, id: UUID) -> Bool {
        appDelegate?.testCustomScript(at: path, id: id) ?? false
    }

    func exportActivityHistoryCSV() {
        appDelegate?.exportActivityHistoryCSV()
    }

    func exportConfigurationJSON() {
        appDelegate?.exportConfigurationJSON()
    }

    func importConfigurationJSON() {
        appDelegate?.importConfigurationJSON()
        refreshNow()
    }

    func addTrustedWiFi(_ ssid: String) {
        appDelegate?.addTrustedWiFi(ssid)
        refreshPermissionsNow()
        refreshNow()
    }

    func removeTrustedWiFi(_ ssid: String) {
        appDelegate?.removeTrustedWiFi(ssid)
        refreshPermissionsNow()
        refreshNow()
    }

    func toggleTrustedWiFi(_ ssid: String) {
        appDelegate?.toggleTrustedWiFi(ssid)
        refreshPermissionsNow()
        refreshNow()
    }

    func moveTrustedWiFi(from sourceIndex: Int, to destinationIndex: Int) {
        appDelegate?.moveTrustedWiFi(from: sourceIndex, to: destinationIndex)
        refreshNow()
    }

    func setCustomScriptEnabled(_ enabled: Bool) {
        appDelegate?.setCustomScriptEnabled(enabled)
        refreshNow()
    }

    func addCustomScripts(paths: [String]) {
        appDelegate?.addCustomScripts(paths: paths)
        refreshNow()
    }

    func duplicateCustomScriptItem(id: UUID) {
        appDelegate?.duplicateCustomScriptItem(id: id)
        refreshNow()
    }

    func setCustomScriptItemEnabled(id: UUID, enabled: Bool) {
        appDelegate?.setCustomScriptItemEnabled(id: id, enabled: enabled)
        refreshNow()
    }

    func removeCustomScriptItem(id: UUID) {
        appDelegate?.removeCustomScriptItem(id: id)
        refreshNow()
    }

    func moveCustomScript(from sourceIndex: Int, to destinationIndex: Int) {
        appDelegate?.moveCustomScript(from: sourceIndex, to: destinationIndex)
        refreshNow()
    }

    func testCustomScript(at path: String) -> Bool {
        appDelegate?.testCustomScript(at: path) ?? false
    }

    func setMenuBarDisplayStyle(_ style: MenuBarDisplayStyle) {
        appDelegate?.setMenuBarDisplayStyle(style)
        refreshNow()
    }

    func setDeviceAlias(_ alias: String?, for uuid: UUID) {
        appDelegate?.setDeviceAlias(alias, for: uuid)
        refreshNow()
    }

    func setDeviceRSSIOffset(_ offset: Int, for uuid: UUID) {
        appDelegate?.setDeviceRSSIOffset(offset, for: uuid)
        refreshNow()
    }

    func clearActivityHistory() {
        appDelegate?.clearActivityHistory()
        refreshNow()
    }

    func removeActivityEvent(id: UUID) {
        appDelegate?.removeActivityEvent(id: id)
        refreshNow()
    }

    func openAccessibilitySettings() {
        appDelegate?.openAccessibilitySettings()
        refreshPermissionsNow()
    }

    func openBluetoothPrivacySettings() {
        appDelegate?.openBluetoothPrivacySettings()
        refreshPermissionsNow()
    }

    func authorizeKeychainAccess() {
        appDelegate?.authorizeKeychainAccessOnDesktop()
    }

    func recheckPermissions() {
        appDelegate?.recheckPermissions()
        refreshPermissionsNow()
    }

    private static func sortByNameLength(_ a: UIDeviceRow, _ b: UIDeviceRow) -> Bool {
        if a.title.count != b.title.count {
            return a.title.count < b.title.count
        }
        let titleCmp = a.title.localizedStandardCompare(b.title)
        if titleCmp != .orderedSame {
            return titleCmp == .orderedAscending
        }
        let subA = a.subtitle ?? ""
        let subB = b.subtitle ?? ""
        if subA.count != subB.count {
            return subA.count < subB.count
        }
        let subCmp = subA.localizedStandardCompare(subB)
        if subCmp != .orderedSame {
            return subCmp == .orderedAscending
        }
        return a.id.uuidString < b.id.uuidString
    }

    private static func detailText(uuid: UUID, mac: String?, model: String?) -> String {
        let shortUUID = String(uuid.uuidString.prefix(8)) + "…" + String(uuid.uuidString.suffix(4))
        var parts: [String] = []
        if let model = model, !model.isEmpty {
            parts.append(model)
        }
        if let mac = mac {
            parts.append(mac.replacingOccurrences(of: "-", with: ":").uppercased())
            parts.append(shortUUID)
        } else {
            parts.append(uuid.uuidString)
        }
        return parts.joined(separator: " · ")
    }

    static func symbolName(for device: Device?, fallbackTitle: String) -> String {
        let combined = [
            fallbackTitle,
            device?.displayModelSubtitle() ?? "",
            device?.model ?? "",
            device?.manufacture ?? ""
        ].joined(separator: " ").lowercased()

        if combined.contains("watch") { return "applewatch" }
        if combined.contains("airpods max") { return "airpodsmax" }
        if combined.contains("airpods pro") { return "airpodspro" }
        if combined.contains("airpods") { return "airpods" }
        if combined.contains("beats") || combined.contains("powerbeats") { return "beats.headphones" }
        if combined.contains("enco") || combined.contains("buds") || combined.contains("bose") || combined.contains("sony") || combined.contains("headphone") {
            return "headphones"
        }
        if combined.contains("iphone") { return "iphone" }
        if combined.contains("ipad") { return "ipad" }
        if combined.contains("macbook") || combined.contains("laptop") || combined.contains("surface") { return "laptopcomputer" }
        if combined.contains("desktop") || combined.contains("imac") || combined.contains("windows pc") { return "desktopcomputer" }
        if combined.contains("homepod") || combined.contains("sonos") || combined.contains("speaker") { return "hifispeaker.fill" }
        if combined.contains("airplay") || combined.contains("apple tv") { return "airplayaudio" }
        if combined.contains("xbox") { return "gamecontroller.fill" }
        if combined.contains("es-580") || combined.contains("epson") || combined.contains("printer") || combined.contains("scanner") {
            return "printer.fill"
        }
        if combined.contains("hid") || combined.contains("keyboard") || combined.contains("mx master") || combined.contains("mouse") {
            return "keyboard"
        }
        if combined.contains("oppo") || combined.contains("huawei") || combined.contains("xiaomi") || combined.contains("vivo") || combined.contains("samsung") || combined.contains("pixel") || combined.contains("phone") || combined.contains("android") {
            return "iphone"
        }
        return "dot.radiowaves.left.and.right"
    }

    // MARK: - Actions

    func toggleDevice(_ uuid: UUID) {
        appDelegate?.toggleMonitoredDevice(uuid: uuid)
        refreshNow()
    }

    func setUnlockEnabled(_ enabled: Bool) {
        guard let app = appDelegate else { return }
        if enabled {
            let restored = max(lastValidUnlockRSSI, lockEnabled ? lockRSSI : -95)
            app.setUnlockRSSIValue(restored)
        } else {
            app.setUnlockRSSIValue(app.ble.UNLOCK_DISABLED)
        }
        refreshNow()
    }

    func setUnlockRSSI(_ value: Int) {
        guard let app = appDelegate else { return }
        let clamped = max(-95, min(-30, value))
        lastValidUnlockRSSI = clamped
        if lockEnabled && clamped < lockRSSI {
            app.setLockRSSIValue(clamped)
        }
        app.setUnlockRSSIValue(clamped)
        refreshNow()
    }

    func setUnlockLogic(_ logic: UnlockDeviceLogic) {
        appDelegate?.setUnlockDeviceLogicValue(logic)
        refreshNow()
    }

    func setLockEnabled(_ enabled: Bool) {
        guard let app = appDelegate else { return }
        if enabled {
            let restored = min(lastValidLockRSSI, unlockEnabled ? unlockRSSI : -30)
            app.setLockRSSIValue(restored)
        } else {
            app.setLockRSSIValue(app.ble.LOCK_DISABLED)
        }
        refreshNow()
    }

    func setLockRSSI(_ value: Int) {
        guard let app = appDelegate else { return }
        let clamped = max(-95, min(-30, value))
        lastValidLockRSSI = clamped
        if unlockEnabled && clamped > unlockRSSI {
            app.setUnlockRSSIValue(clamped)
        }
        app.setLockRSSIValue(clamped)
        refreshNow()
    }

    func setLockLogic(_ logic: LockDeviceLogic) {
        appDelegate?.setLockDeviceLogicValue(logic)
        refreshNow()
    }

    func setLockDelay(_ seconds: Int) {
        appDelegate?.setLockDelayValue(seconds)
        refreshNow()
    }

    func setSignalTimeoutOption(_ tag: Int) {
        if tag == -1 {
            appDelegate?.setSignalLossLockingDisabled()
        } else {
            appDelegate?.setSignalTimeoutValue(tag)
        }
        refreshNow()
    }

    func setPreventLockWhileActive(_ value: Bool) {
        appDelegate?.setPreventLockWhileActiveValue(value)
        refreshNow()
    }

    func setWakeOnProximity(_ value: Bool) {
        appDelegate?.setWakeOnProximityValue(value)
        refreshNow()
    }

    var proximityUnlockMode: ProximityUnlockMode {
        ProximityUnlockMode.from(
            wakeWithoutUnlocking: wakeWithoutUnlocking,
            triggerWatchUnlock: triggerWatchUnlock,
            adaptiveWatchFallback: adaptiveUnlockFallback
        )
    }

    func setProximityUnlockMode(_ mode: ProximityUnlockMode) {
        appDelegate?.setProximityUnlockMode(mode)
        refreshNow()
    }

    func setAdaptiveWatchFallbackSeconds(_ seconds: Int) {
        appDelegate?.setAdaptiveWatchFallbackSeconds(seconds)
        refreshNow()
    }

    func setPauseNowPlaying(_ value: Bool) {
        appDelegate?.setPauseNowPlayingValue(value)
        refreshNow()
    }

    func setUseScreensaver(_ value: Bool) {
        appDelegate?.setUseScreensaverValue(value)
        refreshNow()
    }

    func setSleepDisplay(_ value: Bool) {
        appDelegate?.setSleepDisplayValue(value)
        refreshNow()
    }

    func setPassiveMode(_ value: Bool) {
        appDelegate?.setPassiveModeValue(value)
        refreshNow()
    }

    func setThresholdRSSI(_ value: Int) {
        appDelegate?.setThresholdRSSIValue(max(-100, min(-30, value)))
        refreshNow()
    }

    func setLaunchAtLogin(_ value: Bool) {
        appDelegate?.setLaunchAtLoginValue(value) { [weak self] in
            self?.refreshNow()
        }
        self.launchAtLogin = value
    }

    func setShowInDock(_ value: Bool) {
        appDelegate?.setShowInDockValue(value)
        refreshNow()
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0.isVisible && $0.title == "BLEUnlock" })?.makeKeyAndOrderFront(nil)
        }
    }

    func setAutoCheckUpdates(_ value: Bool) {
        appDelegate?.setAutomaticUpdateChecksValue(value)
        refreshNow()
    }

    func setQuickActionEnabled(_ item: QuickActionItem, enabled: Bool) {
        appDelegate?.setQuickActionEnabled(item, enabled: enabled)
        refreshNow()
    }

    func moveQuickAction(from sourceIndex: Int, to destinationIndex: Int) {
        appDelegate?.moveQuickAction(from: sourceIndex, to: destinationIndex)
        refreshNow()
    }

    func resetQuickActions() {
        appDelegate?.resetQuickActions()
        refreshNow()
    }

    func setShortcut(_ combo: KeyCombo?, for action: HotKeyAction) {
        appDelegate?.hotKeyManager.setCombo(combo, for: action)
        appDelegate?.scheduleWebDAVAutoBackupIfNeeded()
        refreshNow()
    }

    func setHotKeysSuspended(_ suspended: Bool) {
        appDelegate?.hotKeyManager.setSuspended(suspended)
    }

    func setUserActivityGraceSeconds(_ seconds: Int) {
        appDelegate?.setUserActivityGraceSeconds(seconds)
        refreshNow()
    }

    func setTrustedAudioGuardEnabled(_ enabled: Bool) {
        appDelegate?.setTrustedAudioGuardEnabled(enabled)
        refreshNow()
    }

    func refreshConnectedAudioDevices() {
        setIfChanged(\.connectedAudioDevices, to: SystemContextDetector.connectedAudioOutputDeviceNames())
    }

    func toggleTrustedAudioDevice(_ name: String) {
        appDelegate?.toggleTrustedAudioDevice(name)
        refreshNow()
    }

    func removeTrustedAudioDevice(_ name: String) {
        appDelegate?.removeTrustedAudioDevice(name)
        refreshNow()
    }

    func setMediaAppEnabled(_ app: ManagedMediaApp, enabled: Bool) {
        appDelegate?.setMediaAppEnabled(app, enabled: enabled)
        refreshNow()
    }

    func resetEnabledMediaApps() {
        appDelegate?.setEnabledMediaApps(ManagedMediaApp.defaultEnabled)
        refreshNow()
    }

    func isMediaAppInstalled(_ app: ManagedMediaApp) -> Bool {
        appDelegate?.isMediaAppInstalled(app) ?? false
    }

    func setAntiTamperPlayAlarmSound(_ enabled: Bool) {
        appDelegate?.setAntiTamperPlayAlarmSound(enabled)
        refreshNow()
    }

    func setAntiTamperRelockOnIntruder(_ enabled: Bool) {
        appDelegate?.setAntiTamperRelockOnIntruder(enabled)
        refreshNow()
    }

    func listIntruderSnapshots() -> [IntruderSnapshotFile] {
        appDelegate?.listIntruderSnapshots() ?? []
    }

    func deleteIntruderSnapshot(url: URL) {
        appDelegate?.deleteIntruderSnapshot(url: url)
        refreshNow()
    }

    func applyFalseLockRelaxation() {
        appDelegate?.applyFalseLockRelaxation()
        refreshNow()
    }

    func dismissFalseLockSuggestion() {
        appDelegate?.dismissFalseLockSuggestion()
        refreshNow()
    }

    func toggleProximityPreset(_ preset: ProximityPreset) {
        appDelegate?.toggleProximityPreset(preset)
        refreshNow()
    }
}

