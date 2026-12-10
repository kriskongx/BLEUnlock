import Cocoa
import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

@available(macOS 12.0, *)
struct UIDeviceRow: Identifiable, Equatable {
    let id: UUID
    let title: String
    let originalTitle: String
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

@available(macOS 12.0, *)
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

@available(macOS 12.0, *)
final class BLEUnlockUIStore: ObservableObject {
    weak var appDelegate: AppDelegate?

    @Published var monitoredDevices: [UIDeviceRow] = []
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
    @Published var preventLockDuringPresentation: Bool = false
    @Published var ignoredAssertionProcesses: [String] = []
    @Published var preventLockDuringCall: Bool = false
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
    @Published var scriptExecutionHistory: [ScriptExecutionRecord] = []
    @Published var eventNotificationsEnabled: Bool = false
    @Published var eventNotificationChannels: [EventNotificationChannel] = []
    @Published var notificationQuietHours: NotificationQuietHours = .defaultQuietHours
    @Published var notificationTemplate: NotificationTemplateConfig = .defaultTemplate
    @Published var notificationDeliveryHistory: [NotificationDeliveryRecord] = []
    @Published var notificationLastStatuses: [UUID: NotificationStatusBadge] = [:]
    @Published var intrudedOnlyWhenAway: Bool = true
    @Published var appLockGuardRules: [AppLockGuardRule] = []
    @Published var intruderSnapshotEnabled: Bool = false
    @Published var intruderSnapshotSendToNotifications: Bool = true
    @Published var intruderSnapshotCount: Int = 0
    @Published var powerUnplugAlertEnabled: Bool = false
    @Published var externalStatusExportEnabled: Bool = true
    @Published var externalStatusFilePath: String = ""
    @Published var wifiProfiles: [WiFiProfile] = []
    @Published var activeWiFiProfileName: String? = nil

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
    private var lastRefreshTime: TimeInterval = 0
    private var lastPermissionCheckTime: TimeInterval = 0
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
        var nearbyRows: [UIDeviceRow] = []
        var seenUUIDs = Set<UUID>()
        let candidateUUIDs = app.deviceInsertionOrder + ble.devices.keys.filter { !app.deviceInsertionOrder.contains($0) }
        for uuid in candidateUUIDs {
            guard !monitoredSet.contains(uuid), !seenUUIDs.contains(uuid) else { continue }
            guard let device = ble.devices[uuid], device.isVisible else { continue }
            // Skip if exact MAC or real identifying name duplicates a monitored device
            if let mac = device.macAddr {
                let norm = canonicalMAC(mac)
                if monitoredSet.contains(where: { ble.devices[$0]?.macAddr.map(canonicalMAC) == norm }) {
                    continue
                }
            }
            if let realName = device.resolvedIdentifyingName() {
                if monitoredSet.contains(where: { mUUID in
                    guard let mDev = ble.devices[mUUID], mDev.macAddr != nil else { return false }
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

        setIfChanged(\.monitoredDevices, to: monitoredRows.sorted(by: Self.sortByNameLength))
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
        setIfChanged(\.preventLockDuringPresentation, to: app.prefs.bool(forKey: "preventLockDuringPresentation"))
        setIfChanged(\.ignoredAssertionProcesses, to: app.ignoredAssertionProcesses())
        setIfChanged(\.preventLockDuringCall, to: app.isPreventLockDuringCallEnabled())
        setIfChanged(\.autoLockSchedule, to: app.autoLockSchedule())
        setIfChanged(\.showPreLockCountdown, to: app.isPreLockCountdownEnabled())
        setIfChanged(\.preLockCountdownSeconds, to: app.preLockCountdownSeconds())
        setIfChanged(\.preLockSnoozeSeconds, to: app.preLockSnoozeSeconds())
        setIfChanged(\.manualLockGraceSeconds, to: app.manualLockGraceSeconds())
        setIfChanged(\.wakeOnProximity, to: app.prefs.bool(forKey: "wakeOnProximity"))
        setIfChanged(\.wakeWithoutUnlocking, to: app.prefs.bool(forKey: "wakeWithoutUnlocking"))
        setIfChanged(\.triggerWatchUnlock, to: app.prefs.bool(forKey: "triggerWatchUnlock"))
        setIfChanged(\.adaptiveUnlockFallback, to: app.prefs.bool(forKey: adaptiveUnlockFallbackKey))
        setIfChanged(\.adaptiveWatchFallbackSeconds, to: app.adaptiveWatchFallbackSeconds())
        setIfChanged(\.pauseNowPlaying, to: app.prefs.bool(forKey: "pauseItunes"))
        setIfChanged(\.muteAudioOnLock, to: app.isMuteAudioOnLockEnabled())
        setIfChanged(\.useScreensaver, to: app.prefs.bool(forKey: "screensaver"))
        setIfChanged(\.sleepDisplay, to: app.prefs.bool(forKey: "sleepDisplay"))
        setIfChanged(\.trustedWiFiSSIDs, to: app.trustedWiFiSSIDs())
        setIfChanged(\.customScriptEnabled, to: app.isCustomScriptEnabled())
        setIfChanged(\.customScripts, to: app.customScripts())
        setIfChanged(\.notifyOnScriptFailure, to: app.isNotifyOnScriptFailureEnabled())
        setIfChanged(\.scriptExecutionHistory, to: app.scriptExecutionHistory)
        setIfChanged(\.eventNotificationsEnabled, to: app.isEventNotificationsEnabled())
        setIfChanged(\.eventNotificationChannels, to: app.eventNotificationChannels())
        setIfChanged(\.notificationQuietHours, to: app.notificationQuietHours())
        setIfChanged(\.notificationTemplate, to: app.notificationTemplate())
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
        setIfChanged(\.powerUnplugAlertEnabled, to: app.isPowerUnplugAlertEnabled())
        setIfChanged(\.externalStatusExportEnabled, to: app.isExternalStatusExportEnabled())
        setIfChanged(\.externalStatusFilePath, to: app.externalStatusFileURL()?.path ?? "")
        setIfChanged(\.wifiProfiles, to: app.wifiProfiles())
        setIfChanged(\.activeWiFiProfileName, to: app.activeWiFiProfileName)

        setIfChanged(\.passiveMode, to: app.prefs.bool(forKey: "passiveMode"))
        setIfChanged(\.thresholdRSSI, to: ble.thresholdRSSI)
        setIfChanged(\.launchAtLogin, to: app.isLaunchAtLoginEnabled())
        setIfChanged(\.showInDock, to: app.prefs.bool(forKey: "showInDock"))
        setIfChanged(\.menuBarDisplayStyle, to: app.menuBarDisplayStyle())
        setIfChanged(\.autoCheckUpdates, to: automaticUpdateChecksEnabled())
        setIfChanged(\.quickActions, to: app.loadQuickActions())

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
        appDelegate?.setPreLockSnoozeSeconds(seconds)
        refreshNow()
    }

    func setManualLockGraceSeconds(_ seconds: Int) {
        appDelegate?.setManualLockGraceSeconds(seconds)
        refreshNow()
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

    func setWakeWithoutUnlocking(_ value: Bool) {
        appDelegate?.setWakeWithoutUnlockingValue(value)
        refreshNow()
    }

    func setTriggerWatchUnlock(_ value: Bool) {
        appDelegate?.setTriggerWatchUnlockValue(value)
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
}

// MARK: - Signal Strength Bars (Apple Control Center Style)

@available(macOS 12.0, *)
struct SignalBarsView: View {
    let rssi: Int?
    let unlockRSSI: Int
    let lockRSSI: Int
    let isMonitored: Bool

    private var activeBars: Int {
        guard let r = rssi else { return 0 }
        if r >= -55 { return 3 }
        if r >= -72 { return 2 }
        return 1
    }

    private var activeColor: Color {
        guard let r = rssi else { return Color.secondary.opacity(0.25) }
        if !isMonitored {
            return r >= -60 ? Color.primary.opacity(0.65) : Color.secondary.opacity(0.6)
        }
        if unlockRSSI <= 0 && r >= unlockRSSI {
            return .green
        }
        if lockRSSI > -100 && r < lockRSSI {
            return .orange
        }
        return .accentColor
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...3, id: \.self) { level in
                RoundedRectangle(cornerRadius: 1)
                    .fill(level <= activeBars ? activeColor : Color.primary.opacity(0.16))
                    .frame(width: 3, height: CGFloat(4 + level * 3))
            }
        }
        .frame(height: 13, alignment: .bottom)
    }
}

// MARK: - Control Center Popover View

@available(macOS 12.0, *)
struct ControlCenterPopoverView: View {
    @ObservedObject var store: BLEUnlockUIStore
    var onClose: () -> Void
    var onOpenSettings: (SettingsTab) -> Void
    var onOpenPassword: () -> Void
    var onLockNow: () -> Void
    var onOpenBluetoothSettings: () -> Void
    var onOpenAbout: () -> Void
    var onOpenLogs: () -> Void
    var onEditDevice: (UIDeviceRow) -> Void
    var onShowPauseMenu: () -> Void
    var onQuit: () -> Void

    @State private var hoveredID: UUID? = nil
    @State private var hoveredFooter: String? = nil
    @State private var hoveredDockDetail: DockHoverDetail? = nil

    private struct DockHoverDetail: Equatable {
        let id: String
        let symbol: String
        let text: String
        let isDestructive: Bool
        let isHighlighted: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 10)

            hairline

            if store.hasMissingPermissions {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_permission_banner_missing"))
                            .font(.system(size: 11.5, weight: .semibold))
                        if !store.missingPermissionsSummary.isEmpty {
                            Text(store.missingPermissionsSummary)
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Button(t("ui_permission_banner_check")) {
                        onClose()
                        onOpenSettings(.general)
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.10))

                hairline
            }

            if store.autoLockPaused {
                HStack(spacing: 8) {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundColor(.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_pause_banner_title"))
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(
                            store.remainingPauseMinutes.map { String(format: t("ui_pause_remaining_mins"), $0) }
                                ?? t("ui_pause_indefinite_short")
                        )
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button(t("ui_resume_autolock")) {
                        store.resumeAutoLock()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.10))

                hairline
            } else if let trustedSSID = store.activeTrustedWiFi {
                HStack(spacing: 7) {
                    Image(systemName: "wifi")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.green)
                    Text(String(format: t("ui_trusted_wifi_active_banner"), trustedSSID))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.green.opacity(0.08))

                hairline
            }

            // Monitored devices section
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(t("ui_monitored_devices"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("⌥ \(t("ui_details_hint"))")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(store.showDetails ? .white : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(store.showDetails ? Color.accentColor : Color.primary.opacity(0.08))
                        )
                }
                .padding(.horizontal, 14)
                .padding(.top, 9)
                .padding(.bottom, 2)

                if store.monitoredDevices.isEmpty {
                    Text(t("ui_no_monitored_hint"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 2) {
                        ForEach(store.monitoredDevices) { row in
                            deviceRowView(row)
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
            .padding(.bottom, 8)

            hairline

            // Nearby devices section
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(t("ui_nearby_devices"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    if store.isScanning {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.62)
                            .frame(width: 12, height: 12)
                    }
                    Spacer()
                    Button(action: {
                        onClose()
                        onOpenBluetoothSettings()
                    }) {
                        HStack(spacing: 3) {
                            Text(t("ui_bluetooth_settings"))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(hoveredFooter == "bt" ? .primary : .primary.opacity(0.78))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(Color.primary.opacity(hoveredFooter == "bt" ? 0.14 : 0.08))
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveredFooter = $0 ? "bt" : nil }
                }
                .padding(.horizontal, 14)
                .padding(.top, 9)
                .padding(.bottom, 2)

                if store.nearbyDevices.isEmpty {
                    Text(t("scanning"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                } else if store.nearbyDevices.count <= 4 {
                    VStack(spacing: 2) {
                        ForEach(store.nearbyDevices) { row in
                            deviceRowView(row)
                        }
                    }
                    .padding(.horizontal, 6)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(spacing: 2) {
                            ForEach(store.nearbyDevices) { row in
                                deviceRowView(row)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                    }
                    .frame(height: 216)
                }
            }
            .padding(.bottom, 8)

            hairline

            // Quick status tiles (Password + Unlock/Lock Thresholds)
            HStack(spacing: 8) {
                Button(action: {
                    onClose()
                    onOpenPassword()
                }) {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle()
                                .fill((store.hasStoredPassword ? Color.green : Color.orange).opacity(0.16))
                                .frame(width: 26, height: 26)
                            Image(systemName: "key.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(store.hasStoredPassword ? .green : .orange)
                        }

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(t("ui_unlock_password"))
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(store.hasStoredPassword ? Color.green : Color.orange)
                                    .frame(width: 5.5, height: 5.5)
                                Text(store.hasStoredPassword ? t("ui_password_state_set") : t("ui_password_state_unset"))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(store.hasStoredPassword ? .primary : .orange)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 2)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.secondary.opacity(hoveredFooter == "pw" ? 0.85 : 0.45))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.primary.opacity(hoveredFooter == "pw" ? 0.11 : 0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(hoveredFooter == "pw" ? 0.12 : 0.06), lineWidth: 0.5)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hoveredFooter = $0 ? "pw" : (hoveredFooter == "pw" ? nil : hoveredFooter) }
                .help(store.hasStoredPassword ? t("ui_change_password") : t("set_password"))

                Button(action: {
                    onClose()
                    onOpenSettings(.proximity)
                }) {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle()
                                .fill(Color.accentColor.opacity(0.16))
                                .frame(width: 26, height: 26)
                            Image(systemName: "wave.3.right")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.accentColor)
                        }

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(t("ui_threshold_card_title"))
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            HStack(spacing: 7) {
                                HStack(spacing: 2.5) {
                                    Image(systemName: "lock.open.fill")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundColor(store.unlockEnabled ? .green : .secondary.opacity(0.5))
                                    Text(store.unlockEnabled ? "\(store.unlockRSSI)" : t("ui_threshold_off"))
                                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                        .foregroundColor(store.unlockEnabled ? .primary : .secondary)
                                        .lineLimit(1)
                                }
                                HStack(spacing: 2.5) {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundColor(store.lockEnabled ? .orange : .secondary.opacity(0.5))
                                    Text(store.lockEnabled ? "\(store.lockRSSI)" : t("ui_threshold_off"))
                                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                        .foregroundColor(store.lockEnabled ? .primary : .secondary)
                                        .lineLimit(1)
                                }
                            }
                        }

                        Spacer(minLength: 2)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.secondary.opacity(hoveredFooter == "rssi" ? 0.85 : 0.45))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.primary.opacity(hoveredFooter == "rssi" ? 0.11 : 0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(hoveredFooter == "rssi" ? 0.12 : 0.06), lineWidth: 0.5)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hoveredFooter = $0 ? "rssi" : (hoveredFooter == "rssi" ? nil : hoveredFooter) }
                .help(thresholdSummaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear {
            hoveredID = nil
            hoveredFooter = nil
            hoveredDockDetail = nil
        }
    }

    private func dockIconButton(
        id: String,
        symbol: String,
        helpText: String,
        isDestructive: Bool = false,
        isHighlighted: Bool = false,
        showBadge: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredDockDetail?.id == id
        return Button(action: {
            hoveredDockDetail = nil
            action()
        }) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(
                        isDestructive && isHovered
                            ? .red
                            : (isHighlighted ? .accentColor : .primary.opacity(isHovered ? 1.0 : 0.82))
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .fill(
                                isDestructive && isHovered
                                    ? Color.red.opacity(0.16)
                                    : (isHighlighted
                                        ? Color.accentColor.opacity(isHovered ? 0.24 : 0.16)
                                        : Color.primary.opacity(isHovered ? 0.14 : 0.065))
                            )
                    )

                if showBadge {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 5.5, height: 5.5)
                        .padding(.top, 4)
                        .padding(.trailing, 5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredDockDetail = DockHoverDetail(
                    id: id,
                    symbol: symbol,
                    text: helpText,
                    isDestructive: isDestructive,
                    isHighlighted: isHighlighted
                )
            } else if hoveredDockDetail?.id == id {
                hoveredDockDetail = nil
            }
        }
        .help(helpText)
    }

    private var enabledQuickActions: [QuickActionItem] {
        store.quickActions.filter { $0.enabled }.map { $0.item }
    }

    @ViewBuilder
    private func dockButton(for item: QuickActionItem) -> some View {
        switch item {
        case .lockNow:
            let lockHelp: String = {
                if let shortcut = store.shortcuts[.lockNow]?.displayString {
                    return "\(t("lock_now")) (\(shortcut))"
                }
                return t("lock_now")
            }()
            dockIconButton(
                id: item.rawValue,
                symbol: "lock.fill",
                helpText: lockHelp
            ) {
                onClose()
                onLockNow()
            }

        case .pauseAutoLock:
            let pauseHelp: String = {
                let base = store.autoLockPaused ? t("ui_resume_autolock") : t("ui_pause_autolock_menu")
                if let shortcut = store.shortcuts[.togglePauseAutoLock]?.displayString {
                    return "\(base) (\(shortcut))"
                }
                return base
            }()
            dockIconButton(
                id: item.rawValue,
                symbol: store.autoLockPaused ? "play.circle.fill" : "pause.circle",
                helpText: pauseHelp,
                isHighlighted: store.autoLockPaused
            ) {
                onShowPauseMenu()
            }

        case .behavior:
            dockIconButton(
                id: item.rawValue,
                symbol: "bolt.fill",
                helpText: t("ui_tab_behavior")
            ) {
                onClose()
                onOpenSettings(.behavior)
            }

        case .shortcuts:
            dockIconButton(
                id: item.rawValue,
                symbol: "command",
                helpText: t("ui_tab_shortcuts")
            ) {
                onClose()
                onOpenSettings(.shortcuts)
            }

        case .logs:
            dockIconButton(
                id: item.rawValue,
                symbol: "doc.text.magnifyingglass",
                helpText: t("ui_view_logs")
            ) {
                onClose()
                onOpenLogs()
            }

        case .settings:
            dockIconButton(
                id: item.rawValue,
                symbol: "gearshape",
                helpText: "\(t("ui_preferences_plain")) (⌘,)",
                showBadge: store.hasPendingUpdate || store.hasMissingPermissions
            ) {
                onClose()
                onOpenSettings(store.hasMissingPermissions ? .general : .proximity)
            }

        case .about:
            dockIconButton(
                id: item.rawValue,
                symbol: "info.circle",
                helpText: t("about")
            ) {
                onClose()
                onOpenAbout()
            }

        case .quit:
            dockIconButton(
                id: item.rawValue,
                symbol: "power",
                helpText: "\(t("quit")) (⌘Q)",
                isDestructive: true
            ) {
                onClose()
                onQuit()
            }
        }
    }

    private var topActionDock: some View {
        HStack(spacing: 5) {
            ForEach(enabledQuickActions) { item in
                dockButton(for: item)
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("BLEUnlock")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer(minLength: 6)
                    if let detail = hoveredDockDetail {
                        HStack(spacing: 4) {
                            Image(systemName: detail.symbol)
                                .font(.system(size: 10, weight: .semibold))
                            Text(detail.text)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundColor(
                            detail.isDestructive
                                ? .red
                                : (detail.isHighlighted ? .accentColor : .primary.opacity(0.88))
                        )
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule().fill(
                                detail.isDestructive
                                    ? Color.red.opacity(0.14)
                                    : (detail.isHighlighted
                                        ? Color.accentColor.opacity(0.16)
                                        : Color.primary.opacity(0.09))
                            )
                        )
                        .transition(.opacity)
                    }
                }
                .frame(minHeight: 20)

                HStack(spacing: 5) {
                    Circle()
                        .fill(store.isConnected ? Color.green : Color.secondary.opacity(0.45))
                        .frame(width: 7, height: 7)
                    Text(store.summaryText)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)

            if !enabledQuickActions.isEmpty {
                topActionDock
            }
        }
        .animation(.easeOut(duration: 0.12), value: hoveredDockDetail)
    }

    private func deviceRowView(_ row: UIDeviceRow) -> some View {
        let isHovered = hoveredID == row.id
        let isDetected = row.rssi != nil
        let badgeBackground: Color = {
            if row.isMonitored {
                return isDetected ? Color.accentColor : Color.primary.opacity(0.14)
            }
            return row.isPaired ? Color.primary.opacity(0.14) : Color.primary.opacity(0.09)
        }()
        let badgeForeground: Color = {
            if row.isMonitored && isDetected { return .white }
            if row.isPaired { return .primary }
            return .secondary
        }()

        return Button(action: {
            store.toggleDevice(row.id)
        }) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(badgeBackground)
                        .frame(width: 28, height: 28)
                    Image(systemName: row.symbolName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(badgeForeground)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title)
                        .font(.system(size: 13, weight: row.isMonitored ? .medium : .regular))
                        .foregroundColor(row.isMonitored || row.isPaired ? .primary : .primary.opacity(0.86))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if store.showDetails {
                        Text(row.detailSubtitle)
                            .font(.system(size: 10).monospaced())
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else if let sub = row.subtitle {
                        Text(sub)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 6) {
                    if let rssi = row.rssi {
                        Text("\(rssi) dBm")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    SignalBarsView(
                        rssi: row.rssi,
                        unlockRSSI: store.unlockEnabled ? store.unlockRSSI : 1,
                        lockRSSI: store.lockEnabled ? store.lockRSSI : -100,
                        isMonitored: row.isMonitored
                    )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredID = hovering ? row.id : (hoveredID == row.id ? nil : hoveredID)
        }
        .contextMenu {
            Button(t("ui_device_calibrate_menu")) {
                onClose()
                onEditDevice(row)
            }
            if row.isMonitored {
                Menu(t("ui_device_role_menu")) {
                    Button(t("ui_role_both")) {
                        store.setDeviceRole(.both, for: row.id)
                    }
                    Button(t("ui_role_unlock_only")) {
                        store.setDeviceRole(.unlockOnly, for: row.id)
                    }
                    Button(t("ui_role_lock_only")) {
                        store.setDeviceRole(.lockOnly, for: row.id)
                    }
                }
            }
            Divider()
            Button(t("ui_offset_plus_10")) {
                store.setDeviceRSSIOffset(10, for: row.id)
            }
            Button(t("ui_offset_plus_5")) {
                store.setDeviceRSSIOffset(5, for: row.id)
            }
            if row.rssiOffset != 0 {
                Button(t("ui_offset_reset")) {
                    store.setDeviceRSSIOffset(0, for: row.id)
                }
            }
            if row.customAlias != nil {
                Divider()
                Button(t("ui_alias_reset")) {
                    store.setDeviceAlias(nil, for: row.id)
                }
            }
        }
    }

    private var thresholdSummaryText: String {
        let u = store.unlockEnabled ? "\(store.unlockRSSI) dBm" : t("ui_threshold_off")
        let l = store.lockEnabled ? "\(store.lockRSSI) dBm" : t("ui_threshold_off")
        return String(format: t("ui_threshold_tooltip"), u, l)
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.09))
            .frame(height: 0.5)
    }
}

// MARK: - Apple System Settings Style Window

@available(macOS 12.0, *)
struct SettingsCard<Content: View>: View {
    let title: String?
    let footer: String?
    @ViewBuilder let content: () -> Content

    init(title: String? = nil, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title = title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.leading, 4)
            }

            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )

            if let footer = footer {
                Text(footer)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

@available(macOS 12.0, *)
struct SettingsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.07))
            .frame(height: 0.5)
            .padding(.leading, 14)
    }
}

// MARK: - Shared Wi-Fi SSID Selector (Select / Current Wi-Fi / Manual Input)

@available(macOS 12.0, *)
struct ListReorderDropDelegate<ID: Equatable>: DropDelegate {
    let targetID: ID
    @Binding var draggingID: ID?
    let ids: [ID]
    let onMove: (Int, Int) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging = draggingID, dragging != targetID,
              let fromIndex = ids.firstIndex(of: dragging),
              let toIndex = ids.firstIndex(of: targetID) else {
            return
        }
        onMove(fromIndex, toIndex)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
}

@available(macOS 12.0, *)
struct DragCleanupDropDelegate<ID: Equatable>: DropDelegate {
    @Binding var draggingID: ID?

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
}

@available(macOS 12.0, *)
struct WiFiSSIDSelectorBlock: View {
    @ObservedObject var store: BLEUnlockUIStore
    let title: String
    var horizontalPadding: CGFloat = 14
    var titleFontSize: CGFloat = 13
    let selectedSSIDs: [String]
    let onToggle: (String) -> Void
    let onAdd: (String) -> Void
    let onRemove: (String) -> Void
    var onMove: ((Int, Int) -> Void)? = nil

    @State private var showManualInput: Bool = false
    @State private var manualInput: String = ""
    @State private var draggingSSID: String? = nil

    private var otherSavedSSIDs: [String] {
        guard let cur = store.currentWiFiSSID, !cur.isEmpty else {
            return store.knownWiFiSSIDs
        }
        return store.knownWiFiSSIDs.filter { $0.caseInsensitiveCompare(cur) != .orderedSame }
    }

    private func isSelected(_ ssid: String) -> Bool {
        selectedSSIDs.contains { $0.caseInsensitiveCompare(ssid) == .orderedSame }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: titleFontSize))
                    .lineLimit(1)
                Spacer(minLength: 4)

                // Unified macOS-native dropdown menu (Current Wi-Fi / Saved Wi-Fi / Manual Input)
                Menu {
                    if let cur = store.currentWiFiSSID, !cur.isEmpty {
                        Button(action: {
                            onToggle(cur)
                        }) {
                            let label = String(format: t("ui_wifi_menu_current_fmt"), cur)
                            if isSelected(cur) {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Label(label, systemImage: "wifi")
                            }
                        }
                    } else if !store.hasLocationPermissionForWiFi {
                        Button(action: {
                            store.requestLocationPermissionForWiFi()
                        }) {
                            Label(t("ui_wifi_grant_location"), systemImage: "location.fill")
                        }
                    }

                    Divider()

                    if otherSavedSSIDs.isEmpty {
                        if store.currentWiFiSSID == nil {
                            Text(t("ui_wifi_none_found"))
                        }
                    } else {
                        ForEach(otherSavedSSIDs, id: \.self) { ssid in
                            Button(action: {
                                onToggle(ssid)
                            }) {
                                if isSelected(ssid) {
                                    Label(ssid, systemImage: "checkmark")
                                } else {
                                    Text(ssid)
                                }
                            }
                        }
                        Divider()
                    }

                    Button(action: {
                        showManualInput = true
                    }) {
                        Label(t("ui_wifi_menu_manual_input"), systemImage: "keyboard")
                    }

                    Button(action: {
                        store.refreshKnownWiFiSSIDs()
                    }) {
                        Label(t("ui_wifi_refresh_list"), systemImage: "arrow.clockwise")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text(t("ui_wifi_add_menu_btn"))
                    }
                }
                .controlSize(.small)
                .frame(width: 118)
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 9)

            if showManualInput {
                SettingsRowDivider()
                HStack(spacing: 6) {
                    TextField(t("ui_trusted_wifi_placeholder"), text: $manualInput)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(size: 12))
                        .onSubmit {
                            commitManualInput()
                        }
                    Button(t("ui_add")) {
                        commitManualInput()
                    }
                    .controlSize(.small)
                    .disabled(manualInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button(t("cancel")) {
                        showManualInput = false
                        manualInput = ""
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 8)
            }

            if !selectedSSIDs.isEmpty && store.currentWiFiSSID == nil && !store.hasLocationPermissionForWiFi {
                SettingsRowDivider()
                HStack(spacing: 6) {
                    Image(systemName: "location.slash.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                    Text(t("ui_wifi_location_needed"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer(minLength: 4)
                    Button(t("ui_wifi_grant_location")) {
                        store.requestLocationPermissionForWiFi()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 8)
            }

            if !selectedSSIDs.isEmpty {
                SettingsRowDivider()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(selectedSSIDs, id: \.self) { ssid in
                            let isActive = store.currentWiFiSSID?.caseInsensitiveCompare(ssid) == .orderedSame
                            let isDragging = draggingSSID == ssid
                            HStack(spacing: 4) {
                                Image(systemName: "wifi")
                                    .font(.system(size: 10))
                                    .foregroundColor(isActive ? .green : .secondary)
                                Text(ssid)
                                    .font(.system(size: 11.5, weight: isActive ? .medium : .regular))
                                Button(action: {
                                    onRemove(ssid)
                                }) {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(.secondary)
                                        .padding(2)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule().fill(isDragging ? Color.accentColor.opacity(0.22) : (isActive ? Color.green.opacity(0.14) : Color.primary.opacity(0.08)))
                            )
                            .overlay(
                                Capsule().strokeBorder(isDragging ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
                            )
                            .opacity(isDragging ? 0.8 : 1.0)
                            .contentShape(Capsule())
                            .onDrag {
                                draggingSSID = ssid
                                return NSItemProvider(object: ssid as NSString)
                            }
                            .onDrop(
                                of: [.plainText],
                                delegate: ListReorderDropDelegate(
                                    targetID: ssid,
                                    draggingID: $draggingSSID,
                                    ids: selectedSSIDs,
                                    onMove: { fromIndex, toIndex in
                                        guard let onMove = onMove else { return }
                                        withAnimation(.easeInOut(duration: 0.14)) {
                                            onMove(fromIndex, toIndex)
                                        }
                                    }
                                )
                            )
                        }
                    }
                }
                .onDrop(of: [.plainText], delegate: DragCleanupDropDelegate(draggingID: $draggingSSID))
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 8)
            }
        }
        .onAppear {
            store.refreshKnownWiFiSSIDs()
        }
    }

    private func commitManualInput() {
        let trimmed = manualInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAdd(trimmed)
        manualInput = ""
    }
}


// MARK: - Shared Trigger Event Filter Chips

@available(macOS 12.0, *)
func triggerEventShortLabel(_ ev: ScriptTriggerEvent) -> String {
    switch ev {
    case .away: return t("ui_trigger_away")
    case .lost: return t("ui_trigger_lost")
    case .manual: return t("ui_trigger_manual")
    case .unlocked: return t("ui_trigger_unlocked")
    case .intruded: return t("ui_trigger_intruded")
    case .powerUnplugged: return t("ui_trigger_power_unplugged")
    }
}

@available(macOS 12.0, *)
struct TriggerEventChipsRow: View {
    let selected: Set<ScriptTriggerEvent>
    let onToggle: (ScriptTriggerEvent) -> Void

    var body: some View {
        HStack(spacing: 5) {
            Text(t("ui_script_triggers_label"))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            ForEach(ScriptTriggerEvent.allCases) { ev in
                let active = selected.contains(ev)
                Button(action: { onToggle(ev) }) {
                    HStack(spacing: 3) {
                        if active {
                            Image(systemName: "checkmark")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        Text(triggerEventShortLabel(ev))
                            .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                    }
                    .foregroundColor(active ? .white : .secondary)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(active ? Color.accentColor : Color.primary.opacity(0.04))
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            active ? Color.clear : Color.primary.opacity(0.16),
                            lineWidth: 0.75
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Debounced TextField (avoids UserDefaults JSON encoding on every keystroke)

@available(macOS 12.0, *)
struct DebouncedTextField: View {
    let placeholder: String
    let value: String
    var onCommit: (String) -> Void

    @State private var draft: String
    @State private var pendingWork: DispatchWorkItem? = nil

    init(placeholder: String, value: String, onCommit: @escaping (String) -> Void) {
        self.placeholder = placeholder
        self.value = value
        self.onCommit = onCommit
        _draft = State(initialValue: value)
    }

    var body: some View {
        TextField(placeholder, text: $draft, onCommit: {
            flushNow()
        })
        .onChange(of: draft) { newVal in
            guard newVal != value else { return }
            pendingWork?.cancel()
            let work = DispatchWorkItem {
                onCommit(newVal)
            }
            pendingWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
        }
        .onChange(of: value) { external in
            if external != draft {
                pendingWork?.cancel()
                draft = external
            }
        }
        .onDisappear {
            flushNow()
        }
    }

    private func flushNow() {
        pendingWork?.cancel()
        pendingWork = nil
        if draft != value {
            onCommit(draft)
        }
    }
}


// MARK: - RSSI 60s Sparkline Chart

@available(macOS 12.0, *)
struct RSSISparklineView: View {
    let samples: [RSSISamplePoint]
    let unlockRSSI: Int?
    let lockRSSI: Int?
    let compact: Bool

    private let minRSSI: Double = -95
    private let maxRSSI: Double = -30

    private func yPosition(for rssi: Int, height: CGFloat) -> CGFloat {
        let clamped = min(maxRSSI, max(minRSSI, Double(rssi)))
        let norm = (clamped - minRSSI) / (maxRSSI - minRSSI)
        let pad: CGFloat = compact ? 2 : 5
        return height - pad - CGFloat(norm) * max(1, height - pad * 2)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: compact ? 4 : 7, style: .continuous)
                    .fill(Color.primary.opacity(compact ? 0.05 : 0.04))

                if let u = unlockRSSI, u > -100 && u < 0 {
                    let y = yPosition(for: u, height: h)
                    Path { p in
                        p.move(to: CGPoint(x: 2, y: y))
                        p.addLine(to: CGPoint(x: w - 2, y: y))
                    }
                    .stroke(Color.green.opacity(0.45), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
                }

                if let l = lockRSSI, l > -100 && l < 0 {
                    let y = yPosition(for: l, height: h)
                    Path { p in
                        p.move(to: CGPoint(x: 2, y: y))
                        p.addLine(to: CGPoint(x: w - 2, y: y))
                    }
                    .stroke(Color.orange.opacity(0.45), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
                }

                if samples.count >= 2 {
                    let now = samples.last?.uptime ?? ProcessInfo.processInfo.systemUptime
                    let start = now - 60.0
                    Path { p in
                        for (idx, sample) in samples.enumerated() {
                            let frac = max(0, min(1, (sample.uptime - start) / 60.0))
                            let x = 2 + CGFloat(frac) * max(1, w - 4)
                            let y = yPosition(for: sample.rssi, height: h)
                            if idx == 0 {
                                p.move(to: CGPoint(x: x, y: y))
                            } else {
                                p.addLine(to: CGPoint(x: x, y: y))
                            }
                        }
                    }
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: compact ? 1.4 : 1.8, lineCap: .round, lineJoin: .round))
                } else if let only = samples.first {
                    let y = yPosition(for: only.rssi, height: h)
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 4, height: 4)
                        .position(x: w - 5, y: y)
                } else if !compact {
                    Text(t("ui_sparkline_waiting"))
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
            }
        }
    }
}

