import Cocoa
import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

final class PreLockCountdownState: ObservableObject {
    @Published var remainingSeconds: Int = 3
    @Published var snoozeSeconds: Int = 60
}

// MARK: - Popover & Settings Window Controller

final class FloatingPopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class ModernUIController: NSObject, NSPopoverDelegate, NSWindowDelegate {
    weak var appDelegate: AppDelegate?
    let store: BLEUnlockUIStore
    let popover = NSPopover()
    private var floatingPanel: FloatingPopoverPanel?
    private var floatingHostingController: NSHostingController<AnyView>?
    private var floatingRepositionWorkItem: DispatchWorkItem?
    private var settingsWindow: NSWindow?
    private var logWindow: NSWindow?
    private var logStore: DiagnosticLogStore?
    private var calibrationWindow: NSWindow?
    private var passwordWindow: NSWindow?
    private var quickActionsWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var updateWindow: NSWindow?
    private var updateStore: UpdateInstallerStore?
    private var scheduleWindow: NSWindow?
    private var assertionWhitelistWindow: NSWindow?
    private var mediaAppsWindow: NSWindow?
    private var trustedAudioWindow: NSWindow?
    private var webDAVWindow: NSWindow?
    private var scriptsManagerWindow: NSWindow?
    private var notificationsManagerWindow: NSWindow?
    private var factoryResetWindow: NSWindow?
    private var wifiProfilesWindow: NSWindow?
    private var backupDiffWindow: NSWindow?
    private var urlSchemeGuideWindow: NSWindow?
    private var activityHistoryWindow: NSWindow?
    private var briefCenterWindow: NSWindow?
    private var weeklyReportWindow: NSWindow?
    private var briefPanel: NSPanel?
    private var briefPanelID: UUID?
    private var reviewingBriefID: UUID?
    private var briefDismissTimer: Timer?
    private var distanceCalibrationWindow: NSWindow?
    private var intruderSnapshotsWindow: NSWindow?
    private var rssiChartWindow: NSWindow?
    private var rssiChartStore: RSSIChartDetailStore?
    var countdownPanel: FloatingPopoverPanel?
    var countdownState = PreLockCountdownState()
    var countdownTimer: Timer?
    var countdownActivityPollTimer: Timer?
    var countdownInputMonitor: Any?
    var countdownLocalInputMonitor: Any?
    var countdownCancelHandler: (() -> Void)?
    var countdownInitialMouse: NSPoint = .zero
    var countdownStartedAt: TimeInterval = 0
    var toastPanel: FloatingPopoverPanel?
    var toastDismissWorkItem: DispatchWorkItem?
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
            || (scheduleWindow?.isVisible == true)
            || (assertionWhitelistWindow?.isVisible == true)
            || (mediaAppsWindow?.isVisible == true)
            || (trustedAudioWindow?.isVisible == true)
            || (scriptsManagerWindow?.isVisible == true)
            || (notificationsManagerWindow?.isVisible == true)
            || (webDAVWindow?.isVisible == true)
            || (rssiChartWindow?.isVisible == true)
            || (factoryResetWindow?.isVisible == true)
            || (wifiProfilesWindow?.isVisible == true)
            || (backupDiffWindow?.isVisible == true)
            || (urlSchemeGuideWindow?.isVisible == true)
            || (activityHistoryWindow?.isVisible == true)
            || (briefCenterWindow?.isVisible == true)
            || (weeklyReportWindow?.isVisible == true)
            || (distanceCalibrationWindow?.isVisible == true)
            || (intruderSnapshotsWindow?.isVisible == true)
            || (onboardingWindow?.isVisible == true)
            || (aboutWindow?.isVisible == true)
            || (updateWindow?.isVisible == true)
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
            onOpenCalibration: { [weak self] in self?.openCalibrationWizardDialog() },
            onEditDevice: { [weak self] row in self?.openDeviceCalibration(for: row) },
            onShowPauseMenu: { [weak self] in self?.showPauseContextMenu() },
            onQuit: { NSApplication.shared.terminate(nil) }
        )
    }

    private func makeMenuItem(
        title: String,
        action: Selector? = nil,
        keyEquivalent: String = "",
        symbolName: String? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        if action != nil {
            item.target = self
        }
        if let symbolName, let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            image.size = NSSize(width: 15, height: 15)
            item.image = image
        }
        return item
    }

    private func makeDisabledMenuItem(title: String, symbolName: String? = nil) -> NSMenuItem {
        let item = makeMenuItem(title: title, symbolName: symbolName)
        item.isEnabled = false
        return item
    }

    /// Within a menu group, order commands from shortest to longest title so
    /// each block reads as a tidy staircase; ties keep their declared order.
    private func sortedMenuItemsByTitle(_ items: [NSMenuItem]) -> [NSMenuItem] {
        items.enumerated().sorted { lhs, rhs in
            let leftLength = lhs.element.title.count
            let rightLength = rhs.element.title.count
            if leftLength != rightLength {
                return leftLength < rightLength
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private func menuCountTitle(_ title: String, count: Int) -> String {
        String(format: t("ui_menu_count_format"), title, count)
    }

    /// Compact one-line status for the right-click menu. The full sentence is
    /// still available in the popover and in the item's tooltip.
    private func compactMenuStatusTitle() -> String {
        let total = store.monitoredDevices.count
        guard total > 0 else { return t("device_not_set") }
        let detected = store.monitoredDevices.filter { $0.rssi != nil }.count
        if let rssi = store.strongestRSSI {
            return String(format: t("ui_menu_status_detected"), detected, total, rssi)
        }
        return String(format: t("ui_menu_status_not_detected"), 0, total)
    }

    /// Truncate long dynamic menu titles so one long process, app or device name
    /// cannot stretch the whole menu. Callers keep the full text in `toolTip`.
    private func cappedMenuTitle(_ title: String, maxWidth: CGFloat = 140) -> String {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.menuFont(ofSize: 0)]
        guard (title as NSString).size(withAttributes: attributes).width > maxWidth else { return title }
        let ellipsis = "…"
        let chars = Array(title)
        var lo = 0
        var hi = chars.count
        var best = ellipsis
        while lo <= hi {
            let mid = (lo + hi) / 2
            let candidate = String(chars.prefix(mid)) + ellipsis
            if (candidate as NSString).size(withAttributes: attributes).width <= maxWidth {
                best = candidate
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return best
    }

    private func makeDeviceMenuItem(for row: UIDeviceRow, checked: Bool) -> NSMenuItem {
        let signal = row.rssi.map { "\($0) dBm" } ?? t("not_detected")
        let modelTag = DeviceModelFormatter.compactModelLabel(model: row.modelSubtitle, deviceName: row.title)
        let label = modelTag.map { "\(row.title) (\($0))" } ?? row.title
        let fullTitle = "\(label) · \(signal)"
        let item = makeMenuItem(
            title: cappedMenuTitle(fullTitle, maxWidth: 230),
            action: #selector(handleToggleMonitoredDevice(_:)),
            symbolName: row.symbolName
        )
        item.representedObject = row.id
        item.state = checked ? .on : .off
        item.toolTip = row.detailSubtitle
        return item
    }

    private func pauseMenuTitle() -> String {
        guard store.autoLockPaused else {
            return t("ui_pause_autolock_menu")
        }
        let suffix = store.remainingPauseMinutes.map {
            String(format: t("ui_pause_duration_mins"), $0)
        } ?? t("ui_pause_indefinite_short")
        return String(format: t("ui_pause_title_format"), t("ui_pause_banner_title"), suffix)
    }

    private func makePauseMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if store.autoLockPaused {
            menu.addItem(makeMenuItem(
                title: t("ui_resume_autolock"),
                action: #selector(handleResumeAutoLock),
                symbolName: "play.circle.fill"
            ))
            menu.addItem(.separator())
        }

        menu.addItem(makeMenuItem(
            title: t("ui_pause_15m"),
            action: #selector(handlePause15m),
            symbolName: "15.circle"
        ))
        menu.addItem(makeMenuItem(
            title: t("ui_pause_30m"),
            action: #selector(handlePause30m),
            symbolName: "30.circle"
        ))
        menu.addItem(makeMenuItem(
            title: t("ui_pause_1h"),
            action: #selector(handlePause1h),
            symbolName: "clock"
        ))
        menu.addItem(makeMenuItem(
            title: t("ui_pause_indefinite"),
            action: #selector(handlePauseIndefinite),
            symbolName: "infinity"
        ))
        return menu
    }

    private func showPauseContextMenu() {
        appDelegate?.syncAutoLockPauseExpiration()
        store.refreshNow()
        let menu = makePauseMenu()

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
        store.refreshPermissionsNow()
        store.refreshNow()

        let menu = NSMenu(title: "BLEUnlock")
        menu.autoenablesItems = false

        // ── 1. Status header and alerts ─────────────────────────────────
        let statusTitle = compactMenuStatusTitle()
        let statusItem = makeDisabledMenuItem(
            title: cappedMenuTitle(statusTitle),
            symbolName: store.isConnected ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right"
        )
        var statusHelp = store.summaryText
        if store.isScanning {
            statusHelp += " · " + t("scanning")
        }
        statusItem.toolTip = statusHelp
        menu.addItem(statusItem)

        var alertItems: [NSMenuItem] = []
        if let blocker = store.activeLockBlockerHint, !blocker.isEmpty {
            let item = makeDisabledMenuItem(
                title: cappedMenuTitle(store.activeLockBlockerMenuHint ?? blocker),
                symbolName: "hand.raised.fill"
            )
            item.toolTip = blocker
            alertItems.append(item)
        }
        if store.hasMissingPermissions {
            let permissionTitle = "\(t("ui_permission_banner_missing")) · \(store.missingPermissionsSummary)"
            let item = makeMenuItem(
                title: cappedMenuTitle(permissionTitle),
                action: #selector(handleOpenPermissions),
                symbolName: "exclamationmark.triangle.fill"
            )
            item.toolTip = permissionTitle
            alertItems.append(item)
        }
        for item in sortedMenuItemsByTitle(alertItems) {
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        // ── 2. Quick actions ────────────────────────────────────────────
        let pauseItem = makeMenuItem(
            title: pauseMenuTitle(),
            symbolName: store.autoLockPaused ? "play.circle.fill" : "pause.circle"
        )
        pauseItem.submenu = makePauseMenu()

        let passiveMode = makeMenuItem(
            title: t("passive_mode"),
            action: #selector(handleTogglePassiveMode),
            symbolName: store.passiveMode ? "eye.fill" : "eye.slash"
        )
        passiveMode.state = store.passiveMode ? .on : .off

        let quickActionItems = [
            makeMenuItem(
                title: t("lock_now"),
                action: #selector(handleLockNow),
                symbolName: "lock.fill"
            ),
            pauseItem,
            passiveMode
        ]
        for item in sortedMenuItemsByTitle(quickActionItems) {
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        // ── 3. Devices and tools ────────────────────────────────────────
        let deviceItem = makeMenuItem(
            title: menuCountTitle(t("ui_menu_devices"), count: store.monitoredDevices.count),
            symbolName: "dot.radiowaves.left.and.right"
        )
        deviceItem.submenu = makeDeviceMenu()

        let toolsItem = makeMenuItem(
            title: t("ui_menu_tools"),
            symbolName: "wrench.and.screwdriver"
        )
        toolsItem.submenu = makeToolsMenu()

        let deviceToolItems = [
            deviceItem,
            makeMenuItem(
                title: t("ui_menu_open_device_list"),
                action: #selector(handleOpenDeviceList),
                symbolName: "list.bullet"
            ),
            toolsItem
        ]
        for item in sortedMenuItemsByTitle(deviceToolItems) {
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        // ── 4. Application commands ─────────────────────────────────────
        let appCommandItems = [
            makeMenuItem(
                title: t("ui_preferences"),
                action: #selector(handleOpenSettings),
                keyEquivalent: ",",
                symbolName: "gearshape"
            ),
            makeMenuItem(
                title: t("about"),
                action: #selector(handleOpenAbout),
                symbolName: "info.circle"
            ),
            makeMenuItem(
                title: t("quit"),
                action: #selector(handleQuit),
                keyEquivalent: "q",
                symbolName: "power"
            )
        ]
        for item in sortedMenuItemsByTitle(appCommandItems) {
            menu.addItem(item)
        }

        // Four fixed groups separated by dividers; within each group the items
        // are sorted from shortest to longest title.
        return menu
    }

    private func makeDeviceMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        // Actions first (Bluetooth settings / scan now), then the device groups.
        let settingsItems = [makeMenuItem(
            title: t("ui_menu_scan_now"),
            action: #selector(handleRefreshDevices),
            symbolName: "arrow.clockwise"
        ), makeMenuItem(
            title: t("ui_bluetooth_settings"),
            action: #selector(handleOpenBluetoothSettings),
            symbolName: "gearshape"
        )]
        for item in sortedMenuItemsByTitle(settingsItems) {
            menu.addItem(item)
        }
        menu.addItem(.separator())

        menu.addItem(makeDisabledMenuItem(
            title: menuCountTitle(t("ui_monitored_devices"), count: store.monitoredDevices.count),
            symbolName: "checkmark.circle"
        ))
        if store.monitoredDevices.isEmpty {
            menu.addItem(makeDisabledMenuItem(title: t("device_not_set")))
        } else {
            let items = store.monitoredDevices.map { makeDeviceMenuItem(for: $0, checked: true) }
            for item in sortedMenuItemsByTitle(items) {
                menu.addItem(item)
            }
        }

        if !store.recentDevices.isEmpty {
            menu.addItem(.separator())
            menu.addItem(makeDisabledMenuItem(
                title: menuCountTitle(t("ui_recent_devices"), count: store.recentDevices.count),
                symbolName: "clock.arrow.circlepath"
            ))
            for item in store.recentDevices.map({ makeDeviceMenuItem(for: $0, checked: false) }) {
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        menu.addItem(makeDisabledMenuItem(
            title: menuCountTitle(t("ui_nearby_devices"), count: store.nearbyDevices.count),
            symbolName: "dot.radiowaves.left.and.right"
        ))
        if store.nearbyDevices.isEmpty {
            menu.addItem(makeDisabledMenuItem(title: store.isScanning ? t("scanning") : t("ui_menu_no_nearby")))
        } else {
            let items = store.nearbyDevices.map { makeDeviceMenuItem(for: $0, checked: false) }
            for item in sortedMenuItemsByTitle(items) {
                menu.addItem(item)
            }
        }
        return menu
    }

    private func makeToolsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let items = [
            makeMenuItem(
                title: t("ui_calib_wizard_title"),
                action: #selector(handleOpenCalibration),
                symbolName: "scope"
            ),
            makeMenuItem(
                title: t("ui_brief_title"),
                action: #selector(handleOpenBriefs),
                symbolName: "hand.wave"
            ),
            makeMenuItem(
                title: t("ui_weekly_title"),
                action: #selector(handleOpenWeeklyReport),
                symbolName: "chart.bar.doc.horizontal"
            ),
            makeMenuItem(
                title: t("ui_activity_history_section"),
                action: #selector(handleOpenActivityHistory),
                symbolName: "clock.arrow.circlepath"
            ),
            makeMenuItem(
                title: t("ui_view_logs"),
                action: #selector(handleOpenLogs),
                symbolName: "doc.text.magnifyingglass"
            )
        ]
        for item in sortedMenuItemsByTitle(items) {
            menu.addItem(item)
        }
        if store.hasMissingPermissions {
            menu.addItem(NSMenuItem.separator())
            menu.addItem(makeMenuItem(
                title: t("ui_permission_recheck"),
                action: #selector(handleRecheckPermissions),
                symbolName: "checkmark.shield"
            ))
        }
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

    @objc private func handleOpenBriefs() {
        openBriefCenter()
    }

    @objc private func handleOpenWeeklyReport() {
        openWeeklyReportCenter()
    }

    @objc private func handleToggleMonitoredDevice(_ sender: NSMenuItem) {
        guard let uuid = sender.representedObject as? UUID else { return }
        store.toggleDevice(uuid)
    }

    @objc private func handleRefreshDevices() {
        appDelegate?.handleGlobalHotKey(.rescanDevices)
        store.refreshNow()
    }

    @objc private func handleTogglePassiveMode() {
        appDelegate?.handleGlobalHotKey(.togglePassiveMode)
        store.refreshNow()
    }

    @objc private func handleOpenDeviceList() {
        openPopover(relativeTo: nil, triggeredByHotKey: false)
    }

    @objc private func handleOpenBluetoothSettings() {
        appDelegate?.openBluetoothSettings()
    }

    @objc private func handleOpenPermissions() {
        openSettings(tab: .general)
    }

    @objc private func handleRecheckPermissions() {
        store.recheckPermissions()
        store.refreshNow()
    }

    @objc private func handleOpenActivityHistory() {
        openActivityHistoryDialog()
    }

    @objc private func handleOpenCalibration() {
        openCalibrationWizardDialog()
    }

    @objc private func handleOpenAbout() {
        appDelegate?.showAboutBox()
    }

    @objc private func handleQuit() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: - Unified Hosted Window Presentation

    private enum HostedWindowSizing {
        case fixed(width: CGFloat, height: CGFloat, minSize: NSSize? = nil)
        case fitWidth(CGFloat, maxHeight: CGFloat? = nil)
        case naturalFit
    }

    private enum HostedWindowPlacement {
        case activeScreen
        case relativeTo(NSWindow?)
    }

    /// Menu-bar applications use the accessory activation policy by default. On recent
    /// macOS versions, NSApp.activate alone can leave a newly-created window behind the
    /// currently active application. Activate the running instance without pulling
    /// unrelated background windows forward, then order the target window explicitly.
    private func activateApplicationForUI() {
        NSApp.activate(ignoringOtherApps: true)
    }

    private func presentHostedWindow<Content: View>(
        storage: ReferenceWritableKeyPath<ModernUIController, NSWindow?>,
        title: String,
        styleMask: NSWindow.StyleMask = [.titled, .closable],
        transparentTitlebar: Bool = false,
        moveToActiveSpace: Bool = true,
        sizing: HostedWindowSizing,
        placement: HostedWindowPlacement = .activeScreen,
        recreateIfExisting: Bool = false,
        onReuse: ((NSWindow) -> Void)? = nil,
        makeView: () -> Content
    ) {
        if !recreateIfExisting, let existing = self[keyPath: storage] {
            onReuse?(existing)
            activateApplicationForUI()
            if !existing.isVisible {
                switch placement {
                case .activeScreen: centerWindowOnActiveScreen(existing)
                case .relativeTo(let anchor): centerWindow(existing, relativeTo: anchor)
                }
            }
            existing.orderFrontRegardless()
            existing.makeKeyAndOrderFront(nil)
            return
        }
        if recreateIfExisting {
            self[keyPath: storage]?.close()
            self[keyPath: storage] = nil
        }

        let controller = NSHostingController(rootView: makeView())
        let window = NSWindow(contentViewController: controller)
        window.title = title
        if transparentTitlebar {
            window.styleMask = styleMask.union(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
        } else {
            window.styleMask = styleMask
        }
        if moveToActiveSpace {
            window.collectionBehavior.insert(.moveToActiveSpace)
        }
        window.isReleasedWhenClosed = false
        window.delegate = self

        switch sizing {
        case .fixed(let width, let height, let minSize):
            if let minSize { window.minSize = minSize }
            window.setContentSize(NSSize(width: width, height: height))
        case .fitWidth(let width, let maxHeight):
            controller.view.layoutSubtreeIfNeeded()
            let fit = controller.view.fittingSize
            if fit.width > 0 && fit.height > 0 {
                let targetHeight = maxHeight.map { min($0, fit.height) } ?? fit.height
                window.setContentSize(NSSize(width: width, height: targetHeight))
            }
        case .naturalFit:
            break
        }

        self[keyPath: storage] = window
        switch placement {
        case .activeScreen: centerWindowOnActiveScreen(window)
        case .relativeTo(let anchor): centerWindow(window, relativeTo: anchor)
        }
        activateApplicationForUI()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }

    func openDiagnosticLogs() {
        presentHostedWindow(
            storage: \.logWindow,
            title: t("ui_view_logs"),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            sizing: .fixed(width: 620, height: 500),
            onReuse: { [weak self] _ in
                self?.logStore?.startLiveUpdates()
            },
            makeView: {
                let store = DiagnosticLogStore(appDelegate: appDelegate)
                store.startLiveUpdates()
                self.logStore = store
                return DiagnosticLogView(logStore: store) { [weak self] uuid in
                    self?.openRSSIChartWindow(for: uuid)
                }
            }
        )
    }

    func openAboutDialog() {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let versionText = build.isEmpty ? "v\(short)" : "v\(short) (\(build))"
        presentHostedWindow(
            storage: \.aboutWindow,
            title: t("about"),
            transparentTitlebar: true,
            moveToActiveSpace: false,
            sizing: .fitWidth(320),
            makeView: {
                AboutView(
                    store: store,
                    versionString: versionText,
                    onCheckUpdates: { [weak self] completion in
                        guard let self = self, let delegate = self.appDelegate else {
                            completion(nil)
                            return
                        }
                        delegate.performCheckForUpdates(
                            presentingWindow: self.aboutWindow,
                            suppressUpToDateModal: true,
                            completion: { result in
                                completion(result)
                            }
                        )
                    },
                    onClose: { [weak self] in
                        self?.aboutWindow?.close()
                        self?.aboutWindow = nil
                    }
                )
            }
        )
    }

    func openOnboardingWizard() {
        presentHostedWindow(
            storage: \.onboardingWindow,
            title: t("ui_onboarding_title"),
            transparentTitlebar: true,
            sizing: .fitWidth(460),
            makeView: {
                appDelegate?.ble.startScanning()
                return OnboardingWizardView(
                    store: store,
                    onOpenPassword: { [weak self] in
                        self?.openPasswordDialog()
                    },
                    onOpenCalibration: { [weak self] in
                        self?.openCalibrationWizardDialog()
                    },
                    onComplete: { [weak self] in
                        self?.appDelegate?.prefs.set(true, forKey: hasCompletedOnboardingKey)
                        self?.onboardingWindow?.close()
                    }
                )
            }
        )
    }

    func openUpdateInstallerDialog(package: UpdatePackage) {
        presentHostedWindow(
            storage: \.updateWindow,
            title: t("update_available_title"),
            transparentTitlebar: true,
            moveToActiveSpace: false,
            sizing: .fitWidth(400),
            onReuse: { [weak self] _ in
                if let existingStore = self?.updateStore, existingStore.canReplacePackage {
                    existingStore.updatePackage(package)
                }
            },
            makeView: {
                let currentShort = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                let currentVersion = currentShort.isEmpty ? "" : "v\(currentShort)"
                let installerStore = UpdateInstallerStore(
                    currentVersion: currentVersion,
                    package: package,
                    onReadyToTerminate: { [weak self] in
                        clearPendingUpdate()
                        self?.appDelegate?.notifyModernUI()
                        NSApp.terminate(nil)
                    }
                )
                self.updateStore = installerStore
                return UpdateInstallerView(
                    store: installerStore,
                    onLayoutChange: { [weak self] in
                        DispatchQueue.main.async {
                            guard let self = self,
                                  let win = self.updateWindow,
                                  let contentView = win.contentView else { return }
                            contentView.layoutSubtreeIfNeeded()
                            let fit = contentView.fittingSize
                            guard fit.height > 80 else { return }
                            let targetHeight = ceil(fit.height)
                            let currentFrame = win.frame
                            if abs(currentFrame.height - targetHeight) > 1 {
                                let newOriginY = currentFrame.origin.y + (currentFrame.height - targetHeight)
                                let newFrame = NSRect(x: currentFrame.origin.x, y: newOriginY, width: 400, height: targetHeight)
                                win.setFrame(newFrame, display: true, animate: true)
                            }
                        }
                    },
                    onClose: { [weak self] in
                        self?.updateWindow?.close()
                    }
                )
            }
        )
    }

    func openQuickActionsDialog() {
        presentHostedWindow(
            storage: \.quickActionsWindow,
            title: t("ui_quick_actions_section"),
            moveToActiveSpace: false,
            sizing: .fitWidth(386),
            makeView: {
                QuickActionsEditorView(store: store) { [weak self] in
                    self?.quickActionsWindow?.close()
                    self?.quickActionsWindow = nil
                }
            }
        )
    }

    func openPasswordDialog() {
        let alreadySet = appDelegate?.hasStoredPassword() ?? false
        presentHostedWindow(
            storage: \.passwordWindow,
            title: t("ui_unlock_password"),
            moveToActiveSpace: false,
            sizing: .fitWidth(376),
            recreateIfExisting: true,
            makeView: {
                PasswordEditorView(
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
            }
        )
    }

    func openScheduleDialog() {
        presentHostedWindow(
            storage: \.scheduleWindow,
            title: t("ui_schedule_row_title"),
            moveToActiveSpace: false,
            sizing: .fitWidth(360),
            recreateIfExisting: true,
            makeView: {
                ScheduleEditorView(store: store) { [weak self] in
                    self?.scheduleWindow?.close()
                    self?.scheduleWindow = nil
                }
            }
        )
    }

    func openAssertionWhitelistDialog() {
        let activeProc = appDelegate?.activeDisplaySleepAssertion()?.processName
        presentHostedWindow(
            storage: \.assertionWhitelistWindow,
            title: t("ui_assertion_whitelist_title"),
            moveToActiveSpace: false,
            sizing: .fitWidth(430),
            recreateIfExisting: true,
            makeView: {
                AssertionWhitelistView(store: store, activeAssertionProcess: activeProc) { [weak self] in
                    self?.assertionWhitelistWindow?.close()
                    self?.assertionWhitelistWindow = nil
                }
            }
        )
    }

    func openMediaAppsDialog() {
        presentHostedWindow(
            storage: \.mediaAppsWindow,
            title: t("ui_media_apps_dialog_title"),
            moveToActiveSpace: false,
            sizing: .fitWidth(390),
            placement: .relativeTo(settingsWindow),
            recreateIfExisting: true,
            makeView: {
                MediaAppsPickerView(store: store) { [weak self] in
                    self?.mediaAppsWindow?.close()
                    self?.mediaAppsWindow = nil
                }
            }
        )
    }

    func openTrustedAudioDialog() {
        store.refreshConnectedAudioDevices()
        presentHostedWindow(
            storage: \.trustedAudioWindow,
            title: t("ui_trusted_audio_title"),
            moveToActiveSpace: false,
            sizing: .fitWidth(410),
            placement: .relativeTo(settingsWindow),
            recreateIfExisting: true,
            makeView: {
                TrustedAudioDevicesView(store: store) { [weak self] in
                    self?.trustedAudioWindow?.close()
                    self?.trustedAudioWindow = nil
                }
            }
        )
    }

    func openWebDAVDialog() {
        presentHostedWindow(
            storage: \.webDAVWindow,
            title: t("ui_backup_center_title"),
            sizing: .fixed(width: 480, height: 520),
            recreateIfExisting: true,
            makeView: {
                WebDAVBackupView(
                    store: store,
                    appDelegate: appDelegate,
                    onPreviewRestore: { [weak self] sourceLabel, diffs, confirmAction in
                        self?.openBackupDiffConfirmDialog(
                            sourceLabel: sourceLabel,
                            diffs: diffs,
                            anchor: self?.webDAVWindow,
                            onConfirm: confirmAction
                        )
                    },
                    onClose: { [weak self] in
                        self?.webDAVWindow?.close()
                        self?.webDAVWindow = nil
                    }
                )
            }
        )
    }

    func openBackupDiffConfirmDialog(
        sourceLabel: String,
        diffs: [BackupDiffItem],
        anchor: NSWindow? = nil,
        onConfirm: @escaping (Bool) -> Void
    ) {
        presentHostedWindow(
            storage: \.backupDiffWindow,
            title: t("ui_backup_diff_title"),
            sizing: .fitWidth(420, maxHeight: 440),
            placement: .relativeTo(anchor ?? settingsWindow),
            recreateIfExisting: true,
            makeView: {
                BackupDiffConfirmView(
                    sourceLabel: sourceLabel,
                    diffs: diffs,
                    onCancel: { [weak self] in
                        self?.backupDiffWindow?.close()
                        self?.backupDiffWindow = nil
                    },
                    onConfirm: { [weak self] keepLocalDevices in
                        self?.backupDiffWindow?.close()
                        self?.backupDiffWindow = nil
                        onConfirm(keepLocalDevices)
                    }
                )
            }
        )
    }

    func openWiFiProfilesDialog() {
        presentHostedWindow(
            storage: \.wifiProfilesWindow,
            title: t("ui_profiles_win_title"),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            sizing: .fixed(width: 560, height: 450, minSize: NSSize(width: 520, height: 400)),
            makeView: { WiFiProfilesManagerView(store: store) }
        )
    }

    func openURLSchemeGuideDialog() {
        presentHostedWindow(
            storage: \.urlSchemeGuideWindow,
            title: t("ui_url_scheme_row"),
            styleMask: [.titled, .closable, .resizable],
            sizing: .fixed(width: 540, height: 540, minSize: NSSize(width: 520, height: 460)),
            placement: .relativeTo(settingsWindow),
            makeView: { URLSchemeGuideView() }
        )
    }

    private func toggleManagedWindow(_ window: NSWindow?, open: () -> Void) {
        if let w = window, w.isVisible, !w.isMiniaturized, NSApp.isActive, w.isKeyWindow {
            w.close()
            return
        }
        open()
    }

    func toggleSettingsWindow(tab: SettingsTab = .proximity) {
        toggleManagedWindow(settingsWindow) {
            self.openSettings(tab: tab)
        }
    }

    func toggleDiagnosticLogsWindow() {
        toggleManagedWindow(logWindow) {
            self.openDiagnosticLogs()
        }
    }

    func toggleCustomScriptsWindow() {
        toggleManagedWindow(scriptsManagerWindow) {
            self.openCustomScriptsDialog()
        }
    }

    func toggleEventNotificationsWindow() {
        toggleManagedWindow(notificationsManagerWindow) {
            self.openEventNotificationsDialog()
        }
    }

    func toggleActivityHistoryWindow() {
        toggleManagedWindow(activityHistoryWindow) {
            self.openActivityHistoryDialog()
        }
    }

    func toggleReturnBriefsWindow() {
        toggleManagedWindow(briefCenterWindow) {
            self.openBriefCenter()
        }
    }

    func toggleWeeklyReportWindow() {
        toggleManagedWindow(weeklyReportWindow) {
            self.openWeeklyReportCenter()
        }
    }

    func toggleSignalChartWindow() {
        toggleManagedWindow(rssiChartWindow) {
            self.store.refreshNow()
            if let device = self.store.monitoredDevices.max(by: { ($0.rssi ?? -127) < ($1.rssi ?? -127) }) {
                self.openRSSIChartWindow(for: device.id)
            } else {
                self.showStatusToast(
                    symbol: "waveform.path.ecg",
                    isGreen: false,
                    title: t("ui_chart_window_title"),
                    subtitle: t("ui_calib_no_device")
                )
            }
        }
    }

    func toggleCalibrationWizardWindow() {
        toggleManagedWindow(distanceCalibrationWindow) {
            self.openCalibrationWizardDialog()
        }
    }

    func toggleWiFiProfilesWindow() {
        toggleManagedWindow(wifiProfilesWindow) {
            self.openWiFiProfilesDialog()
        }
    }

    func toggleWebDAVBackupWindow() {
        toggleManagedWindow(webDAVWindow) {
            self.openWebDAVDialog()
        }
    }

    func openActivityHistoryDialog() {
        presentHostedWindow(
            storage: \.activityHistoryWindow,
            title: t("ui_activity_history_section"),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            sizing: .fixed(width: 600, height: 470, minSize: NSSize(width: 540, height: 400)),
            makeView: { ActivityHistoryManagerView(store: store) }
        )
    }

    func openBriefCenter(id: UUID? = nil, options: Bool = false) {
        guard let app = appDelegate, app.canDisplayReturnBrief else { return }
        app.returnBriefs.prune()
        let review = reviewingBriefID
        reviewingBriefID = nil
        presentHostedWindow(
            storage: \.briefCenterWindow,
            title: t("ui_brief_title"),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            sizing: .fixed(width: 720, height: 540, minSize: NSSize(width: 680, height: 500)),
            recreateIfExisting: true,
            makeView: {
                ReturnBriefCenter(store: app.returnBriefs,
                                  configure: { [weak app] in app?.configureReturnBriefs($0) },
                                  acknowledge: { [weak app] in app?.acknowledgeBrief($0) },
                                  clear: { [weak app] in app?.resetReturnBriefs() },
                                  test: { [weak self] alert in self?.showReturnBriefTest(alert: alert) },
                                  selectedID: id, showingOptions: options)
            }
        )
        reviewingBriefID = review
    }

    func openWeeklyReportCenter() {
        presentHostedWindow(
            storage: \.weeklyReportWindow,
            title: t("ui_weekly_title"),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            sizing: .fixed(width: 720, height: 560, minSize: NSSize(width: 680, height: 520)),
            makeView: {
                WeeklyReportCenterView(
                    store: self.store,
                    onOpenNotificationsManager: { [weak self] in
                        self?.openEventNotificationsDialog()
                    }
                )
            }
        )
    }

    func showReturnBrief(_ brief: ReturnBrief) {
        guard let app = appDelegate, app.canDisplayReturnBrief else { return }
        presentReturnBriefCard(brief, options: app.returnBriefs.settings,
                               today: app.returnBriefs.dayTotals(for: Date()), isTest: false)
    }

    /// Manual test from the Return Brief settings page: show the real floating
    /// card in the center of the screen once. Nothing is written to history or
    /// acknowledged; the card closes itself after the configured countdown.
    func showReturnBriefTest(alert: Bool) {
        guard let app = appDelegate, app.canDisplayReturnBrief else { return }
        let brief = ReturnBrief.preview(alert: alert, now: Date())
        presentReturnBriefCard(brief, options: app.returnBriefs.settings,
                               today: app.returnBriefs.dayTotals(for: Date()), isTest: true)
    }

    private func presentReturnBriefCard(_ brief: ReturnBrief, options: ReturnBriefSettings,
                                        today: ReturnBriefStore.DayTotals, isTest: Bool) {
        dismissReturnBrief()
        let view = ReturnBriefCard(
            brief: brief, options: options, today: today,
            openTimeline: { [weak self] in
                if brief.needsAcknowledgement && !isTest { self?.reviewingBriefID = brief.id }
                self?.dismissReturnBrief(id: brief.id)
                self?.openBriefCenter(id: isTest ? nil : brief.id)
            },
            close: { [weak self] in
                if brief.needsAcknowledgement && !isTest {
                    self?.appDelegate?.acknowledgeBrief(brief.id)
                } else {
                    self?.dismissReturnBrief(id: brief.id)
                }
            }
        )
        let content = ReturnBriefHostingView(rootView: view)
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.contentView = content
        // Show the brief in the middle of the active screen.
        if let frame = activeScreen()?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: round(frame.midX - size.width / 2),
                                         y: round(frame.midY - size.height / 2)))
        } else {
            panel.center()
        }
        briefPanel = panel
        briefPanelID = brief.id
        panel.orderFrontRegardless()
        // Real alert cards wait for acknowledgement; a test preview always
        // closes itself so it cannot be left pinned on the desktop.
        if isTest || !brief.needsAcknowledgement {
            let seconds = TimeInterval(max(1, options.dismissSeconds))
            let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
                self?.dismissReturnBrief(id: brief.id)
            }
            briefDismissTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func refreshReturnBrief() {
        guard let id = briefPanelID, let store = appDelegate?.returnBriefs else { return }
        guard let brief = store.history.first(where: { $0.id == id }), store.settings.shouldPresent(brief) else {
            dismissReturnBrief()
            return
        }
        showReturnBrief(brief)
    }

    func dismissReturnBrief(id: UUID? = nil) {
        guard id == nil || id == briefPanelID else { return }
        briefDismissTimer?.invalidate()
        briefDismissTimer = nil
        briefPanel?.orderOut(nil)
        briefPanel = nil
        briefPanelID = nil
    }

    func hideReturnBriefWindows() {
        dismissReturnBrief()
        reviewingBriefID = nil
        briefCenterWindow?.close()
        briefCenterWindow = nil
    }

    func openIntruderSnapshotsDialog() {
        presentHostedWindow(
            storage: \.intruderSnapshotsWindow,
            title: t("ui_intruder_gallery_title"),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            sizing: .fixed(width: 640, height: 460, minSize: NSSize(width: 540, height: 380)),
            makeView: { IntruderSnapshotsGalleryView(store: store) }
        )
    }

    func openCalibrationWizardDialog() {
        presentHostedWindow(
            storage: \.distanceCalibrationWindow,
            title: t("ui_calib_wizard_title"),
            sizing: .naturalFit,
            placement: .relativeTo(settingsWindow),
            onReuse: { [weak self] _ in
                self?.appDelegate?.ble.startScanning()
            },
            makeView: {
                appDelegate?.ble.startScanning()
                return DistanceCalibrationWizardView(store: store) { [weak self] in
                    self?.distanceCalibrationWindow?.close()
                    self?.distanceCalibrationWindow = nil
                    self?.stopScanningIfIdle()
                }
            }
        )
    }

    func openCustomScriptsDialog() {
        presentHostedWindow(
            storage: \.scriptsManagerWindow,
            title: t("ui_scripts_win_title"),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            sizing: .fixed(width: 600, height: 490, minSize: NSSize(width: 520, height: 380)),
            makeView: { CustomScriptsManagerView(store: store) }
        )
    }

    func openEventNotificationsDialog() {
        presentHostedWindow(
            storage: \.notificationsManagerWindow,
            title: t("ui_notif_win_title"),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            sizing: .fixed(width: 580, height: 480, minSize: NSSize(width: 520, height: 400)),
            makeView: { EventNotificationsManagerView(store: store) }
        )
    }

    func openRSSIChartWindow(for uuid: UUID) {
        presentHostedWindow(
            storage: \.rssiChartWindow,
            title: t("ui_chart_window_title"),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            sizing: .fixed(width: 600, height: 350),
            onReuse: { [weak self] _ in
                self?.rssiChartStore?.selectDevice(uuid)
                self?.rssiChartStore?.startLiveUpdates()
            },
            makeView: {
                let chartStore = RSSIChartDetailStore(appDelegate: appDelegate, initialUUID: uuid)
                chartStore.startLiveUpdates()
                self.rssiChartStore = chartStore
                return RSSIChartDetailView(chartStore: chartStore)
            }
        )
    }

    func openDeviceCalibration(for row: UIDeviceRow) {
        presentHostedWindow(
            storage: \.calibrationWindow,
            title: t("ui_device_calibrate_title"),
            moveToActiveSpace: false,
            sizing: .fitWidth(360),
            recreateIfExisting: true,
            makeView: {
                DeviceCalibrationView(
                    store: store,
                    row: row,
                    onExpandChart: { [weak self] in
                        self?.openRSSIChartWindow(for: row.id)
                    },
                    onSave: { [weak self] alias, offset, role in
                        self?.store.setDeviceAlias(alias, for: row.id)
                        self?.store.setDeviceRSSIOffset(offset, for: row.id)
                        if row.isMonitored {
                            self?.store.setDeviceRole(role, for: row.id)
                        }
                        self?.calibrationWindow?.close()
                        self?.calibrationWindow = nil
                    },
                    onCancel: { [weak self] in
                        self?.calibrationWindow?.close()
                        self?.calibrationWindow = nil
                    }
                )
            }
        )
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
            activateApplicationForUI()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.orderFrontRegardless()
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

    static func roundedMaskImage(cornerRadius: CGFloat) -> NSImage {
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
        activateApplicationForUI()
        panel.orderFrontRegardless()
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
            // Clicks inside the popover/floating panel must never be treated as
            // outside clicks (some macOS versions also report in-app popover
            // clicks to the global monitor, which previously dismissed the
            // popover before SwiftUI could handle the click).
            let mouse = NSEvent.mouseLocation
            if self.popover.isShown,
               let window = self.popover.contentViewController?.view.window,
               window.frame.contains(mouse) { return }
            if let panel = self.floatingPanel, panel.isVisible, panel.frame.contains(mouse) { return }
            self.closePopover()
        }

        weak var weakStatusButton = statusButton
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self, self.isDeviceListShown else { return event }
            let popoverWindow = self.popover.contentViewController?.view.window
            let statusWindow = weakStatusButton?.window
            // Compare by screen location as well as by window identity: on newer
            // macOS versions the popover content can be hosted in a child window
            // whose identity differs from contentViewController.view.window, which
            // previously made every click inside the popover look "outside" and
            // close it before SwiftUI buttons could receive the mouse-up.
            let mouseLocation = NSEvent.mouseLocation
            let insidePopover = popoverWindow.map { $0.frame.contains(mouseLocation) } ?? false
            let insideFloating = self.floatingPanel.map { $0.isVisible && $0.frame.contains(mouseLocation) } ?? false
            let insideStatus = statusWindow.map { $0.frame.contains(mouseLocation) } ?? false
            if let eventWindow = event.window,
               eventWindow != popoverWindow,
               eventWindow != self.floatingPanel,
               eventWindow != statusWindow,
               !insidePopover && !insideFloating && !insideStatus {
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

    private func stopScanningIfIdle() {
        let needsUI = isDeviceListShown
            || (onboardingWindow?.isVisible == true)
            || (distanceCalibrationWindow?.isVisible == true)
        guard !needsUI else { return }
        store.isScanning = false
        appDelegate?.ble.stopScanning()
    }

    private func finishClosingDeviceList() {
        floatingRepositionWorkItem?.cancel()
        floatingRepositionWorkItem = nil
        removeDeviceListMonitors()
        store.showDetails = false
        stopScanningIfIdle()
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
        guard !isDeviceListShown else { return }
        finishClosingDeviceList()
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

    private func activeScreen(for window: NSWindow? = nil) -> NSScreen? {
        if let screen = window?.screen {
            return screen
        }
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func centerWindowOnActiveScreen(_ window: NSWindow) {
        guard let visibleFrame = activeScreen(for: window)?.visibleFrame else {
            window.center()
            return
        }
        let frame = window.frame
        let x = round(visibleFrame.midX - frame.width / 2)
        let y = round(visibleFrame.midY - frame.height / 2)
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func closeSecondaryConfigWindows() {
        hideReturnBriefWindows()
        webDAVWindow?.close()
        webDAVWindow = nil
        scriptsManagerWindow?.close()
        scriptsManagerWindow = nil
        notificationsManagerWindow?.close()
        notificationsManagerWindow = nil
        factoryResetWindow?.close()
        factoryResetWindow = nil
        wifiProfilesWindow?.close()
        wifiProfilesWindow = nil
        backupDiffWindow?.close()
        backupDiffWindow = nil
        urlSchemeGuideWindow?.close()
        urlSchemeGuideWindow = nil
        activityHistoryWindow?.close()
        activityHistoryWindow = nil
        weeklyReportWindow?.close()
        weeklyReportWindow = nil
        distanceCalibrationWindow?.close()
        distanceCalibrationWindow = nil
        intruderSnapshotsWindow?.close()
        intruderSnapshotsWindow = nil
        scheduleWindow?.close()
        scheduleWindow = nil
        assertionWhitelistWindow?.close()
        assertionWhitelistWindow = nil
        mediaAppsWindow?.close()
        mediaAppsWindow = nil
        trustedAudioWindow?.close()
        trustedAudioWindow = nil
        quickActionsWindow?.close()
        quickActionsWindow = nil
        calibrationWindow?.close()
        calibrationWindow = nil
        rssiChartStore?.stopLiveUpdates()
        rssiChartWindow?.close()
        logStore?.stopLiveUpdates()
        logWindow?.close()
    }

    private func centerWindow(_ window: NSWindow, relativeTo anchorWindow: NSWindow?) {
        let targetRect: NSRect
        if let anchor = anchorWindow, anchor.isVisible {
            targetRect = anchor.frame
        } else if let visible = activeScreen(for: window)?.visibleFrame {
            targetRect = visible
        } else {
            window.center()
            return
        }
        let frame = window.frame
        var x = round(targetRect.midX - frame.width / 2)
        var y = round(targetRect.midY - frame.height / 2)
        if let visible = activeScreen(for: anchorWindow ?? window)?.visibleFrame {
            x = max(visible.minX + 8, min(x, visible.maxX - frame.width - 8))
            y = max(visible.minY + 8, min(y, visible.maxY - frame.height - 8))
        }
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func openFactoryResetDialog() {
        presentHostedWindow(
            storage: \.factoryResetWindow,
            title: t("ui_factory_reset_row"),
            moveToActiveSpace: false,
            sizing: .fitWidth(368),
            placement: .relativeTo(settingsWindow),
            recreateIfExisting: true,
            makeView: {
                FactoryResetConfirmView(
                    onCancel: { [weak self] in
                        self?.factoryResetWindow?.close()
                        self?.factoryResetWindow = nil
                    },
                    onConfirm: { [weak self] clearKeychain in
                        self?.factoryResetWindow?.close()
                        self?.factoryResetWindow = nil
                        self?.appDelegate?.resetToFactoryDefaults(clearKeychain: clearKeychain)
                    }
                )
            }
        )
    }

    private func resizeAndCenterSettingsWindow(contentHeight: CGFloat, animated: Bool) {
        guard let window = settingsWindow else { return }
        guard let visibleFrame = activeScreen(for: window)?.visibleFrame else {
            window.setContentSize(NSSize(width: 460, height: contentHeight))
            window.center()
            return
        }
        let maxContentHeight = max(360, visibleFrame.height - 48)
        let clampedContentHeight = round(min(max(300, contentHeight), maxContentHeight))
        let targetContentSize = NSSize(width: 460, height: clampedContentHeight)
        let targetFrameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: targetContentSize)).size
        let x = round(visibleFrame.midX - targetFrameSize.width / 2)
        let y = round(visibleFrame.midY - targetFrameSize.height / 2)
        let clampedY = max(visibleFrame.minY + 8, min(y, visibleFrame.maxY - targetFrameSize.height - 8))
        let targetFrame = NSRect(origin: NSPoint(x: x, y: clampedY), size: targetFrameSize)

        if abs(window.frame.height - targetFrame.height) < 1 && abs(window.frame.origin.y - targetFrame.origin.y) < 1 {
            return
        }
        if animated && window.isVisible {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.allowsImplicitAnimation = true
                window.animator().setFrame(targetFrame, display: true)
            }
        } else {
            window.setFrame(targetFrame, display: true, animate: false)
        }
    }

    func openSettings(tab: SettingsTab = .proximity) {
        cancelRecordingShortcut()
        store.selectedTab = tab
        store.refreshPermissionsNow()
        store.refreshNow()

        if let window = settingsWindow {
            let wasVisible = window.isVisible
            activateApplicationForUI()
            if let contentView = window.contentView {
                contentView.layoutSubtreeIfNeeded()
                let fit = contentView.fittingSize
                if fit.height > 100 {
                    resizeAndCenterSettingsWindow(contentHeight: fit.height, animated: wasVisible)
                }
            }
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)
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
            onOpenAbout: { [weak self] in
                self?.appDelegate?.showAboutBox()
            },
            onOpenOnboarding: { [weak self] in
                self?.openOnboardingWizard()
            },
            onQuit: {
                NSApplication.shared.terminate(nil)
            },
            onOpenLogs: { [weak self] in
                self?.openDiagnosticLogs()
            },
            onOpenQuickActions: { [weak self] in
                self?.openQuickActionsDialog()
            },
            onOpenSchedule: { [weak self] in
                self?.openScheduleDialog()
            },
            onOpenWiFiProfiles: { [weak self] in
                self?.openWiFiProfilesDialog()
            },
            onOpenAssertionWhitelist: { [weak self] in
                self?.openAssertionWhitelistDialog()
            },
            onOpenMediaApps: { [weak self] in
                self?.openMediaAppsDialog()
            },
            onOpenTrustedAudio: { [weak self] in
                self?.openTrustedAudioDialog()
            },
            onOpenWebDAV: { [weak self] in
                self?.openWebDAVDialog()
            },
            onOpenScriptsManager: { [weak self] in
                self?.openCustomScriptsDialog()
            },
            onOpenNotificationsManager: { [weak self] in
                self?.openEventNotificationsDialog()
            },
            onOpenActivityHistory: { [weak self] in
                self?.openActivityHistoryDialog()
            },
            onOpenReturnBriefs: { [weak self] in
                self?.openBriefCenter(options: true)
            },
            onOpenWeeklyReport: { [weak self] in
                self?.openWeeklyReportCenter()
            },
            onOpenCalibrationWizard: { [weak self] in
                self?.openCalibrationWizardDialog()
            },
            onOpenSignalChart: { [weak self] uuid in
                self?.openRSSIChartWindow(for: uuid)
            },
            onOpenURLSchemeGuide: { [weak self] in
                self?.openURLSchemeGuideDialog()
            },
            onOpenIntruderGallery: { [weak self] in
                self?.openIntruderSnapshotsDialog()
            },
            onResetFactoryDefaults: { [weak self] in
                self?.openFactoryResetDialog()
            },
            onStartRecordingShortcut: { [weak self] action in
                self?.startRecordingShortcut(action)
            },
            onCancelRecordingShortcut: { [weak self] in
                self?.cancelRecordingShortcut()
            },
            onPreferredContentHeightChange: { [weak self] height in
                DispatchQueue.main.async {
                    guard let self = self, let win = self.settingsWindow else { return }
                    self.resizeAndCenterSettingsWindow(contentHeight: height, animated: win.isVisible)
                }
            }
        )

        let controller = NSHostingController(rootView: settingsView)
        let window = NSWindow(contentViewController: controller)
        window.title = "BLEUnlock"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.settingsWindow = window

        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        let initialHeight = fit.height > 100 ? fit.height : 560
        resizeAndCenterSettingsWindow(contentHeight: initialHeight, animated: false)

        activateApplicationForUI()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self, weak controller] in
            guard let self = self, let view = controller?.view else { return }
            view.layoutSubtreeIfNeeded()
            let updatedFit = view.fittingSize
            if updatedFit.height > 100 {
                self.resizeAndCenterSettingsWindow(contentHeight: updatedFit.height, animated: false)
            }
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
            } else if closingWindow === onboardingWindow {
                onboardingWindow = nil
                appDelegate?.prefs.set(true, forKey: hasCompletedOnboardingKey)
                if !isDeviceListShown && distanceCalibrationWindow?.isVisible != true {
                    appDelegate?.ble.stopScanning()
                }
            } else if closingWindow === updateWindow {
                updateStore?.cancelIfActive()
                updateStore = nil
                updateWindow = nil
            } else if closingWindow === scheduleWindow {
                scheduleWindow = nil
            } else if closingWindow === assertionWhitelistWindow {
                assertionWhitelistWindow = nil
            } else if closingWindow === mediaAppsWindow {
                mediaAppsWindow = nil
            } else if closingWindow === trustedAudioWindow {
                trustedAudioWindow = nil
            } else if closingWindow === webDAVWindow {
                webDAVWindow = nil
            } else if closingWindow === scriptsManagerWindow {
                scriptsManagerWindow = nil
            } else if closingWindow === notificationsManagerWindow {
                notificationsManagerWindow = nil
            } else if closingWindow === factoryResetWindow {
                factoryResetWindow = nil
            } else if closingWindow === wifiProfilesWindow {
                wifiProfilesWindow = nil
            } else if closingWindow === backupDiffWindow {
                backupDiffWindow = nil
            } else if closingWindow === urlSchemeGuideWindow {
                urlSchemeGuideWindow = nil
            } else if closingWindow === activityHistoryWindow {
                activityHistoryWindow = nil
            } else if closingWindow === weeklyReportWindow {
                weeklyReportWindow = nil
            } else if closingWindow === briefCenterWindow {
                briefCenterWindow = nil
                if let id = reviewingBriefID {
                    reviewingBriefID = nil
                    if appDelegate?.returnBriefs.history.contains(where: { $0.id == id && $0.needsAcknowledgement }) == true {
                        appDelegate?.presentReturnBriefIfNeeded()
                    }
                }
            } else if closingWindow === distanceCalibrationWindow {
                distanceCalibrationWindow = nil
                stopScanningIfIdle()
            } else if closingWindow === intruderSnapshotsWindow {
                intruderSnapshotsWindow = nil
            } else if closingWindow === rssiChartWindow {
                rssiChartStore?.stopLiveUpdates()
            } else if closingWindow === settingsWindow {
                cancelRecordingShortcut()
            }
        }
        appDelegate?.applyDockIconVisibility()
    }

    func windowDidResignKey(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === settingsWindow, store.recordingAction != nil {
            cancelRecordingShortcut()
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === settingsWindow, store.recordingAction != nil {
            cancelRecordingShortcut()
        }
    }

    func notifyDataChanged(signalsOnly: Bool = false) {
        guard isUIVisible else { return }
        store.scheduleRefresh(signalsOnly: signalsOnly)
        if let panel = floatingPanel, panel.isVisible {
            floatingRepositionWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self, weak panel] in
                guard let self = self, let panel = panel, panel.isVisible else { return }
                self.positionFloatingPanel(panel, preserveTop: true)
            }
            floatingRepositionWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
        }
    }
}
