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
            || (distanceCalibrationWindow?.isVisible == true)
            || (intruderSnapshotsWindow?.isVisible == true)
            || (onboardingWindow?.isVisible == true)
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
            NSApp.activate(ignoringOtherApps: true)
            if !existing.isVisible {
                switch placement {
                case .activeScreen: centerWindowOnActiveScreen(existing)
                case .relativeTo(let anchor): centerWindow(existing, relativeTo: anchor)
                }
            }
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
        NSApp.activate(ignoringOtherApps: true)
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
        urlSchemeGuideWindow?.close()
        urlSchemeGuideWindow = nil
        activityHistoryWindow?.close()
        activityHistoryWindow = nil
        distanceCalibrationWindow?.close()
        distanceCalibrationWindow = nil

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

    func openActivityHistoryDialog() {
        presentHostedWindow(
            storage: \.activityHistoryWindow,
            title: t("ui_activity_history_section"),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            sizing: .fixed(width: 600, height: 470, minSize: NSSize(width: 540, height: 400)),
            makeView: { ActivityHistoryManagerView(store: store) }
        )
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
                    if self?.isDeviceListShown != true {
                        self?.appDelegate?.ble.stopScanning()
                    }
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
            NSApp.activate(ignoringOtherApps: true)
            if let contentView = window.contentView {
                contentView.layoutSubtreeIfNeeded()
                let fit = contentView.fittingSize
                if fit.height > 100 {
                    resizeAndCenterSettingsWindow(contentHeight: fit.height, animated: wasVisible)
                }
            }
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
            onOpenCalibrationWizard: { [weak self] in
                self?.openCalibrationWizardDialog()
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

        NSApp.activate(ignoringOtherApps: true)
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
            } else if closingWindow === distanceCalibrationWindow {
                distanceCalibrationWindow = nil
                if !isDeviceListShown && onboardingWindow?.isVisible != true {
                    appDelegate?.ble.stopScanning()
                }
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

    func notifyDataChanged(signalsOnly: Bool = false) {
        guard isUIVisible else { return }
        store.scheduleRefresh(signalsOnly: signalsOnly)
        if let panel = floatingPanel, panel.isVisible {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self, weak panel] in
                guard let self = self, let panel = panel, panel.isVisible else { return }
                self.positionFloatingPanel(panel, preserveTop: true)
            }
        }
    }
}
