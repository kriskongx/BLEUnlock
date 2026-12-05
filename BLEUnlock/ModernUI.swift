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
    @Published var showPreLockCountdown: Bool = true
    @Published var preLockCountdownSeconds: Int = 3
    @Published var wakeOnProximity: Bool = false
    @Published var wakeWithoutUnlocking: Bool = false
    @Published var triggerWatchUnlock: Bool = false
    @Published var pauseNowPlaying: Bool = false
    @Published var useScreensaver: Bool = false
    @Published var sleepDisplay: Bool = false
    @Published var trustedWiFiSSIDs: [String] = []
    @Published var knownWiFiSSIDs: [String] = []
    @Published var currentWiFiSSID: String? = nil
    @Published var activeTrustedWiFi: String? = nil
    @Published var hasLocationPermissionForWiFi: Bool = false
    @Published var customScriptEnabled: Bool = false
    @Published var customScripts: [CustomScriptItem] = []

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

    var hasMissingPermissions: Bool {
        !hasBluetoothPermission || (needsAccessibilityPermission && !hasAccessibilityPermission)
    }

    var missingPermissionsSummary: String {
        var missing: [String] = []
        if !hasBluetoothPermission {
            missing.append(t("ui_permission_bluetooth"))
        }
        if needsAccessibilityPermission && !hasAccessibilityPermission {
            missing.append(t("ui_permission_accessibility"))
        }
        return missing.joined(separator: "、")
    }

    private var lastValidUnlockRSSI: Int = -60
    private var lastValidLockRSSI: Int = -80
    private var lastRefreshTime: TimeInterval = 0
    private var lastPermissionCheckTime: TimeInterval = 0
    private var pendingRefreshWorkItem: DispatchWorkItem?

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

    func scheduleRefresh() {
        let now = ProcessInfo.processInfo.systemUptime
        let minInterval: TimeInterval = 0.15
        if now - lastRefreshTime >= minInterval {
            pendingRefreshWorkItem?.cancel()
            pendingRefreshWorkItem = nil
            refreshNow()
            return
        }
        guard pendingRefreshWorkItem == nil else { return }
        let delay = minInterval - (now - lastRefreshTime)
        let work = DispatchWorkItem { [weak self] in
            self?.pendingRefreshWorkItem = nil
            self?.refreshNow()
        }
        pendingRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func setIfChanged<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<BLEUnlockUIStore, T>, to value: T) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }

    func refreshNow() {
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
            let originalTitle = device?.displayPrimaryTitle() ?? app.monitoredDeviceTitle(uuid: uuid)
            let customAlias = app.deviceAlias(for: uuid)
            let title = customAlias ?? originalTitle
            let offset = app.deviceRSSIOffset(for: uuid)
            let modelSub = device?.displayModelSubtitle()
            var subtitleParts: [String] = []
            if customAlias != nil {
                subtitleParts.append(modelSub ?? originalTitle)
            } else if let m = modelSub {
                subtitleParts.append(m)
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
        setIfChanged(\.showPreLockCountdown, to: app.isPreLockCountdownEnabled())
        setIfChanged(\.preLockCountdownSeconds, to: app.preLockCountdownSeconds())
        setIfChanged(\.wakeOnProximity, to: app.prefs.bool(forKey: "wakeOnProximity"))
        setIfChanged(\.wakeWithoutUnlocking, to: app.prefs.bool(forKey: "wakeWithoutUnlocking"))
        setIfChanged(\.triggerWatchUnlock, to: app.prefs.bool(forKey: "triggerWatchUnlock"))
        setIfChanged(\.pauseNowPlaying, to: app.prefs.bool(forKey: "pauseItunes"))
        setIfChanged(\.useScreensaver, to: app.prefs.bool(forKey: "screensaver"))
        setIfChanged(\.sleepDisplay, to: app.prefs.bool(forKey: "sleepDisplay"))
        setIfChanged(\.trustedWiFiSSIDs, to: app.trustedWiFiSSIDs())
        setIfChanged(\.customScriptEnabled, to: app.isCustomScriptEnabled())
        setIfChanged(\.customScripts, to: app.customScripts())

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

    func openAccessibilitySettings() {
        appDelegate?.openAccessibilitySettings()
        refreshPermissionsNow()
    }

    func openBluetoothPrivacySettings() {
        appDelegate?.openBluetoothPrivacySettings()
        refreshPermissionsNow()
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

    private static func symbolName(for device: Device?, fallbackTitle: String) -> String {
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

@available(macOS 12.0, *)
struct BLEUnlockSettingsView: View {
    @ObservedObject var store: BLEUnlockUIStore
    var onOpenPassword: () -> Void
    var onClearPassword: () -> Void
    var onCheckUpdates: () -> Void
    var onOpenAbout: () -> Void
    var onOpenLogs: () -> Void
    var onOpenQuickActions: () -> Void
    var onStartRecordingShortcut: (HotKeyAction) -> Void
    var onCancelRecordingShortcut: () -> Void

    @State private var hoveredTab: SettingsTab? = nil
    @State private var newTrustedWiFiInput: String = ""
    @State private var showManualWiFiInput: Bool = false
    @State private var scriptTestFeedback: (scriptId: UUID, message: String)? = nil

    private static let eventTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private let lockDelayOptions: [(Int, String)] = [
        (2, "2 " + t("seconds")),
        (5, "5 " + t("seconds")),
        (15, "15 " + t("seconds")),
        (30, "30 " + t("seconds")),
        (60, "1 " + t("minute")),
        (120, "2 " + t("minutes")),
        (300, "5 " + t("minutes")),
    ]

    private let timeoutOptions: [(Int, String)] = [
        (-1, NSLocalizedString("do_not_lock", value: "Do Not Lock", comment: "")),
        (30, "30 " + t("seconds")),
        (60, "1 " + t("minute")),
        (120, "2 " + t("minutes")),
        (300, "5 " + t("minutes")),
        (600, "10 " + t("minutes")),
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Top Apple-style tab bar
            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    let isSelected = store.selectedTab == tab
                    let isHovered = hoveredTab == tab
                    Button(action: {
                        onCancelRecordingShortcut()
                        store.selectedTab = tab
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: tab.symbolName)
                                .font(.system(size: 11.5, weight: .medium))
                            Text(tab.title)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .foregroundColor(isSelected ? .accentColor : .primary.opacity(isHovered ? 1.0 : 0.82))
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(
                                    isSelected
                                        ? Color.accentColor.opacity(0.14)
                                        : (isHovered ? Color.primary.opacity(0.07) : Color.clear)
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredTab = hovering ? tab : (hoveredTab == tab ? nil : hoveredTab)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: 14) {
                switch store.selectedTab {
                case .proximity:
                    proximityTab
                case .behavior:
                    behaviorTab
                case .shortcuts:
                    shortcutsTab
                case .general:
                    generalTab
                }
            }
            .padding(16)
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Tab 1 - Proximity

    private var proximityTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Live signal reference pill
            HStack(spacing: 8) {
                Circle()
                    .fill(store.isConnected ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 8, height: 8)
                Text(store.summaryText)
                    .font(.system(size: 12.5, weight: .medium))
                Spacer()
                if let rssi = store.strongestRSSI {
                    SignalBarsView(
                        rssi: rssi,
                        unlockRSSI: store.unlockEnabled ? store.unlockRSSI : 1,
                        lockRSSI: store.lockEnabled ? store.lockRSSI : -100,
                        isMonitored: true
                    )
                }
                Button(action: {
                    onOpenLogs()
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 11, weight: .medium))
                        Text(t("ui_diag_button_short"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(t("ui_view_logs"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )

            // Unlock card
            SettingsCard(title: t("unlock_settings")) {
                toggleRow(
                    title: t("ui_enable_unlock"),
                    isOn: Binding(get: { store.unlockEnabled }, set: { store.setUnlockEnabled($0) })
                )

                if store.unlockEnabled {
                    SettingsRowDivider()
                    rssiSliderRow(
                        title: t("unlock_rssi"),
                        value: Binding(get: { Double(store.unlockRSSI) }, set: { store.setUnlockRSSI(Int($0)) }),
                        range: -95 ... -30,
                        liveRSSI: store.strongestRSSI
                    )
                }

                if store.monitoredDevices.count > 1 {
                    SettingsRowDivider()
                    HStack {
                        Text(t("unlock_device_logic"))
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: Binding(get: { store.unlockLogic }, set: { store.setUnlockLogic($0) })) {
                            Text(t("any_short")).tag(UnlockDeviceLogic.anyClose)
                            Text(t("all_short")).tag(UnlockDeviceLogic.allClose)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 150)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }

            // Lock card
            SettingsCard(
                title: t("lock_settings"),
                footer: !store.lockOnSignalLoss ? NSLocalizedString("do_not_lock_help", value: "Missing advertisements only update device status. Sustained weak signals can still trigger distance-based locking.", comment: "") : nil
            ) {
                toggleRow(
                    title: t("ui_enable_lock"),
                    isOn: Binding(get: { store.lockEnabled }, set: { store.setLockEnabled($0) })
                )

                if store.lockEnabled {
                    SettingsRowDivider()
                    rssiSliderRow(
                        title: t("lock_rssi"),
                        value: Binding(get: { Double(store.lockRSSI) }, set: { store.setLockRSSI(Int($0)) }),
                        range: -95 ... -30,
                        liveRSSI: store.strongestRSSI
                    )
                }

                if store.monitoredDevices.count > 1 {
                    SettingsRowDivider()
                    HStack {
                        Text(t("lock_device_logic"))
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: Binding(get: { store.lockLogic }, set: { store.setLockLogic($0) })) {
                            Text(t("all_short")).tag(LockDeviceLogic.allAway)
                            Text(t("any_short")).tag(LockDeviceLogic.anyAway)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 150)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }

                SettingsRowDivider()
                HStack {
                    Text(t("lock_delay"))
                        .font(.system(size: 13))
                    Spacer()
                    Picker("", selection: Binding(get: { store.lockDelay }, set: { store.setLockDelay($0) })) {
                        ForEach(lockDelayOptions, id: \.0) { opt in
                            Text(opt.1).tag(opt.0)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 118)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

                SettingsRowDivider()
                HStack {
                    Text(t("timeout"))
                        .font(.system(size: 13))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { store.lockOnSignalLoss ? store.signalTimeout : -1 },
                        set: { store.setSignalTimeoutOption($0) }
                    )) {
                        ForEach(timeoutOptions, id: \.0) { opt in
                            Text(opt.1).tag(opt.0)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 118)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }

            SettingsCard(title: t("ui_pause_policy_section")) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(store.autoLockPaused ? Color.accentColor : Color.green)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.autoLockPaused ? t("ui_pause_banner_title") : t("ui_pause_status_active"))
                            .font(.system(size: 13))
                        Text(
                            store.autoLockPaused
                                ? (store.remainingPauseMinutes.map { String(format: t("ui_pause_remaining_mins"), $0) }
                                    ?? t("ui_pause_indefinite_short"))
                                : String(format: t("ui_pause_shortcut_hint"), pausePresetLabel(store.defaultPausePreset))
                        )
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 4)
                    Picker("", selection: Binding<Int>(
                        get: { store.autoLockPaused ? store.defaultPausePreset.rawValue : -1 },
                        set: { newVal in
                            if newVal == -1 {
                                store.resumeAutoLock()
                            } else if let preset = PausePreset(rawValue: newVal) {
                                store.setDefaultPausePreset(preset)
                                store.pauseAutoLock(duration: preset.durationSeconds)
                            }
                        }
                    )) {
                        Text(t("ui_pause_option_active")).tag(-1)
                        Divider()
                        Text(t("ui_pause_15m_short")).tag(PausePreset.minutes15.rawValue)
                        Text(t("ui_pause_30m_short")).tag(PausePreset.minutes30.rawValue)
                        Text(t("ui_pause_1h_short")).tag(PausePreset.minutes60.rawValue)
                        Text(t("ui_pause_indefinite_short")).tag(PausePreset.indefinite.rawValue)
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 118)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
        }
    }

    private func pausePresetLabel(_ preset: PausePreset) -> String {
        switch preset {
        case .minutes15: return t("ui_pause_15m_short")
        case .minutes30: return t("ui_pause_30m_short")
        case .minutes60: return t("ui_pause_1h_short")
        case .indefinite: return t("ui_pause_indefinite_short")
        }
    }

    // MARK: Tab 2 - Behavior & Wake

    private var behaviorTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard(title: t("wake_settings")) {
                toggleRow(
                    title: t("wake_on_proximity"),
                    isOn: Binding(get: { store.wakeOnProximity }, set: { store.setWakeOnProximity($0) })
                )
                SettingsRowDivider()
                toggleRow(
                    title: t("wake_without_unlocking"),
                    isOn: Binding(get: { store.wakeWithoutUnlocking }, set: { store.setWakeWithoutUnlocking($0) })
                )
                SettingsRowDivider()
                toggleRow(
                    title: t("trigger_watch_unlock"),
                    isOn: Binding(get: { store.triggerWatchUnlock }, set: { store.setTriggerWatchUnlock($0) }),
                    disabled: !store.wakeWithoutUnlocking
                )
            }

            SettingsCard(title: t("ui_lock_behavior")) {
                toggleRow(
                    title: NSLocalizedString("prevent_lock_while_active", value: "Prevent Locking While Mac Is in Use", comment: ""),
                    isOn: Binding(get: { store.preventLockWhileActive }, set: { store.setPreventLockWhileActive($0) })
                )
                SettingsRowDivider()
                toggleRow(
                    title: t("ui_prevent_lock_presentation"),
                    isOn: Binding(get: { store.preventLockDuringPresentation }, set: { store.setPreventLockDuringPresentation($0) })
                )
                SettingsRowDivider()
                HStack(spacing: 8) {
                    Text(t("ui_prelock_countdown_toggle"))
                        .font(.system(size: 13))
                    Spacer()
                    if store.showPreLockCountdown {
                        Picker("", selection: Binding(
                            get: { store.preLockCountdownSeconds },
                            set: { store.setPreLockCountdownSeconds($0) }
                        )) {
                            ForEach([3, 5, 10, 15, 30], id: \.self) { sec in
                                Text("\(sec) " + t("seconds")).tag(sec)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 76)
                    }
                    Toggle("", isOn: Binding(get: { store.showPreLockCountdown }, set: { store.setShowPreLockCountdown($0) }))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                SettingsRowDivider()
                toggleRow(
                    title: t("pause_now_playing"),
                    isOn: Binding(get: { store.pauseNowPlaying }, set: { store.setPauseNowPlaying($0) })
                )
                SettingsRowDivider()
                toggleRow(
                    title: t("use_screensaver_to_lock"),
                    isOn: Binding(get: { store.useScreensaver }, set: { store.setUseScreensaver($0) })
                )
                SettingsRowDivider()
                toggleRow(
                    title: t("sleep_display"),
                    isOn: Binding(get: { store.sleepDisplay }, set: { store.setSleepDisplay($0) })
                )
            }

            SettingsCard(
                title: t("ui_trusted_wifi_section"),
                footer: store.trustedWiFiSSIDs.isEmpty || store.currentWiFiSSID != nil
                    ? t("ui_trusted_wifi_footer")
                    : t("ui_trusted_wifi_location_hint")
            ) {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(t("ui_trusted_wifi_row_title"))
                            .font(.system(size: 13))
                        Spacer(minLength: 4)
                        Menu {
                            if store.knownWiFiSSIDs.isEmpty {
                                Text(t("ui_wifi_none_found"))
                            } else {
                                ForEach(store.knownWiFiSSIDs, id: \.self) { ssid in
                                    let isTrusted = store.trustedWiFiSSIDs.contains { $0.caseInsensitiveCompare(ssid) == .orderedSame }
                                    Button(action: {
                                        store.toggleTrustedWiFi(ssid)
                                    }) {
                                        if isTrusted {
                                            Label(ssid, systemImage: "checkmark")
                                        } else {
                                            Text(ssid)
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button(t("ui_wifi_refresh_list")) {
                                store.refreshKnownWiFiSSIDs()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "wifi")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(t("ui_wifi_select_saved"))
                            }
                        }
                        .controlSize(.small)
                        .fixedSize()

                        Button(showManualWiFiInput ? t("cancel") : t("ui_wifi_manual_btn")) {
                            showManualWiFiInput.toggle()
                            if !showManualWiFiInput {
                                newTrustedWiFiInput = ""
                            }
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    if showManualWiFiInput {
                        SettingsRowDivider()
                        HStack(spacing: 6) {
                            TextField(t("ui_trusted_wifi_placeholder"), text: $newTrustedWiFiInput)
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .font(.system(size: 12))
                                .onSubmit {
                                    addEnteredWiFi()
                                }
                            Button(t("ui_add")) {
                                addEnteredWiFi()
                            }
                            .controlSize(.small)
                            .disabled(newTrustedWiFiInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }

                    if !store.trustedWiFiSSIDs.isEmpty && store.currentWiFiSSID == nil && !store.hasLocationPermissionForWiFi {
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
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }

                    if !store.trustedWiFiSSIDs.isEmpty {
                        SettingsRowDivider()
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(store.trustedWiFiSSIDs, id: \.self) { ssid in
                                    let isActive = store.activeTrustedWiFi?.caseInsensitiveCompare(ssid) == .orderedSame
                                    HStack(spacing: 4) {
                                        Image(systemName: "wifi")
                                            .font(.system(size: 10))
                                            .foregroundColor(isActive ? .green : .secondary)
                                        Text(ssid)
                                            .font(.system(size: 11.5, weight: isActive ? .medium : .regular))
                                        Button(action: {
                                            store.removeTrustedWiFi(ssid)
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
                                        Capsule().fill(isActive ? Color.green.opacity(0.14) : Color.primary.opacity(0.08))
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                }
                .onAppear {
                    store.refreshKnownWiFiSSIDs()
                }
            }

            SettingsCard(title: t("ui_custom_script_section")) {
                HStack(spacing: 8) {
                    Text(t("ui_custom_script_enable"))
                        .font(.system(size: 13))
                    Spacer()
                    if store.customScriptEnabled {
                        Button(action: {
                            chooseCustomScriptFiles()
                        }) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.primary.opacity(0.85))
                                .frame(width: 22, height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.primary.opacity(0.08))
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(t("ui_add_script"))
                    }
                    Toggle("", isOn: Binding(get: { store.customScriptEnabled }, set: { enabled in
                        store.setCustomScriptEnabled(enabled)
                        if !enabled {
                            scriptTestFeedback = nil
                        }
                    }))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

                if store.customScriptEnabled {
                    SettingsRowDivider()
                    if store.customScripts.isEmpty {
                        Text(t("ui_custom_script_empty_plus"))
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(store.customScripts.enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    SettingsRowDivider()
                                }
                                HStack(spacing: 8) {
                                    Toggle("", isOn: Binding(
                                        get: { item.enabled },
                                        set: { store.setCustomScriptItemEnabled(id: item.id, enabled: $0) }
                                    ))
                                    .toggleStyle(.checkbox)
                                    .labelsHidden()

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.displayName)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundColor(item.enabled ? .primary : .secondary)
                                            .lineLimit(1)
                                        Text((item.path as NSString).abbreviatingWithTildeInPath)
                                            .font(.system(size: 10.5).monospaced())
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer(minLength: 4)
                                    Button(t("ui_test_script")) {
                                        let ok = store.testCustomScript(at: item.path)
                                        scriptTestFeedback = (
                                            scriptId: item.id,
                                            message: "\(item.displayName): \(ok ? t("ui_test_script_ok") : t("ui_test_script_fail"))"
                                        )
                                    }
                                    .controlSize(.small)

                                    Button(action: {
                                        if scriptTestFeedback?.scriptId == item.id {
                                            scriptTestFeedback = nil
                                        }
                                        store.removeCustomScriptItem(id: item.id)
                                    }) {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 13))
                                            .foregroundColor(.secondary)
                                            .padding(2)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                            }
                        }
                    }

                    if let feedback = scriptTestFeedback,
                       store.customScripts.contains(where: { $0.id == feedback.scriptId }) {
                        SettingsRowDivider()
                        Text(feedback.message)
                            .font(.system(size: 11))
                            .foregroundColor(.accentColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                    }
                }
            }
        }
    }

    private func addEnteredWiFi() {
        let trimmed = newTrustedWiFiInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addTrustedWiFi(trimmed)
        newTrustedWiFiInput = ""
    }

    private func chooseCustomScriptFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.title = t("ui_add_script")
        if panel.runModal() == .OK {
            let paths = panel.urls.map { $0.path }
            if !paths.isEmpty {
                store.addCustomScripts(paths: paths)
                scriptTestFeedback = nil
            }
        }
    }

    // MARK: Tab 3 - Global Shortcuts & Activity History

    private var shortcutsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(
                title: t("ui_global_shortcuts"),
                footer: t("ui_shortcut_hint")
            ) {
                shortcutRow(title: t("lock_now"), action: .lockNow)
                SettingsRowDivider()
                shortcutRow(title: t("ui_shortcut_toggle_popover"), action: .togglePopover)
                SettingsRowDivider()
                shortcutRow(title: t("ui_shortcut_open_settings"), action: .openSettings)
                SettingsRowDivider()
                shortcutRow(title: t("ui_shortcut_toggle_pause"), action: .togglePauseAutoLock)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(t("ui_activity_history_section"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    if !store.activityHistory.isEmpty {
                        Button(t("ui_clear_history")) {
                            store.clearActivityHistory()
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.accentColor)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)

                Group {
                    if store.activityHistory.isEmpty {
                        Text(t("ui_activity_history_empty"))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                    } else {
                        ScrollView(.vertical, showsIndicators: true) {
                            VStack(spacing: 0) {
                                ForEach(Array(store.activityHistory.enumerated()), id: \.element.id) { index, event in
                                    if index > 0 {
                                        SettingsRowDivider()
                                    }
                                    activityRow(event)
                                }
                            }
                        }
                        .frame(height: min(176, CGFloat(store.activityHistory.count) * 34))
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
            }
        }
    }

    private func activityRow(_ event: ActivityEvent) -> some View {
        let info = activityDisplayInfo(for: event.kind)
        return HStack(spacing: 8) {
            Image(systemName: info.symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(info.color)
                .frame(width: 16)
            Text(info.label)
                .font(.system(size: 12, weight: .medium))
            if let name = event.deviceName {
                Text(name)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else if let detail = event.detail {
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let rssi = event.rssi {
                Text("\(rssi) dBm")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(.secondary)
            }
            Text(Self.eventTimeFormatter.string(from: event.date))
                .font(.system(size: 11).monospacedDigit())
                .foregroundColor(.secondary.opacity(0.8))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func activityDisplayInfo(for kind: ActivityEventKind) -> (symbol: String, label: String, color: Color) {
        switch kind {
        case .lockedAway: return ("lock.fill", t("ui_event_locked_away"), .orange)
        case .lockedSignalLost: return ("wifi.slash", t("ui_event_locked_lost"), .orange)
        case .lockedManual: return ("lock.fill", t("ui_event_locked_manual"), .secondary)
        case .unlocked: return ("lock.open.fill", t("ui_event_unlocked"), .green)
        case .woke: return ("sun.max.fill", t("ui_event_woke"), .accentColor)
        case .paused: return ("pause.circle.fill", t("ui_event_paused"), .accentColor)
        case .resumed: return ("play.circle.fill", t("ui_event_resumed"), .green)
        case .lockCanceled: return ("hand.raised.fill", t("ui_event_lock_canceled"), .secondary)
        }
    }

    private func shortcutRow(title: String, action: HotKeyAction) -> some View {
        let isRecording = store.recordingAction == action
        let combo = store.shortcuts[action]
        let hasError = store.shortcutErrors.contains(action)
        let hasWarning = store.shortcutWarnings.contains(action)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                if hasError && !isRecording {
                    Text(t("ui_shortcut_conflict"))
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                } else if hasWarning && !isRecording {
                    Text(t("ui_shortcut_system_warning"))
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                }
            }
            Spacer()
            HStack(spacing: 6) {
                Button(action: {
                    if isRecording {
                        onCancelRecordingShortcut()
                    } else {
                        onStartRecordingShortcut(action)
                    }
                }) {
                    Text(
                        isRecording
                            ? t("ui_shortcut_press_keys")
                            : (combo?.displayString ?? t("ui_shortcut_record"))
                    )
                    .font(.system(size: 12, weight: (isRecording || combo != nil) ? .medium : .regular))
                    .foregroundColor(
                        isRecording
                            ? .white
                            : (combo != nil ? .primary : .secondary)
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .frame(minWidth: 112)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                isRecording
                                    ? Color.accentColor
                                    : Color.primary.opacity(combo != nil ? 0.10 : 0.06)
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                isRecording ? Color.accentColor : Color.primary.opacity(0.12),
                                lineWidth: 0.75
                            )
                    )
                }
                .buttonStyle(.plain)

                if combo != nil && !isRecording {
                    Button(action: {
                        store.setShortcut(nil, for: action)
                    }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(t("ui_shortcut_clear"))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: Tab 4 - General & Security

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: t("ui_security_section")) {
                HStack(spacing: 10) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 14))
                        .foregroundColor(store.hasStoredPassword ? .green : .orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_unlock_password"))
                            .font(.system(size: 13))
                        Text(store.hasStoredPassword ? t("ui_password_stored_caption") : t("password_not_set"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if store.hasStoredPassword {
                        Button(t("clear_password")) {
                            onClearPassword()
                        }
                        .controlSize(.small)
                    }
                    Button(store.hasStoredPassword ? t("ui_change_password") : t("set_password")) {
                        onOpenPassword()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(t("ui_permissions_section"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button(action: {
                        store.recheckPermissions()
                    }) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                            Text(t("ui_permission_recheck"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)

                VStack(spacing: 0) {
                    permissionRow(
                        symbol: "dot.radiowaves.left.and.right",
                        title: t("ui_permission_bluetooth"),
                        caption: t("ui_permission_bluetooth_caption"),
                        granted: store.hasBluetoothPermission,
                        action: { store.openBluetoothPrivacySettings() }
                    )
                    SettingsRowDivider()
                    permissionRow(
                        symbol: "hand.raised.fill",
                        title: t("ui_permission_accessibility"),
                        caption: t("ui_permission_accessibility_caption"),
                        granted: store.hasAccessibilityPermission,
                        action: { store.openAccessibilitySettings() }
                    )
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )

                if store.hasMissingPermissions {
                    Text(t("ui_permissions_footer"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .padding(.top, 1)
                }
            }

            SettingsCard(
                title: t("ui_bluetooth_section"),
                footer: t("enter_rssi_threshold_info")
            ) {
                toggleRow(
                    title: t("passive_mode"),
                    isOn: Binding(get: { store.passiveMode }, set: { store.setPassiveMode($0) })
                )
                SettingsRowDivider()
                rssiSliderRow(
                    title: t("ui_scan_min_rssi"),
                    value: Binding(get: { Double(store.thresholdRSSI) }, set: { store.setThresholdRSSI(Int($0)) }),
                    range: -100 ... -30
                )
            }

            SettingsCard(title: t("ui_system_section")) {
                toggleRow(
                    title: t("launch_at_login"),
                    isOn: Binding(get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) })
                )
                SettingsRowDivider()
                toggleRow(
                    title: t("ui_show_in_dock"),
                    isOn: Binding(get: { store.showInDock }, set: { store.setShowInDock($0) })
                )
                SettingsRowDivider()
                HStack {
                    Text(t("ui_menubar_style"))
                        .font(.system(size: 13))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { store.menuBarDisplayStyle },
                        set: { store.setMenuBarDisplayStyle($0) }
                    )) {
                        Text(t("ui_menubar_style_icon_only")).tag(MenuBarDisplayStyle.iconOnly)
                        Text(t("ui_menubar_style_bars")).tag(MenuBarDisplayStyle.iconAndBars)
                        Text(t("ui_menubar_style_stacked")).tag(MenuBarDisplayStyle.compactStacked)
                        Text(t("ui_menubar_style_number")).tag(MenuBarDisplayStyle.iconAndNumber)
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 118)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                SettingsRowDivider()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_quick_actions_section"))
                            .font(.system(size: 13))
                        let enabledCount = store.quickActions.filter { $0.enabled }.count
                        Text(
                            enabledCount == 0
                                ? t("ui_quick_actions_all_hidden")
                                : String(format: t("ui_quick_actions_count_caption"), enabledCount, store.quickActions.count)
                        )
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(action: {
                        onOpenQuickActions()
                    }) {
                        Text(t("ui_customize_btn"))
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .frame(width: 118)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                SettingsRowDivider()
                toggleRow(
                    title: t("automatically_check_for_updates"),
                    isOn: Binding(get: { store.autoCheckUpdates }, set: { store.setAutoCheckUpdates($0) })
                )
                SettingsRowDivider()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.appVersionString)
                            .font(.system(size: 13))
                        if store.hasPendingUpdate {
                            Text(t("notification_update_available"))
                                .font(.system(size: 11))
                                .foregroundColor(.accentColor)
                        }
                    }
                    Spacer()
                    Button(t("ui_view_logs_short")) {
                        onOpenLogs()
                    }
                    .controlSize(.small)
                    Button(t("about")) {
                        onOpenAbout()
                    }
                    .controlSize(.small)
                    Button(t("check_for_updates")) {
                        onCheckUpdates()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: Reusable Rows

    private func permissionRow(
        symbol: String,
        title: String,
        caption: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(granted ? .green : .orange)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13))
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if granted {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                    Text(t("ui_permission_granted"))
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundColor(.green)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(Color.green.opacity(0.12))
                )
            } else {
                Button(t("ui_permission_open_settings")) {
                    action()
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func toggleRow(title: String, isOn: Binding<Bool>, disabled: Bool = false) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(disabled ? .secondary : .primary)
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(disabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func rssiSliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        liveRSSI: Int? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13))
                Spacer()
                if let live = liveRSSI {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 5, height: 5)
                        Text(String(format: t("ui_live_rssi_short"), live))
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundColor(.green)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(Color.green.opacity(0.12))
                    )
                }
                Text("\(Int(value.wrappedValue)) dBm")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundColor(.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(Color.accentColor.opacity(0.12))
                    )
            }
            HStack(spacing: 8) {
                Text(t("ui_far_short"))
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                ZStack(alignment: .leading) {
                    Slider(value: value, in: range, step: 5)
                        .controlSize(.small)
                    if let live = liveRSSI {
                        GeometryReader { geo in
                            let clamped = min(range.upperBound, max(range.lowerBound, Double(live)))
                            let frac = (clamped - range.lowerBound) / max(1.0, range.upperBound - range.lowerBound)
                            let inset: CGFloat = 7
                            let usableWidth = max(0, geo.size.width - inset * 2)
                            let xPos = inset + usableWidth * CGFloat(frac)
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color.green)
                                .frame(width: 3, height: 12)
                                .shadow(color: Color.green.opacity(0.6), radius: 2)
                                .position(x: xPos, y: geo.size.height / 2)
                                .allowsHitTesting(false)
                        }
                        .frame(height: 18)
                        .allowsHitTesting(false)
                    }
                }
                Text(t("ui_near_short"))
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

// MARK: - Quick Actions Customization Window

@available(macOS 12.0, *)
private struct QuickActionsEditorView: View {
    @ObservedObject var store: BLEUnlockUIStore
    var onClose: () -> Void
    @State private var draggingQuickAction: QuickActionItem? = nil

    var body: some View {
        let enabledItems = store.quickActions.filter { $0.enabled }.map { $0.item }
        let isDefault = store.quickActions == QuickActionConfig.defaultConfigs

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_quick_actions_section"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(t("ui_quick_actions_footer"))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
            }

            VStack(spacing: 0) {
                // Live preview strip matching the popover top dock
                HStack(spacing: 5) {
                    if enabledItems.isEmpty {
                        Text(t("ui_quick_actions_all_hidden"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 26)
                    } else {
                        ForEach(enabledItems) { item in
                            Image(systemName: item.defaultSymbol)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(item == .quit ? .red.opacity(0.85) : .primary.opacity(0.82))
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(Color.primary.opacity(0.065))
                                )
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                SettingsRowDivider()

                ForEach(Array(store.quickActions.enumerated()), id: \.element.id) { index, config in
                    if index > 0 {
                        SettingsRowDivider()
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.secondary.opacity(0.6))
                            .frame(width: 14)

                        Toggle("", isOn: Binding(
                            get: { config.enabled },
                            set: { store.setQuickActionEnabled(config.item, enabled: $0) }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        Image(systemName: config.item.defaultSymbol)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(config.enabled ? (config.item == .quit ? .red.opacity(0.85) : .primary.opacity(0.85)) : .secondary)
                            .frame(width: 22, height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(Color.primary.opacity(config.enabled ? 0.08 : 0.04))
                            )

                        Text(config.item.title)
                            .font(.system(size: 12.5))
                            .foregroundColor(config.enabled ? .primary : .secondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        HStack(spacing: 3) {
                            Button(action: {
                                store.moveQuickAction(from: index, to: index - 1)
                            }) {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(index > 0 ? .primary.opacity(0.78) : .secondary.opacity(0.32))
                                    .frame(width: 21, height: 21)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(Color.primary.opacity(index > 0 ? 0.065 : 0.03))
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(index == 0)

                            Button(action: {
                                store.moveQuickAction(from: index, to: index + 1)
                            }) {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(index < store.quickActions.count - 1 ? .primary.opacity(0.78) : .secondary.opacity(0.32))
                                    .frame(width: 21, height: 21)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(Color.primary.opacity(index < store.quickActions.count - 1 ? 0.065 : 0.03))
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(index == store.quickActions.count - 1)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6.5)
                    .background(draggingQuickAction == config.item ? Color.accentColor.opacity(0.08) : Color.clear)
                    .contentShape(Rectangle())
                    .onDrag {
                        draggingQuickAction = config.item
                        return NSItemProvider(object: config.item.rawValue as NSString)
                    }
                    .onDrop(
                        of: [.plainText],
                        delegate: QuickActionDropDelegate(
                            targetItem: config.item,
                            draggingItem: $draggingQuickAction,
                            items: store.quickActions.map { $0.item },
                            onMove: { fromIndex, toIndex in
                                withAnimation(.easeInOut(duration: 0.14)) {
                                    store.moveQuickAction(from: fromIndex, to: toIndex)
                                }
                            }
                        )
                    )
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )

            HStack {
                Button(t("ui_reset_default")) {
                    store.resetQuickActions()
                }
                .disabled(isDefault)
                Spacer()
                Button(t("ui_done")) {
                    onClose()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(width: 386)
    }
}

// MARK: - Quick Action Drag-and-Drop Delegate

@available(macOS 12.0, *)
private struct QuickActionDropDelegate: DropDelegate {
    let targetItem: QuickActionItem
    @Binding var draggingItem: QuickActionItem?
    let items: [QuickActionItem]
    let onMove: (Int, Int) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging = draggingItem, dragging != targetItem,
              let fromIndex = items.firstIndex(of: dragging),
              let toIndex = items.firstIndex(of: targetItem) else {
            return
        }
        onMove(fromIndex, toIndex)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingItem = nil
        return true
    }
}

// MARK: - Password Editor Window

@available(macOS 12.0, *)
private struct PasswordEditorView: View {
    let alreadySet: Bool
    let username: String
    var onSave: (String) -> Void
    var onClear: () -> Void
    var onCancel: () -> Void

    @State private var password: String = ""
    @State private var showPassword: Bool = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill((alreadySet ? Color.green : Color.accentColor).opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: alreadySet ? "key.fill" : "lock.open.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(alreadySet ? .green : .accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(alreadySet ? t("password_already_set_title") : t("enter_password"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(String(format: t("ui_password_account_subtitle"), username))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
            }

            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(alreadySet ? t("ui_password_new_label") : t("ui_password_login_label"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)

                    HStack(spacing: 6) {
                        Group {
                            if showPassword {
                                TextField(
                                    alreadySet ? t("password_already_set_placeholder") : t("ui_password_input_placeholder"),
                                    text: $password
                                )
                            } else {
                                SecureField(
                                    alreadySet ? t("password_already_set_placeholder") : t("ui_password_input_placeholder"),
                                    text: $password
                                )
                            }
                        }
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($fieldFocused)
                        .onSubmit {
                            submitPassword()
                        }

                        Button(action: {
                            showPassword.toggle()
                            fieldFocused = true
                        }) {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(showPassword ? t("ui_password_hide") : t("ui_password_show"))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(NSColor.textBackgroundColor).opacity(0.6))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                fieldFocused ? Color.accentColor.opacity(0.8) : Color.primary.opacity(0.14),
                                lineWidth: fieldFocused ? 1.5 : 0.75
                            )
                    )
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )

                Text(alreadySet ? t("password_already_set_info") : t("password_info"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }

            HStack(spacing: 8) {
                if alreadySet {
                    Button(role: .destructive, action: onClear) {
                        Text(t("clear_password"))
                            .font(.system(size: 12))
                    }
                }
                Spacer()
                Button(t("cancel")) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button(t("ok")) {
                    submitPassword()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!alreadySet && password.isEmpty)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(width: 376)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                fieldFocused = true
            }
        }
    }

    private func submitPassword() {
        if !alreadySet && password.isEmpty { return }
        onSave(password)
    }
}

// MARK: - About Window

@available(macOS 12.0, *)
private struct AboutView: View {
    let versionString: String
    var onCheckUpdates: () -> Void
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 8) {
                if let icon = NSImage(named: NSImage.applicationIconName) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 64, height: 64)
                }
                Text("BLEUnlock")
                    .font(.system(size: 17, weight: .bold))
                Text(versionString)
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(Color.primary.opacity(0.07))
                    )
                Text(t("ui_about_tagline"))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 1)
            }

            VStack(spacing: 0) {
                aboutLinkRow(
                    symbol: "globe",
                    title: t("ui_about_homepage"),
                    url: URL(string: "https://github.com/Skyearn/BLEUnlock#readme")!
                )
                SettingsRowDivider()
                aboutLinkRow(
                    symbol: "doc.text",
                    title: t("ui_about_changelog"),
                    url: URL(string: "https://github.com/Skyearn/BLEUnlock/blob/master/CHANGELOG.md")!
                )
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )

            HStack {
                Button(t("check_for_updates")) {
                    onCheckUpdates()
                }
                .controlSize(.small)
                Spacer()
                Button(t("ui_done")) {
                    onClose()
                }
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(width: 320)
    }

    private func aboutLinkRow(symbol: String, title: String, url: URL) -> some View {
        Button(action: {
            NSWorkspace.shared.open(url)
        }) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.accentColor)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundColor(.primary)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Device Calibration Sheet & Pre-Lock Countdown HUD

@available(macOS 12.0, *)
private struct DeviceCalibrationView: View {
    let row: UIDeviceRow
    @State var aliasText: String
    @State var offsetValue: Double
    var onSave: (String?, Int) -> Void
    var onCancel: () -> Void

    init(row: UIDeviceRow, onSave: @escaping (String?, Int) -> Void, onCancel: @escaping () -> Void) {
        self.row = row
        _aliasText = State(initialValue: row.customAlias ?? "")
        _offsetValue = State(initialValue: Double(row.rssiOffset))
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var previewRSSI: Int? {
        guard let current = row.rssi else { return nil }
        let raw = current - row.rssiOffset
        return max(-126, min(-1, raw + Int(offsetValue)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: row.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.accentColor)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.accentColor.opacity(0.14)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(t("ui_device_calibrate_title"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(row.originalTitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(t("ui_device_alias_label"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                TextField(row.originalTitle, text: $aliasText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(t("ui_device_offset_label"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(String(format: "%+d dBm", Int(offsetValue)))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundColor(.accentColor)
                }
                Slider(value: $offsetValue, in: -20 ... 20, step: 1)
                    .controlSize(.small)
                HStack {
                    Text("-20 dBm")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                    Spacer()
                    if let preview = previewRSSI {
                        Text(String(format: t("ui_device_offset_preview"), preview))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Text("+20 dBm")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
                Text(t("ui_device_offset_hint"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button(t("ui_reset")) {
                    aliasText = ""
                    offsetValue = 0
                }
                .controlSize(.small)
                Spacer()
                Button(t("cancel")) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                Button(t("ok")) {
                    let trimmed = aliasText.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(trimmed.isEmpty ? nil : trimmed, Int(offsetValue))
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(16)
        .frame(width: 340)
    }
}

@available(macOS 12.0, *)
private final class PreLockCountdownState: ObservableObject {
    @Published var remainingSeconds: Int = 3
}

@available(macOS 12.0, *)
private struct PreLockCountdownView: View {
    @ObservedObject var state: PreLockCountdownState
    var onCancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.circle.fill")
                .font(.system(size: 20))
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(String(format: t("ui_prelock_countdown_title"), state.remainingSeconds))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                Text(t("ui_prelock_countdown_subtitle"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 6)
            Button(t("cancel")) {
                onCancel()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 310)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.75)
                .allowsHitTesting(false)
        )
    }
}

@available(macOS 12.0, *)
private struct StatusToastView: View {
    let symbol: String
    let isGreen: Bool
    let title: String
    let subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundColor(isGreen ? .green : .accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let subtitle = subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(width: 280)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder((isGreen ? Color.green : Color.accentColor).opacity(0.32), lineWidth: 0.75)
                .allowsHitTesting(false)
        )
    }
}

// MARK: - Diagnostic Log Viewer

@available(macOS 12.0, *)
private final class DiagnosticLogStore: ObservableObject {
    weak var appDelegate: AppDelegate?
    @Published var diagnostic: LockDiagnosticSnapshot? = nil
    @Published var entries: [AppLogEntry] = []
    @Published var selectedCategory: AppLogCategory? = nil
    @Published var searchText: String = ""
    @Published var copiedFeedback: Bool = false

    private var timer: Timer?
    private var logObserver: NSObjectProtocol?

    init(appDelegate: AppDelegate?) {
        self.appDelegate = appDelegate
        refreshAll()
    }

    func startLiveUpdates() {
        refreshAll()
        if logObserver == nil {
            logObserver = NotificationCenter.default.addObserver(
                forName: AppLogger.didAppendNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.entries = AppLogger.shared.snapshot()
            }
        }
        if timer == nil {
            let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.refreshDiagnostic()
            }
            timer = t
            RunLoop.main.add(t, forMode: .common)
        }
    }

    func stopLiveUpdates() {
        timer?.invalidate()
        timer = nil
        if let obs = logObserver {
            NotificationCenter.default.removeObserver(obs)
            logObserver = nil
        }
    }

    func refreshAll() {
        entries = AppLogger.shared.snapshot()
        refreshDiagnostic()
    }

    func refreshDiagnostic() {
        diagnostic = appDelegate?.buildLockDiagnosticSnapshot()
    }

    func clearLogs() {
        AppLogger.shared.clear()
        entries = []
    }

    var filteredEntries: [AppLogEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.reversed().filter { entry in
            if let cat = selectedCategory, entry.category != cat {
                return false
            }
            if !query.isEmpty {
                return entry.message.localizedCaseInsensitiveContains(query)
            }
            return true
        }
    }

    func copyDiagnosticAndLogs() {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        var lines: [String] = []
        if let d = diagnostic {
            lines.append("=== BLEUnlock Lock Diagnostics ===")
            lines.append("Status: \(d.summary)")
            lines.append("Thresholds: unlock=\(d.unlockRSSI) dBm, lock=\(d.lockRSSI) dBm, logic=\(d.lockLogicText), delay=\(d.awayDelay)s")
            lines.append("Flags: shouldLock=\(d.shouldLockFlag), timerRunning=\(d.timerRunning), idle=\(d.idleSeconds)s")
            for dev in d.devices {
                let rssiStr = dev.rssi.map { "\($0) dBm" } ?? "nil"
                let weakStr = dev.weakSeconds.map { String(format: "%.1fs", $0) } ?? "-"
                let ageStr = dev.sampleAge.map { String(format: "%.1fs", $0) } ?? "-"
                lines.append("  - \(dev.name): rssi=\(rssiStr) (offset=\(dev.offset)), presence=\(dev.presence), weak=\(weakStr), age=\(ageStr)")
            }
            lines.append("")
        }
        lines.append("=== Recent Logs (\(filteredEntries.count)) ===")
        for entry in filteredEntries.reversed() {
            lines.append("\(df.string(from: entry.date)) [\(entry.category.rawValue)] \(entry.message)")
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(lines.joined(separator: "\n"), forType: .string)
        copiedFeedback = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            self?.copiedFeedback = false
        }
    }
}

@available(macOS 12.0, *)
private struct DiagnosticLogView: View {
    @ObservedObject var logStore: DiagnosticLogStore

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let d = logStore.diagnostic {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: d.isBlocked ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(d.isBlocked ? .orange : .green)
                        Text(d.summary)
                            .font(.system(size: 12.5, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button(t("ui_refresh")) {
                            logStore.refreshAll()
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 10) {
                        diagChip("锁定 \(d.lockEnabled ? "\(d.lockRSSI) dBm" : "关闭")")
                        diagChip("逻辑: \(d.lockLogicText)")
                        diagChip("延迟 \(d.awayDelay)s")
                        diagChip("空闲 \(d.idleSeconds)s")
                        diagChip("shouldLock=\(d.shouldLockFlag ? "是" : "否")")
                        diagChip("轮询=\(d.timerRunning ? "开" : "关")")
                    }

                    if !d.devices.isEmpty {
                        VStack(spacing: 4) {
                            ForEach(d.devices) { dev in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(dev.isWeakEnough ? Color.orange : (dev.rssi != nil ? Color.green : Color.secondary.opacity(0.4)))
                                        .frame(width: 6, height: 6)
                                    Text(dev.name)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer(minLength: 6)
                                    Text(dev.rssi.map { "\($0) dBm" } ?? t("not_detected"))
                                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                                        .foregroundColor(.primary)
                                        .frame(width: 56, alignment: .trailing)
                                    Text(dev.statusText)
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundColor(dev.isWeakEnough ? .orange : .secondary)
                                        .frame(width: 112, alignment: .trailing)
                                    Text(dev.sampleAge.map { String(format: "%.1fs前", $0) } ?? "-")
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundColor(.secondary.opacity(0.85))
                                        .frame(width: 46, alignment: .trailing)
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(d.isBlocked ? Color.orange.opacity(0.08) : Color.primary.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(d.isBlocked ? Color.orange.opacity(0.25) : Color.primary.opacity(0.08), lineWidth: 0.75)
                )
            }

            HStack(spacing: 6) {
                categoryFilterButton(nil, title: t("ui_log_cat_all"))
                categoryFilterButton(.lock, title: t("ui_log_cat_lock"))
                categoryFilterButton(.bluetooth, title: t("ui_log_cat_bluetooth"))
                categoryFilterButton(.hotkey, title: t("ui_log_cat_hotkey"))
                categoryFilterButton(.system, title: t("ui_log_cat_system"))
                Spacer(minLength: 6)
                TextField(t("ui_log_search_placeholder"), text: $logStore.searchText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                    .frame(width: 150)
            }

            Group {
                if logStore.filteredEntries.isEmpty {
                    VStack {
                        Spacer()
                        Text(t("ui_log_empty"))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(logStore.filteredEntries) { entry in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(Self.timeFormatter.string(from: entry.date))
                                        .font(.system(size: 10.5).monospaced())
                                        .foregroundColor(.secondary)
                                    Text(categoryLabel(entry.category))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(categoryColor(entry.category))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(
                                            Capsule().fill(categoryColor(entry.category).opacity(0.14))
                                        )
                                    Text(entry.message)
                                        .font(.system(size: 11.5).monospaced())
                                        .foregroundColor(.primary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .frame(minHeight: 200, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )

            HStack {
                Text(String(format: t("ui_log_count"), logStore.filteredEntries.count))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Spacer()
                Button(logStore.copiedFeedback ? t("ui_log_copied") : t("ui_log_copy")) {
                    logStore.copyDiagnosticAndLogs()
                }
                .controlSize(.small)
                Button(t("ui_clear_history")) {
                    logStore.clearLogs()
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(minWidth: 580, minHeight: 460)
    }

    private func diagChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundColor(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
    }

    private func categoryFilterButton(_ category: AppLogCategory?, title: String) -> some View {
        let selected = logStore.selectedCategory == category
        return Button(action: {
            logStore.selectedCategory = category
        }) {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? .accentColor : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func categoryLabel(_ cat: AppLogCategory) -> String {
        switch cat {
        case .lock: return t("ui_log_cat_lock")
        case .bluetooth: return t("ui_log_cat_bluetooth")
        case .hotkey: return t("ui_log_cat_hotkey")
        case .system: return t("ui_log_cat_system")
        }
    }

    private func categoryColor(_ cat: AppLogCategory) -> Color {
        switch cat {
        case .lock: return .orange
        case .bluetooth: return .accentColor
        case .hotkey: return .purple
        case .system: return .green
        }
    }
}

// MARK: - Popover & Settings Window Controller

private final class FloatingPopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@available(macOS 12.0, *)
final class ModernUIController: NSObject, NSPopoverDelegate, NSWindowDelegate {
    weak var appDelegate: AppDelegate?
    let store: BLEUnlockUIStore
    let popover = NSPopover()
    private var floatingPanel: FloatingPopoverPanel?
    private var floatingHostingController: NSHostingController<AnyView>?
    private var settingsWindow: NSWindow?
    private var logWindow: NSWindow?
    private var logStore: DiagnosticLogStore?
    private var calibrationWindow: NSWindow?
    private var passwordWindow: NSWindow?
    private var quickActionsWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var countdownPanel: FloatingPopoverPanel?
    private var countdownState = PreLockCountdownState()
    private var countdownTimer: Timer?
    private var countdownInputMonitor: Any?
    private var countdownCancelHandler: (() -> Void)?
    private var countdownInitialMouse: NSPoint = .zero
    private var toastPanel: FloatingPopoverPanel?
    private var toastDismissWorkItem: DispatchWorkItem?
    private var flagsMonitor: Any?
    private var keyDownMonitor: Any?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?
    private var shortcutRecordMonitor: Any?
    private var deviceListOpenedAt: TimeInterval = 0

    var isDeviceListShown: Bool {
        popover.isShown || (floatingPanel?.isVisible == true)
    }

    var isUIVisible: Bool {
        isDeviceListShown
            || (settingsWindow?.isVisible == true)
            || (calibrationWindow?.isVisible == true)
            || (quickActionsWindow?.isVisible == true)
    }

    init(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
        self.store = BLEUnlockUIStore(appDelegate: appDelegate)
        super.init()

        // Use .applicationDefined and manage outside-click/resign dismissal explicitly so
        // global hotkey invocation while another app is active never triggers macOS Sequoia's
        // transient popover immediate-close race.
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.delegate = self

        let hostingController = NSHostingController(rootView: makePopoverRootView())
        if #available(macOS 13.0, *) {
            hostingController.sizingOptions = [.preferredContentSize]
        }
        popover.contentViewController = hostingController
    }

    private func makePopoverRootView() -> ControlCenterPopoverView {
        ControlCenterPopoverView(
            store: store,
            onClose: { [weak self] in self?.closePopover() },
            onOpenSettings: { [weak self] tab in self?.openSettings(tab: tab) },
            onOpenPassword: { [weak self] in self?.appDelegate?.askPassword() },
            onLockNow: { [weak self] in self?.appDelegate?.lockNow() },
            onOpenBluetoothSettings: { [weak self] in self?.appDelegate?.openBluetoothSettings() },
            onOpenAbout: { [weak self] in self?.appDelegate?.showAboutBox() },
            onOpenLogs: { [weak self] in self?.openDiagnosticLogs() },
            onEditDevice: { [weak self] row in self?.openDeviceCalibration(for: row) },
            onShowPauseMenu: { [weak self] in self?.showPauseContextMenu() },
            onQuit: { NSApplication.shared.terminate(nil) }
        )
    }

    private func showPauseContextMenu() {
        let menu = NSMenu()
        if store.autoLockPaused {
            let resumeItem = NSMenuItem(title: t("ui_resume_autolock"), action: #selector(handleResumeAutoLock), keyEquivalent: "")
            resumeItem.target = self
            menu.addItem(resumeItem)
            menu.addItem(NSMenuItem.separator())
        }
        let pause15 = NSMenuItem(title: t("ui_pause_15m"), action: #selector(handlePause15m), keyEquivalent: "")
        pause15.target = self
        menu.addItem(pause15)
        let pause30 = NSMenuItem(title: t("ui_pause_30m"), action: #selector(handlePause30m), keyEquivalent: "")
        pause30.target = self
        menu.addItem(pause30)
        let pause60 = NSMenuItem(title: t("ui_pause_1h"), action: #selector(handlePause1h), keyEquivalent: "")
        pause60.target = self
        menu.addItem(pause60)
        let pauseForever = NSMenuItem(title: t("ui_pause_indefinite"), action: #selector(handlePauseIndefinite), keyEquivalent: "")
        pauseForever.target = self
        menu.addItem(pauseForever)

        if let window = (popover.isShown ? popover.contentViewController?.view.window : floatingPanel),
           let contentView = window.contentView {
            let locInWindow = window.mouseLocationOutsideOfEventStream
            let locInView = contentView.convert(locInWindow, from: nil)
            menu.popUp(positioning: nil, at: NSPoint(x: locInView.x - 10, y: locInView.y - 12), in: contentView)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }

    private func makeRightClickMenu() -> NSMenu {
        appDelegate?.syncAutoLockPauseExpiration()
        let isPaused = appDelegate?.autoLockPaused ?? false

        let menu = NSMenu()
        let lockItem = NSMenuItem(title: t("lock_now"), action: #selector(handleLockNow), keyEquivalent: "")
        lockItem.target = self
        menu.addItem(lockItem)

        let pauseMenu = NSMenu()
        if isPaused {
            let resumeItem = NSMenuItem(title: t("ui_resume_autolock"), action: #selector(handleResumeAutoLock), keyEquivalent: "")
            resumeItem.target = self
            pauseMenu.addItem(resumeItem)
            pauseMenu.addItem(NSMenuItem.separator())
        }
        let pause15 = NSMenuItem(title: t("ui_pause_15m"), action: #selector(handlePause15m), keyEquivalent: "")
        pause15.target = self
        pauseMenu.addItem(pause15)
        let pause30 = NSMenuItem(title: t("ui_pause_30m"), action: #selector(handlePause30m), keyEquivalent: "")
        pause30.target = self
        pauseMenu.addItem(pause30)
        let pause60 = NSMenuItem(title: t("ui_pause_1h"), action: #selector(handlePause1h), keyEquivalent: "")
        pause60.target = self
        pauseMenu.addItem(pause60)
        let pauseForever = NSMenuItem(title: t("ui_pause_indefinite"), action: #selector(handlePauseIndefinite), keyEquivalent: "")
        pauseForever.target = self
        pauseMenu.addItem(pauseForever)

        let pauseTitle: String
        if isPaused {
            let suffix = appDelegate?.remainingPauseMinutes().map { String(format: t("ui_pause_duration_mins"), $0) }
                ?? t("ui_pause_indefinite_short")
            pauseTitle = "\(t("ui_pause_banner_title"))（\(suffix)）"
        } else {
            pauseTitle = t("ui_pause_autolock_menu")
        }
        let pauseRoot = NSMenuItem(title: pauseTitle, action: nil, keyEquivalent: "")
        pauseRoot.submenu = pauseMenu
        menu.addItem(pauseRoot)

        let prefsItem = NSMenuItem(title: t("ui_preferences"), action: #selector(handleOpenSettings), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let logItem = NSMenuItem(title: t("ui_view_logs"), action: #selector(handleOpenLogs), keyEquivalent: "")
        logItem.target = self
        menu.addItem(logItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: t("quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
        return menu
    }

    @objc private func handleLockNow() {
        appDelegate?.lockNow()
    }

    @objc private func handlePause15m() {
        appDelegate?.pauseAutoLock(duration: 15 * 60)
    }

    @objc private func handlePause30m() {
        appDelegate?.pauseAutoLock(duration: 30 * 60)
    }

    @objc private func handlePause1h() {
        appDelegate?.pauseAutoLock(duration: 60 * 60)
    }

    @objc private func handlePauseIndefinite() {
        appDelegate?.pauseAutoLock(duration: nil)
    }

    @objc private func handleResumeAutoLock() {
        appDelegate?.resumeAutoLock()
    }

    @objc private func handleOpenSettings() {
        openSettings(tab: .proximity)
    }

    @objc private func handleOpenLogs() {
        openDiagnosticLogs()
    }

    func openDiagnosticLogs() {
        if let window = logWindow, let store = logStore {
            store.startLiveUpdates()
            NSApp.activate(ignoringOtherApps: true)
            if !window.isVisible {
                centerWindowOnActiveScreen(window)
            }
            window.makeKeyAndOrderFront(nil)
            return
        }

        let store = DiagnosticLogStore(appDelegate: appDelegate)
        store.startLiveUpdates()
        self.logStore = store

        let controller = NSHostingController(rootView: DiagnosticLogView(logStore: store))
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_view_logs")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 620, height: 500))
        centerWindowOnActiveScreen(window)
        self.logWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openAboutDialog() {
        if let window = aboutWindow {
            NSApp.activate(ignoringOtherApps: true)
            if !window.isVisible {
                centerWindowOnActiveScreen(window)
            }
            window.makeKeyAndOrderFront(nil)
            return
        }

        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let versionText = build.isEmpty ? "v\(short)" : "v\(short) (\(build))"
        let view = AboutView(
            versionString: versionText,
            onCheckUpdates: { [weak self] in
                self?.appDelegate?.checkForUpdates()
            },
            onClose: { [weak self] in
                self?.aboutWindow?.close()
                self?.aboutWindow = nil
            }
        )
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("about")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        if fit.width > 0 && fit.height > 0 {
            window.setContentSize(NSSize(width: 320, height: fit.height))
        }
        centerWindowOnActiveScreen(window)
        self.aboutWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openQuickActionsDialog() {
        if let window = quickActionsWindow {
            NSApp.activate(ignoringOtherApps: true)
            if !window.isVisible {
                centerWindowOnActiveScreen(window)
            }
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = QuickActionsEditorView(store: store) { [weak self] in
            self?.quickActionsWindow?.close()
            self?.quickActionsWindow = nil
        }
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_quick_actions_section")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        if fit.width > 0 && fit.height > 0 {
            window.setContentSize(NSSize(width: 386, height: fit.height))
        }
        centerWindowOnActiveScreen(window)
        self.quickActionsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openPasswordDialog() {
        passwordWindow?.close()
        passwordWindow = nil

        let alreadySet = appDelegate?.hasStoredPassword() ?? false
        let view = PasswordEditorView(
            alreadySet: alreadySet,
            username: NSUserName(),
            onSave: { [weak self] newPassword in
                if !newPassword.isEmpty {
                    self?.appDelegate?.storePassword(newPassword)
                }
                self?.passwordWindow?.close()
                self?.passwordWindow = nil
            },
            onClear: { [weak self] in
                self?.appDelegate?.deleteStoredPassword()
                self?.passwordWindow?.close()
                self?.passwordWindow = nil
            },
            onCancel: { [weak self] in
                self?.passwordWindow?.close()
                self?.passwordWindow = nil
            }
        )

        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_unlock_password")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        if fit.width > 0 && fit.height > 0 {
            window.setContentSize(NSSize(width: 376, height: fit.height))
        }
        centerWindowOnActiveScreen(window)
        self.passwordWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openDeviceCalibration(for row: UIDeviceRow) {
        calibrationWindow?.close()
        calibrationWindow = nil
        let view = DeviceCalibrationView(
            row: row,
            onSave: { [weak self] alias, offset in
                self?.store.setDeviceAlias(alias, for: row.id)
                self?.store.setDeviceRSSIOffset(offset, for: row.id)
                self?.calibrationWindow?.close()
                self?.calibrationWindow = nil
            },
            onCancel: { [weak self] in
                self?.calibrationWindow?.close()
                self?.calibrationWindow = nil
            }
        )
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_device_calibrate_title")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        if fit.width > 0 && fit.height > 0 {
            window.setContentSize(NSSize(width: 340, height: fit.height))
        }
        centerWindowOnActiveScreen(window)
        self.calibrationWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func showPreLockCountdown(seconds: Int, onCancel: @escaping () -> Void, onComplete: @escaping () -> Void) {
        dismissPreLockCountdown()
        countdownState.remainingSeconds = max(1, seconds)
        countdownCancelHandler = onCancel
        countdownInitialMouse = NSEvent.mouseLocation

        let cornerRadius: CGFloat = 14
        let panel = FloatingPopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: 310, height: 58),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let effectView = NSVisualEffectView()
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.maskImage = Self.roundedMaskImage(cornerRadius: cornerRadius)

        let hudView = PreLockCountdownView(state: countdownState) { [weak self] in
            self?.cancelPreLockCountdown()
        }
        let hostingController = NSHostingController(rootView: hudView)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: effectView.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
        ])
        panel.contentView = effectView

        hostingController.view.layoutSubtreeIfNeeded()
        let fit = hostingController.view.fittingSize
        let width: CGFloat = 310
        let height = max(54, ceil(fit.height))
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let vf = screen?.visibleFrame {
            let x = round(vf.midX - width / 2)
            let y = round(vf.midY - height / 2)
            panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        } else {
            panel.setContentSize(NSSize(width: width, height: height))
            panel.center()
        }
        panel.invalidateShadow()
        panel.orderFrontRegardless()
        self.countdownPanel = panel

        // Any mouse movement (>8pt) or keypress cancels the imminent lock immediately.
        countdownInputMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self = self else { return }
            if event.type == .mouseMoved {
                let loc = NSEvent.mouseLocation
                let dist = hypot(loc.x - self.countdownInitialMouse.x, loc.y - self.countdownInitialMouse.y)
                guard dist >= 8 else { return }
            }
            DispatchQueue.main.async {
                self.cancelPreLockCountdown()
            }
        }

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.countdownState.remainingSeconds <= 1 {
                self.dismissPreLockCountdown()
                onComplete()
            } else {
                self.countdownState.remainingSeconds -= 1
            }
        }
        self.countdownTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func cancelPreLockCountdown() {
        let handler = countdownCancelHandler
        dismissPreLockCountdown()
        handler?()
    }

    func dismissPreLockCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        if let monitor = countdownInputMonitor {
            NSEvent.removeMonitor(monitor)
            countdownInputMonitor = nil
        }
        countdownCancelHandler = nil
        if let panel = countdownPanel {
            panel.orderOut(nil)
            countdownPanel = nil
        }
    }

    func showStatusToast(symbol: String, isGreen: Bool, title: String, subtitle: String?, duration: TimeInterval = 1.8) {
        dismissStatusToast()

        let cornerRadius: CGFloat = 14
        let panel = FloatingPopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 56),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let effectView = NSVisualEffectView()
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.maskImage = Self.roundedMaskImage(cornerRadius: cornerRadius)

        let toastView = StatusToastView(symbol: symbol, isGreen: isGreen, title: title, subtitle: subtitle)
        let hostingController = NSHostingController(rootView: toastView)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: effectView.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
        ])
        panel.contentView = effectView

        hostingController.view.layoutSubtreeIfNeeded()
        let fit = hostingController.view.fittingSize
        let width: CGFloat = 280
        let height = max(54, ceil(fit.height))
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let vf = screen?.visibleFrame {
            let x = round(vf.midX - width / 2)
            let y = round(vf.midY - height / 2)
            panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        } else {
            panel.setContentSize(NSSize(width: width, height: height))
            panel.center()
        }

        panel.alphaValue = 0
        panel.invalidateShadow()
        panel.orderFrontRegardless()
        self.toastPanel = panel

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 1
        }

        let work = DispatchWorkItem { [weak self, weak panel] in
            guard let self = self, let panel = panel, self.toastPanel === panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self, weak panel] in
                guard let self = self, let panel = panel, self.toastPanel === panel else { return }
                panel.orderOut(nil)
                self.toastPanel = nil
            })
        }
        toastDismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func dismissStatusToast() {
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        if let panel = toastPanel {
            panel.orderOut(nil)
            toastPanel = nil
        }
    }

    func handleStatusItemClick(button: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            closePopover()
            let menu = makeRightClickMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
            return
        }
        togglePopover(relativeTo: button, triggeredByHotKey: false)
    }

    func togglePopover(relativeTo button: NSStatusBarButton?, triggeredByHotKey: Bool = false) {
        if isDeviceListShown {
            closePopover()
        } else {
            openPopover(relativeTo: button, triggeredByHotKey: triggeredByHotKey)
        }
    }

    private func isStatusItemButtonVisible(_ button: NSStatusBarButton) -> Bool {
        guard let window = button.window,
              window.isVisible,
              window.alphaValue > 0.01 else {
            return false
        }
        let frame = window.frame
        guard frame.width > 1, frame.height > 1 else { return false }

        // Ensure the status item window sits within an active screen's menu bar band.
        guard let screen = NSScreen.screens.first(where: { screen in
            frame.midX >= screen.frame.minX &&
            frame.midX <= screen.frame.maxX &&
            frame.minY >= screen.frame.maxY - 60 &&
            frame.minY < screen.frame.maxY &&
            frame.maxY <= screen.frame.maxY + 4
        }) else {
            return false
        }

        // On notched displays, status items reside in auxiliaryTopRightArea. Menu bar managers
        // (Ice, Bartender, Hidden Bar) collapse icons by shifting them off-screen or left of the
        // notch; anchoring NSPopover there would render it invisible.
        if screen.safeAreaInsets.top > 0, let rightArea = screen.auxiliaryTopRightArea {
            if !rightArea.intersects(frame) || frame.midX < rightArea.minX {
                return false
            }
        }
        return true
    }

    func openPopover(relativeTo button: NSStatusBarButton?, triggeredByHotKey: Bool = false) {
        store.showDetails = triggeredByHotKey ? false : NSEvent.modifierFlags.contains(.option)
        store.refreshPermissionsNow()
        store.refreshNow()
        appDelegate?.ble.startScanning()
        store.isScanning = true
        deviceListOpenedAt = ProcessInfo.processInfo.systemUptime

        let canAnchorToButton: Bool
        if let button = button {
            canAnchorToButton = !triggeredByHotKey || isStatusItemButtonVisible(button)
        } else {
            canAnchorToButton = false
        }

        if canAnchorToButton, let button = button {
            if floatingPanel?.isVisible == true {
                floatingPanel?.orderOut(nil)
            }
            if let contentView = popover.contentViewController?.view {
                contentView.layoutSubtreeIfNeeded()
                let size = contentView.fittingSize
                if size.width > 0 && size.height > 0 {
                    popover.contentSize = NSSize(width: 360, height: size.height)
                }
            }
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
            NSLog("[BLEUnlock][UI] Opened popover anchored to status item (hotkey=%d)", triggeredByHotKey ? 1 : 0)
        } else {
            if popover.isShown {
                popover.performClose(nil)
            }
            let frameDesc = button?.window.map { NSStringFromRect($0.frame) } ?? "nil"
            NSLog("[BLEUnlock][UI] Status item hidden/off-screen (frame=%@), opening floating panel", frameDesc)
            openFloatingPanel()
        }

        installDeviceListMonitors(statusButton: button, triggeredByHotKey: triggeredByHotKey)
    }

    private static func roundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 2
        let size = NSSize(width: edge, height: edge)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(
            top: cornerRadius,
            left: cornerRadius,
            bottom: cornerRadius,
            right: cornerRadius
        )
        image.resizingMode = .stretch
        return image
    }

    private func ensureFloatingPanel() -> FloatingPopoverPanel {
        if let panel = floatingPanel {
            return panel
        }
        let cornerRadius: CGFloat = 14
        let panel = FloatingPopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let effectView = NSVisualEffectView()
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        // Use a 9-slice maskImage so WindowServer clips both the frosted-glass backdrop
        // and the window drop shadow strictly to the rounded rectangle (no outer square frame).
        effectView.maskImage = Self.roundedMaskImage(cornerRadius: cornerRadius)

        let borderedRoot = AnyView(
            makePopoverRootView()
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
        )
        let hostingController = NSHostingController(rootView: borderedRoot)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: effectView.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
        ])

        panel.contentView = effectView
        self.floatingHostingController = hostingController
        self.floatingPanel = panel
        return panel
    }

    private func positionFloatingPanel(_ panel: NSPanel, preserveTop: Bool = false) {
        guard let hostingView = floatingHostingController?.view else { return }
        hostingView.layoutSubtreeIfNeeded()
        let fit = hostingView.fittingSize
        let width: CGFloat = 360
        let height = max(200, ceil(fit.height))

        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else {
            panel.setContentSize(NSSize(width: width, height: height))
            panel.center()
            panel.invalidateShadow()
            return
        }

        let x: CGFloat
        let topY: CGFloat
        if preserveTop && panel.isVisible {
            x = panel.frame.origin.x
            topY = panel.frame.maxY
        } else {
            x = round(visibleFrame.midX - width / 2)
            topY = visibleFrame.maxY - 10
        }
        let clampedY = max(visibleFrame.minY + 12, round(topY - height))
        panel.setFrame(NSRect(x: x, y: clampedY, width: width, height: height), display: true)
        panel.invalidateShadow()
    }

    private func openFloatingPanel() {
        let panel = ensureFloatingPanel()
        positionFloatingPanel(panel, preserveTop: false)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self = self, let panel = panel, panel.isVisible else { return }
            self.positionFloatingPanel(panel, preserveTop: true)
        }
    }

    private func installDeviceListMonitors(statusButton: NSStatusBarButton?, triggeredByHotKey: Bool = false) {
        removeDeviceListMonitors()

        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self = self, self.isDeviceListShown else { return event }
            if triggeredByHotKey && ProcessInfo.processInfo.systemUptime - self.deviceListOpenedAt < 0.35 {
                return event
            }
            let optionDown = event.modifierFlags.contains(.option)
            if self.store.showDetails != optionDown {
                self.store.showDetails = optionDown
            }
            return event
        }

        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.isDeviceListShown else { return event }
            if Int(event.keyCode) == kVK_Escape {
                self.closePopover()
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command {
                if event.charactersIgnoringModifiers == "," {
                    self.closePopover()
                    self.openSettings(tab: .proximity)
                    return nil
                }
                if event.charactersIgnoringModifiers?.lowercased() == "q" {
                    NSApplication.shared.terminate(nil)
                    return nil
                }
            }
            return event
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            guard let self = self, self.isDeviceListShown else { return }
            self.closePopover()
        }

        weak var weakStatusButton = statusButton
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self, self.isDeviceListShown else { return event }
            let popoverWindow = self.popover.contentViewController?.view.window
            let statusWindow = weakStatusButton?.window
            if let eventWindow = event.window,
               eventWindow != popoverWindow,
               eventWindow != self.floatingPanel,
               eventWindow != statusWindow {
                self.closePopover()
            }
            return event
        }

        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, self.isDeviceListShown else { return }
            // Ignore transient resign notifications during initial global hotkey activation.
            if ProcessInfo.processInfo.systemUptime - self.deviceListOpenedAt < 0.3 {
                return
            }
            self.closePopover()
        }
    }

    private func removeDeviceListMonitors() {
        if let monitor = flagsMonitor {
            NSEvent.removeMonitor(monitor)
            flagsMonitor = nil
        }
        if let km = keyDownMonitor {
            NSEvent.removeMonitor(km)
            keyDownMonitor = nil
        }
        if let gcm = globalClickMonitor {
            NSEvent.removeMonitor(gcm)
            globalClickMonitor = nil
        }
        if let lcm = localClickMonitor {
            NSEvent.removeMonitor(lcm)
            localClickMonitor = nil
        }
        if let obs = resignActiveObserver {
            NotificationCenter.default.removeObserver(obs)
            resignActiveObserver = nil
        }
    }

    private func finishClosingDeviceList() {
        removeDeviceListMonitors()
        store.showDetails = false
        store.isScanning = false
        appDelegate?.ble.stopScanning()
    }

    func closePopover() {
        var closedAny = false
        if popover.isShown {
            popover.performClose(nil)
            closedAny = true
        }
        if let panel = floatingPanel, panel.isVisible {
            panel.orderOut(nil)
            closedAny = true
        }
        if closedAny {
            finishClosingDeviceList()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if floatingPanel?.isVisible != true {
            finishClosingDeviceList()
        }
    }

    func startRecordingShortcut(_ action: HotKeyAction) {
        cancelRecordingShortcut()
        store.recordingAction = action
        store.setHotKeysSuspended(true)

        shortcutRecordMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, let targetAction = self.store.recordingAction else { return event }
            let keyCode = UInt32(event.keyCode)
            if KeyCombo.isModifierOnlyKey(keyCode) {
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let carbonMods = KeyCombo.carbonModifiers(from: flags)

            // Escape cancels recording
            if Int(keyCode) == kVK_Escape && carbonMods == 0 {
                self.cancelRecordingShortcut()
                return nil
            }
            // Unmodified Delete / ForwardDelete clears existing shortcut
            if (Int(keyCode) == kVK_Delete || Int(keyCode) == kVK_ForwardDelete) && carbonMods == 0 {
                self.store.setShortcut(nil, for: targetAction)
                self.cancelRecordingShortcut()
                return nil
            }
            // Require at least one modifier key (or a Function key F1-F20)
            guard carbonMods != 0 || KeyCombo.isFunctionKey(keyCode) else {
                NSSound.beep()
                return nil
            }
            // Disallow Shift-only with normal typing keys to avoid breaking normal typing
            if carbonMods == UInt32(shiftKey) && !KeyCombo.isFunctionKey(keyCode) {
                NSSound.beep()
                return nil
            }

            let combo = KeyCombo(keyCode: keyCode, modifiers: carbonMods)
            self.store.setShortcut(combo, for: targetAction)
            self.cancelRecordingShortcut()
            return nil
        }
    }

    func cancelRecordingShortcut() {
        if let monitor = shortcutRecordMonitor {
            NSEvent.removeMonitor(monitor)
            shortcutRecordMonitor = nil
        }
        if store.recordingAction != nil {
            store.recordingAction = nil
        }
        store.setHotKeysSuspended(false)
        store.refreshNow()
    }

    private func centerWindowOnActiveScreen(_ window: NSWindow) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else {
            window.center()
            return
        }
        let frame = window.frame
        let x = round(visibleFrame.midX - frame.width / 2)
        let y = round(visibleFrame.midY - frame.height / 2)
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func openSettings(tab: SettingsTab = .proximity) {
        cancelRecordingShortcut()
        store.selectedTab = tab
        store.refreshPermissionsNow()
        store.refreshNow()

        if let window = settingsWindow {
            let wasVisible = window.isVisible
            NSApp.activate(ignoringOtherApps: true)
            if !wasVisible {
                if let contentView = window.contentView {
                    contentView.layoutSubtreeIfNeeded()
                    let fit = contentView.fittingSize
                    if fit.height > 0 {
                        window.setContentSize(NSSize(width: 460, height: fit.height))
                    }
                }
                centerWindowOnActiveScreen(window)
            }
            window.makeKeyAndOrderFront(nil)
            if !wasVisible {
                DispatchQueue.main.async { [weak self, weak window] in
                    guard let self = self, let window = window else { return }
                    self.centerWindowOnActiveScreen(window)
                }
            }
            return
        }

        let settingsView = BLEUnlockSettingsView(
            store: store,
            onOpenPassword: { [weak self] in
                self?.appDelegate?.askPassword()
                self?.store.refreshNow()
            },
            onClearPassword: { [weak self] in
                self?.appDelegate?.deleteStoredPassword()
                self?.store.refreshNow()
            },
            onCheckUpdates: { [weak self] in
                self?.appDelegate?.checkForUpdates()
            },
            onOpenAbout: { [weak self] in
                self?.appDelegate?.showAboutBox()
            },
            onOpenLogs: { [weak self] in
                self?.openDiagnosticLogs()
            },
            onOpenQuickActions: { [weak self] in
                self?.openQuickActionsDialog()
            },
            onStartRecordingShortcut: { [weak self] action in
                self?.startRecordingShortcut(action)
            },
            onCancelRecordingShortcut: { [weak self] in
                self?.cancelRecordingShortcut()
            }
        )

        let controller = NSHostingController(rootView: settingsView)
        if #available(macOS 13.0, *) {
            controller.sizingOptions = [.preferredContentSize]
        }
        let window = NSWindow(contentViewController: controller)
        window.title = "BLEUnlock"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        if fit.width > 0 && fit.height > 0 {
            window.setContentSize(NSSize(width: 460, height: fit.height))
        }
        centerWindowOnActiveScreen(window)
        self.settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self = self, let window = window else { return }
            self.centerWindowOnActiveScreen(window)
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let closingWindow = notification.object as? NSWindow {
            if closingWindow === logWindow {
                logStore?.stopLiveUpdates()
            } else if closingWindow === passwordWindow {
                passwordWindow = nil
            } else if closingWindow === calibrationWindow {
                calibrationWindow = nil
            } else if closingWindow === quickActionsWindow {
                quickActionsWindow = nil
            } else if closingWindow === aboutWindow {
                aboutWindow = nil
            } else if closingWindow === settingsWindow {
                cancelRecordingShortcut()
            }
        }
        appDelegate?.applyDockIconVisibility()
    }

    func notifyDataChanged() {
        guard isUIVisible else { return }
        store.scheduleRefresh()
        if let panel = floatingPanel, panel.isVisible {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self, weak panel] in
                guard let self = self, let panel = panel, panel.isVisible else { return }
                self.positionFloatingPanel(panel, preserveTop: true)
            }
        }
    }
}
