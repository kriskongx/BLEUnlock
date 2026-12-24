import Cocoa
import SwiftUI

// MARK: - Diagnostic Log Viewer

struct DiagnosticHealthIssue: Identifiable, Equatable {
    enum FixAction: Equatable {
        case openBluetoothSettings
        case openAccessibilitySettings
        case authorizeKeychain
        case setPassword
        case resetPasswordBreaker
        case resumeAutoLock
    }

    let id: String
    let isCritical: Bool
    let message: String
    let fixLabel: String?
    let fixAction: FixAction?
}

final class DiagnosticLogStore: ObservableObject {
    weak var appDelegate: AppDelegate?
    @Published var diagnostic: LockDiagnosticSnapshot? = nil
    @Published var healthIssues: [DiagnosticHealthIssue] = []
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

    deinit {
        stopLiveUpdates()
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
        healthIssues = buildHealthIssues()
    }

    private func buildHealthIssues() -> [DiagnosticHealthIssue] {
        guard let app = appDelegate else { return [] }
        var issues: [DiagnosticHealthIssue] = []

        if !app.ble.isBluetoothAuthorized {
            issues.append(DiagnosticHealthIssue(
                id: "bt_perm",
                isCritical: true,
                message: t("ui_health_bt_missing"),
                fixLabel: t("ui_permission_open_settings"),
                fixAction: .openBluetoothSettings
            ))
        }
        if app.requiresAccessibilityPermission() && !app.checkAccessibility(showPrompt: false) {
            issues.append(DiagnosticHealthIssue(
                id: "ax_perm",
                isCritical: true,
                message: t("ui_health_ax_missing"),
                fixLabel: t("ui_permission_open_settings"),
                fixAction: .openAccessibilitySettings
            ))
        }
        if app.isKeychainSilentAuthorizationNeeded() {
            issues.append(DiagnosticHealthIssue(
                id: "kc_perm",
                isCritical: true,
                message: t("ui_health_keychain_needed"),
                fixLabel: t("ui_health_authorize_now"),
                fixAction: .authorizeKeychain
            ))
        }
        let mode = app.currentProximityUnlockMode()
        if app.ble.unlockRSSI != app.ble.UNLOCK_DISABLED
            && (mode == .password || mode == .adaptive)
            && !app.hasStoredPassword() {
            issues.append(DiagnosticHealthIssue(
                id: "no_pw",
                isCritical: true,
                message: t("ui_health_no_password"),
                fixLabel: t("set_password"),
                fixAction: .setPassword
            ))
        }
        if app.passwordUnlockBreaker.isTripped {
            issues.append(DiagnosticHealthIssue(
                id: "pw_breaker",
                isCritical: true,
                message: t("ui_password_breaker_title"),
                fixLabel: t("ui_password_breaker_reset_btn"),
                fixAction: .resetPasswordBreaker
            ))
        }
        if app.autoLockPaused {
            issues.append(DiagnosticHealthIssue(
                id: "paused",
                isCritical: false,
                message: t("ui_health_autolock_paused"),
                fixLabel: t("ui_resume_autolock"),
                fixAction: .resumeAutoLock
            ))
        }
        if SystemContextDetector.isClamshellClosedWithoutExternalDisplay() {
            issues.append(DiagnosticHealthIssue(
                id: "clamshell",
                isCritical: false,
                message: t("ui_health_clamshell"),
                fixLabel: nil,
                fixAction: nil
            ))
        }
        return issues
    }

    func performHealthFix(_ action: DiagnosticHealthIssue.FixAction) {
        guard let app = appDelegate else { return }
        switch action {
        case .openBluetoothSettings:
            app.openBluetoothPrivacySettings()
        case .openAccessibilitySettings:
            app.openAccessibilitySettings()
        case .authorizeKeychain:
            app.authorizeKeychainAccessOnDesktop()
        case .setPassword:
            app.askPassword()
        case .resetPasswordBreaker:
            app.passwordUnlockBreaker.reset()
            app.notifyModernUI()
        case .resumeAutoLock:
            app.resumeAutoLock()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.refreshAll()
        }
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
        let content = buildDiagnosticSummaryAndLogsText()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(content, forType: .string)
        copiedFeedback = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            self?.copiedFeedback = false
        }
    }

    private func buildDiagnosticSummaryAndLogsText() -> String {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss.SSS"
        var lines: [String] = []
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        lines.append("=== BLEUnlock \(short) (\(build)) | macOS \(ProcessInfo.processInfo.operatingSystemVersionString) ===")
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
        return lines.joined(separator: "\n")
    }

    func exportDiagnosticBundle() {
        guard let app = appDelegate else { return }
        refreshAll()

        let stampFormatter = DateFormatter()
        stampFormatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = stampFormatter.string(from: Date())

        let panel = NSSavePanel()
        panel.title = t("ui_log_export_bundle_btn")
        panel.nameFieldStringValue = "BLEUnlock-diagnostics-\(stamp).zip"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let destURL = panel.url else { return }

        // Capture main-thread snapshots before zipping asynchronously off main thread.
        let summaryText = DiagnosticTextRedactor.redact(buildDiagnosticSummaryAndLogsText())
        let now = ProcessInfo.processInfo.systemUptime
        var csvLines = ["device_name,seconds_ago,rssi_dbm"]
        for uuid in app.ble.monitoredUUIDs {
            let name = app.effectiveDisplayTitle(for: uuid).replacingOccurrences(of: "\"", with: "\"\"")
            let pts = app.rssiHistory.samples(for: uuid, now: now, windowSeconds: 300)
            for pt in pts {
                let ago = max(0, now - pt.uptime)
                csvLines.append("\"\(name)\",\(String(format: "%.1f", ago)),\(pt.rssi)")
            }
        }
        let csvText = csvLines.joined(separator: "\n")
        let snapshot = app.buildExternalStatusSnapshot()
        let uiController = app.modernUI

        DispatchQueue.global(qos: .userInitiated).async {
            let tempRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("BLEUnlock-diag-\(UUID().uuidString)", isDirectory: true)
            let bundleDir = tempRoot.appendingPathComponent("BLEUnlock-diagnostics-\(stamp)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempRoot) }

            do {
                try FileManager.default.createDirectory(at: bundleDir, withIntermediateDirectories: true)
                try summaryText.write(
                    to: bundleDir.appendingPathComponent("diagnostic-and-logs.txt"),
                    atomically: true,
                    encoding: .utf8
                )
                try csvText.write(
                    to: bundleDir.appendingPathComponent("rssi-last-5m.csv"),
                    atomically: true,
                    encoding: .utf8
                )
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                if let rawJSON = try? encoder.encode(snapshot),
                   let jsonString = String(data: rawJSON, encoding: .utf8) {
                    let redactedJSON = DiagnosticTextRedactor.redact(jsonString)
                    try redactedJSON.write(
                        to: bundleDir.appendingPathComponent("status-redacted.json"),
                        atomically: true,
                        encoding: .utf8
                    )
                }
                if FileManager.default.fileExists(atPath: destURL.path) {
                    try FileManager.default.removeItem(at: destURL)
                }
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                proc.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", bundleDir.path, destURL.path]
                try proc.run()
                proc.waitUntilExit()
                DispatchQueue.main.async {
                    if proc.terminationStatus == 0 {
                        NSWorkspace.shared.activateFileViewerSelecting([destURL])
                        uiController?.showStatusToast(
                            symbol: "archivebox.fill",
                            isGreen: true,
                            title: t("ui_log_export_bundle_ok"),
                            subtitle: destURL.lastPathComponent
                        )
                    }
                }
            } catch {
                AppLogger.shared.log(.system, "导出诊断包失败：\(error.localizedDescription)")
            }
        }
    }
}

struct DiagnosticLogView: View {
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

                    // 1-Click Unlock & Lock Health Check
                    if logStore.healthIssues.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 11))
                                .foregroundColor(.green)
                            Text(t("ui_health_all_ok"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.green.opacity(0.08)))
                    } else {
                        VStack(spacing: 5) {
                            ForEach(logStore.healthIssues) { issue in
                                HStack(spacing: 8) {
                                    Image(systemName: issue.isCritical ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                        .font(.system(size: 11))
                                        .foregroundColor(issue.isCritical ? .red : .orange)
                                    Text(issue.message)
                                        .font(.system(size: 11))
                                        .foregroundColor(.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 6)
                                    if let label = issue.fixLabel, let action = issue.fixAction {
                                        Button(label) {
                                            logStore.performHealthFix(action)
                                        }
                                        .controlSize(.mini)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill((issue.isCritical ? Color.red : Color.orange).opacity(0.09))
                                )
                            }
                        }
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
                Button(t("ui_log_export_bundle_btn")) {
                    logStore.exportDiagnosticBundle()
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

