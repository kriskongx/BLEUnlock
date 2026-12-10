import Cocoa
import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

@available(macOS 12.0, *)
private final class PreLockCountdownState: ObservableObject {
    @Published var remainingSeconds: Int = 3
    @Published var snoozeSeconds: Int = 60
}

@available(macOS 12.0, *)
private struct PreLockCountdownView: View {
    @ObservedObject var state: PreLockCountdownState
    var onCancel: () -> Void

    private var subtitleText: String {
        let s = state.snoozeSeconds
        if s >= 60 && s % 60 == 0 {
            let mins = s / 60
            return String(format: t("ui_prelock_countdown_subtitle_mins"), mins)
        }
        return String(format: t("ui_prelock_countdown_subtitle_secs"), s)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.circle.fill")
                .font(.system(size: 20))
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(String(format: t("ui_prelock_countdown_title"), state.remainingSeconds))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                Text(subtitleText)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button(t("cancel")) {
                onCancel()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 326)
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

    func ignoreAssertionProcess(_ name: String) {
        appDelegate?.addIgnoredAssertionProcess(name)
        refreshAll()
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
        df.dateFormat = "MM-dd HH:mm:ss.SSS"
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
    var onOpenExpandedChart: (UUID) -> Void

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss.SSS"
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
                        if let blockedProc = d.blockedAssertionProcess {
                            Button(t("ui_ignore_process_btn")) {
                                logStore.ignoreAssertionProcess(blockedProc)
                            }
                            .controlSize(.small)
                        }
                        Button(t("ui_refresh")) {
                            logStore.refreshAll()
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 10) {
                        diagChip(String(format: t("ui_diag_chip_lock"), d.lockEnabled ? "\(d.lockRSSI) dBm" : t("ui_off")))
                        diagChip(String(format: t("ui_diag_chip_logic"), d.lockLogicText))
                        diagChip(String(format: t("ui_diag_chip_delay"), d.awayDelay))
                        diagChip(String(format: t("ui_diag_chip_idle"), d.idleSeconds))
                        diagChip(String(format: t("ui_diag_chip_should_lock"), d.shouldLockFlag ? t("ui_yes") : t("ui_no")))
                        diagChip(String(format: t("ui_diag_chip_polling"), d.timerRunning ? t("ui_on") : t("ui_off")))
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
                                    Button(action: {
                                        onOpenExpandedChart(dev.id)
                                    }) {
                                        RSSISparklineView(
                                            samples: dev.samples,
                                            unlockRSSI: d.unlockRSSI < 0 ? d.unlockRSSI : nil,
                                            lockRSSI: d.lockEnabled ? d.lockRSSI : nil,
                                            compact: true
                                        )
                                        .frame(width: 62, height: 18)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help(t("ui_chart_expand_help"))
                                    Text(dev.rssi.map { "\($0) dBm" } ?? t("not_detected"))
                                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                                        .foregroundColor(.primary)
                                        .frame(width: 56, alignment: .trailing)
                                    Text(dev.statusText)
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundColor(dev.isWeakEnough ? .orange : .secondary)
                                        .frame(width: 112, alignment: .trailing)
                                    Text(dev.sampleAge.map { String(format: t("ui_diag_secs_ago"), $0) } ?? "-")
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
                                        .fixedSize(horizontal: true, vertical: false)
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
                Button(t("ui_log_open_file")) {
                    AppLogger.shared.revealLogFileInFinder()
                }
                .controlSize(.small)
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
    private var updateWindow: NSWindow?
    private var updateStore: UpdateInstallerStore?
    private var scheduleWindow: NSWindow?
    private var assertionWhitelistWindow: NSWindow?
    private var webDAVWindow: NSWindow?
    private var scriptsManagerWindow: NSWindow?
    private var notificationsManagerWindow: NSWindow?
    private var factoryResetWindow: NSWindow?
    private var wifiProfilesWindow: NSWindow?
    private var backupDiffWindow: NSWindow?
    private var urlSchemeGuideWindow: NSWindow?
    private var activityHistoryWindow: NSWindow?
    private var distanceCalibrationWindow: NSWindow?
    private var rssiChartWindow: NSWindow?
    private var rssiChartStore: RSSIChartDetailStore?
    private var countdownPanel: FloatingPopoverPanel?
    private var countdownState = PreLockCountdownState()
    private var countdownTimer: Timer?
    private var countdownActivityPollTimer: Timer?
    private var countdownInputMonitor: Any?
    private var countdownLocalInputMonitor: Any?
    private var countdownCancelHandler: (() -> Void)?
    private var countdownInitialMouse: NSPoint = .zero
    private var countdownStartedAt: TimeInterval = 0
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
            || (scheduleWindow?.isVisible == true)
            || (assertionWhitelistWindow?.isVisible == true)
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

        let controller = NSHostingController(rootView: DiagnosticLogView(logStore: store) { [weak self] uuid in
            self?.openRSSIChartWindow(for: uuid)
        })
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_view_logs")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.collectionBehavior.insert(.moveToActiveSpace)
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
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("about")
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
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

    func openUpdateInstallerDialog(package: UpdatePackage) {
        if let existingWindow = updateWindow, let existingStore = updateStore {
            if existingStore.canReplacePackage {
                existingStore.updatePackage(package)
            }
            NSApp.activate(ignoringOtherApps: true)
            if !existingWindow.isVisible {
                centerWindowOnActiveScreen(existingWindow)
            }
            existingWindow.makeKeyAndOrderFront(nil)
            return
        }

        let currentShort = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let currentVersion = currentShort.isEmpty ? "" : "v\(currentShort)"
        let installerStore = UpdateInstallerStore(
            currentVersion: currentVersion,
            package: package,
            onReadyToTerminate: { [weak self] in
                clearPendingUpdate()
                self?.appDelegate?.refreshUpdateMenuItems()
                NSApp.terminate(nil)
            }
        )
        self.updateStore = installerStore

        let view = UpdateInstallerView(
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
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("update_available_title")
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        if fit.width > 0 && fit.height > 0 {
            window.setContentSize(NSSize(width: 400, height: fit.height))
        }
        centerWindowOnActiveScreen(window)
        self.updateWindow = window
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

    func openScheduleDialog() {
        scheduleWindow?.close()
        scheduleWindow = nil

        let view = ScheduleEditorView(store: store) { [weak self] in
            self?.scheduleWindow?.close()
            self?.scheduleWindow = nil
        }
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_schedule_row_title")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        if fit.width > 0 && fit.height > 0 {
            window.setContentSize(NSSize(width: 360, height: fit.height))
        }
        centerWindowOnActiveScreen(window)
        self.scheduleWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openAssertionWhitelistDialog() {
        assertionWhitelistWindow?.close()
        assertionWhitelistWindow = nil

        let activeProc = appDelegate?.activeDisplaySleepAssertion()?.processName
        let view = AssertionWhitelistView(store: store, activeAssertionProcess: activeProc) { [weak self] in
            self?.assertionWhitelistWindow?.close()
            self?.assertionWhitelistWindow = nil
        }
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_assertion_whitelist_title")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        if fit.width > 0 && fit.height > 0 {
            window.setContentSize(NSSize(width: 430, height: fit.height))
        }
        centerWindowOnActiveScreen(window)
        self.assertionWhitelistWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openWebDAVDialog() {
        webDAVWindow?.close()
        webDAVWindow = nil

        let view = WebDAVBackupView(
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
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_webdav_title")
        window.styleMask = [.titled, .closable]
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 468, height: 500))
        centerWindowOnActiveScreen(window)
        self.webDAVWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openBackupDiffConfirmDialog(
        sourceLabel: String,
        diffs: [BackupDiffItem],
        anchor: NSWindow? = nil,
        onConfirm: @escaping () -> Void
    ) {
        backupDiffWindow?.close()
        backupDiffWindow = nil
        urlSchemeGuideWindow?.close()
        urlSchemeGuideWindow = nil
        activityHistoryWindow?.close()
        activityHistoryWindow = nil
        distanceCalibrationWindow?.close()
        distanceCalibrationWindow = nil

        let view = BackupDiffConfirmView(
            sourceLabel: sourceLabel,
            diffs: diffs,
            onCancel: { [weak self] in
                self?.backupDiffWindow?.close()
                self?.backupDiffWindow = nil
            },
            onConfirm: { [weak self] in
                self?.backupDiffWindow?.close()
                self?.backupDiffWindow = nil
                onConfirm()
            }
        )
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_backup_diff_title")
        window.styleMask = [.titled, .closable]
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.backupDiffWindow = window

        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        if fit.width > 0 && fit.height > 0 {
            window.setContentSize(NSSize(width: 420, height: min(440, fit.height)))
        }
        centerWindow(window, relativeTo: anchor ?? settingsWindow)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openWiFiProfilesDialog() {
        if let window = wifiProfilesWindow {
            NSApp.activate(ignoringOtherApps: true)
            if !window.isVisible {
                centerWindowOnActiveScreen(window)
            }
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = WiFiProfilesManagerView(store: store)
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_profiles_win_title")
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.minSize = NSSize(width: 520, height: 400)
        window.setContentSize(NSSize(width: 560, height: 450))
        window.isReleasedWhenClosed = false
        window.delegate = self
        centerWindowOnActiveScreen(window)
        self.wifiProfilesWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openURLSchemeGuideDialog() {
        if let window = urlSchemeGuideWindow {
            NSApp.activate(ignoringOtherApps: true)
            if !window.isVisible {
                centerWindow(window, relativeTo: settingsWindow)
            }
            window.makeKeyAndOrderFront(nil)
            return
        }

        let controller = NSHostingController(rootView: URLSchemeGuideView(store: store))
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_url_scheme_row")
        window.styleMask = [.titled, .closable, .resizable]
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.minSize = NSSize(width: 520, height: 460)
        window.setContentSize(NSSize(width: 540, height: 540))
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.urlSchemeGuideWindow = window
        centerWindow(window, relativeTo: settingsWindow)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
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
        if let window = activityHistoryWindow {
            NSApp.activate(ignoringOtherApps: true)
            if !window.isVisible {
                centerWindowOnActiveScreen(window)
            }
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = ActivityHistoryManagerView(store: store)
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_activity_history_section")
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.minSize = NSSize(width: 540, height: 400)
        window.setContentSize(NSSize(width: 600, height: 470))
        window.isReleasedWhenClosed = false
        window.delegate = self
        centerWindowOnActiveScreen(window)
        self.activityHistoryWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openCalibrationWizardDialog() {
        if let window = distanceCalibrationWindow {
            appDelegate?.ble.startScanning()
            NSApp.activate(ignoringOtherApps: true)
            if !window.isVisible {
                centerWindow(window, relativeTo: settingsWindow)
            }
            window.makeKeyAndOrderFront(nil)
            return
        }

        appDelegate?.ble.startScanning()
        let view = DistanceCalibrationWizardView(store: store) { [weak self] in
            self?.distanceCalibrationWindow?.close()
            self?.distanceCalibrationWindow = nil
            if self?.isDeviceListShown != true {
                self?.appDelegate?.ble.stopScanning()
            }
        }
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_calib_wizard_title")
        window.styleMask = [.titled, .closable]
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.distanceCalibrationWindow = window
        centerWindow(window, relativeTo: settingsWindow)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openCustomScriptsDialog() {
        if let window = scriptsManagerWindow {
            NSApp.activate(ignoringOtherApps: true)
            if !window.isVisible {
                centerWindowOnActiveScreen(window)
            }
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = CustomScriptsManagerView(store: store)
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_scripts_win_title")
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.minSize = NSSize(width: 520, height: 380)
        window.setContentSize(NSSize(width: 600, height: 490))
        window.isReleasedWhenClosed = false
        window.delegate = self
        centerWindowOnActiveScreen(window)
        self.scriptsManagerWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openEventNotificationsDialog() {
        if let window = notificationsManagerWindow {
            NSApp.activate(ignoringOtherApps: true)
            if !window.isVisible {
                centerWindowOnActiveScreen(window)
            }
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = EventNotificationsManagerView(store: store)
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_notif_win_title")
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.minSize = NSSize(width: 520, height: 400)
        window.setContentSize(NSSize(width: 580, height: 480))
        window.isReleasedWhenClosed = false
        window.delegate = self
        centerWindowOnActiveScreen(window)
        self.notificationsManagerWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openRSSIChartWindow(for uuid: UUID) {
        if let window = rssiChartWindow, let store = rssiChartStore {
            store.selectDevice(uuid)
            store.startLiveUpdates()
            NSApp.activate(ignoringOtherApps: true)
            if !window.isVisible {
                centerWindowOnActiveScreen(window)
            }
            window.makeKeyAndOrderFront(nil)
            return
        }

        let chartStore = RSSIChartDetailStore(appDelegate: appDelegate, initialUUID: uuid)
        chartStore.startLiveUpdates()
        self.rssiChartStore = chartStore

        let controller = NSHostingController(rootView: RSSIChartDetailView(chartStore: chartStore))
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_chart_window_title")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 600, height: 350))
        centerWindowOnActiveScreen(window)
        self.rssiChartWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func openDeviceCalibration(for row: UIDeviceRow) {
        calibrationWindow?.close()
        calibrationWindow = nil
        let view = DeviceCalibrationView(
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
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_device_calibrate_title")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        if fit.width > 0 && fit.height > 0 {
            window.setContentSize(NSSize(width: 360, height: fit.height))
        }
        centerWindowOnActiveScreen(window)
        self.calibrationWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func showPreLockCountdown(seconds: Int, onCancel: @escaping () -> Void, onComplete: @escaping () -> Void) {
        dismissPreLockCountdown()
        countdownState.remainingSeconds = max(1, seconds)
        countdownState.snoozeSeconds = appDelegate?.preLockSnoozeSeconds() ?? 60
        countdownCancelHandler = onCancel
        countdownInitialMouse = NSEvent.mouseLocation
        countdownStartedAt = ProcessInfo.processInfo.systemUptime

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
        let width: CGFloat = 326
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

        // Cancel immediately on any mouse movement (>8pt), scroll, click, or keypress —
        // covering both other apps (global monitor), BLEUnlock's own windows (local monitor),
        // and permission-free mouse/HID polling every 100ms.
        let handleInputEvent: (NSEvent) -> Void = { [weak self] event in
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
        countdownInputMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown],
            handler: handleInputEvent
        )
        countdownLocalInputMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]
        ) { event in
            handleInputEvent(event)
            return event
        }

        let pollTimer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, self.countdownPanel != nil else { return }
            let loc = NSEvent.mouseLocation
            let dist = hypot(loc.x - self.countdownInitialMouse.x, loc.y - self.countdownInitialMouse.y)
            if dist >= 8 {
                self.cancelPreLockCountdown()
                return
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - self.countdownStartedAt
            if elapsed >= 0.15 {
                let anyInputType = CGEventType(rawValue: ~0) ?? .null
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInputType)
                if idle < elapsed - 0.05 {
                    self.cancelPreLockCountdown()
                }
            }
        }
        self.countdownActivityPollTimer = pollTimer
        RunLoop.main.add(pollTimer, forMode: .common)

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
        countdownActivityPollTimer?.invalidate()
        countdownActivityPollTimer = nil
        if let monitor = countdownInputMonitor {
            NSEvent.removeMonitor(monitor)
            countdownInputMonitor = nil
        }
        if let localMonitor = countdownLocalInputMonitor {
            NSEvent.removeMonitor(localMonitor)
            countdownLocalInputMonitor = nil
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
        scheduleWindow?.close()
        scheduleWindow = nil
        assertionWhitelistWindow?.close()
        assertionWhitelistWindow = nil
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
        factoryResetWindow?.close()
        factoryResetWindow = nil

        let view = FactoryResetConfirmView(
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
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = t("ui_factory_reset_row")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.factoryResetWindow = window

        controller.view.layoutSubtreeIfNeeded()
        let fit = controller.view.fittingSize
        if fit.width > 0 && fit.height > 0 {
            window.setContentSize(NSSize(width: 368, height: fit.height))
        }
        centerWindow(window, relativeTo: settingsWindow)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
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
            } else if closingWindow === updateWindow {
                updateStore?.cancelIfActive()
                updateStore = nil
                updateWindow = nil
            } else if closingWindow === scheduleWindow {
                scheduleWindow = nil
            } else if closingWindow === assertionWhitelistWindow {
                assertionWhitelistWindow = nil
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
                if !isDeviceListShown {
                    appDelegate?.ble.stopScanning()
                }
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
