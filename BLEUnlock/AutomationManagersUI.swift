import Cocoa
import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

// MARK: - Standalone Custom Scripts Manager Window

struct CustomScriptsManagerView: View {
    private enum ManagerTab: Hashable {
        case scripts
        case history
    }

    @ObservedObject var store: BLEUnlockUIStore
    @State private var selectedTab: ManagerTab = .scripts
    @State private var inspectedRecordID: UUID? = nil
    @State private var historyFilterScriptName: String? = nil
    @State private var copiedOutputRecordID: UUID? = nil
    @State private var expandedAdvancedIDs: Set<UUID> = []
    @State private var draggingScriptID: UUID? = nil

    private let placeholderTokens = ["{event}", "{rssi}", "{device}", "{id}"]

    private static let recordTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df
    }()

    private var inspectedRecord: ScriptExecutionRecord? {
        guard let id = inspectedRecordID else { return nil }
        return store.scriptExecutionHistory.first(where: { $0.id == id })
    }

    private var hasRunningScript: Bool {
        store.scriptExecutionHistory.contains(where: \.isRunning)
    }

    private var distinctHistoryScriptNames: [String] {
        var seen = Set<String>()
        var names: [String] = []
        for rec in store.scriptExecutionHistory {
            if seen.insert(rec.scriptName).inserted {
                names.append(rec.scriptName)
            }
        }
        return names
    }

    private var filteredHistory: [ScriptExecutionRecord] {
        guard let name = historyFilterScriptName else {
            return store.scriptExecutionHistory
        }
        return store.scriptExecutionHistory.filter { $0.scriptName == name }
    }

    private func latestRecord(for item: CustomScriptItem) -> ScriptExecutionRecord? {
        if let exact = store.scriptExecutionHistory.first(where: { $0.scriptId == item.id }) {
            return exact
        }
        let expandedPath = (item.path as NSString).expandingTildeInPath
        let samePathCount = store.customScripts.filter {
            ($0.path as NSString).expandingTildeInPath == expandedPath
        }.count
        guard samePathCount <= 1 else { return nil }
        return store.scriptExecutionHistory.first { rec in
            rec.scriptId == nil && rec.scriptPath == expandedPath
        }
    }

    private func localizedEventName(_ raw: String) -> String {
        switch raw {
        case "away": return t("ui_trigger_away")
        case "lost": return t("ui_trigger_lost")
        case "manual": return t("ui_trigger_manual")
        case "unlocked": return t("ui_trigger_unlocked")
        case "intruded": return t("ui_trigger_intruded")
        case "test": return t("ui_script_event_test")
        default: return raw
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_scripts_win_title"))
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(t("ui_scripts_win_subtitle"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { store.customScriptEnabled },
                    set: { store.setCustomScriptEnabled($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .help(t("ui_custom_script_enable"))

                Button(action: { chooseCustomScriptFiles() }) {
                    Label(t("ui_add_script"), systemImage: "plus")
                }
                .controlSize(.small)
            }

            // Segmented bar (Scripts | Execution History)
            if inspectedRecord == nil {
                HStack(spacing: 6) {
                    tabPill(
                        title: String(format: t("ui_scripts_tab_list"), store.customScripts.count),
                        symbol: "applescript",
                        active: selectedTab == .scripts,
                        showDot: false
                    ) {
                        selectedTab = .scripts
                    }
                    tabPill(
                        title: String(format: t("ui_scripts_tab_history"), store.scriptExecutionHistory.count),
                        symbol: "clock.arrow.circlepath",
                        active: selectedTab == .history,
                        showDot: hasRunningScript
                    ) {
                        selectedTab = .history
                    }
                    Spacer()
                    if selectedTab == .scripts {
                        HStack(spacing: 12) {
                            Toggle(t("ui_script_notify_on_success"), isOn: Binding(
                                get: { store.notifyOnScriptSuccess },
                                set: { store.setNotifyOnScriptSuccess($0) }
                            ))
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)

                            Toggle(t("ui_script_notify_on_fail"), isOn: Binding(
                                get: { store.notifyOnScriptFailure },
                                set: { store.setNotifyOnScriptFailure($0) }
                            ))
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        }
                    }
                    if selectedTab == .history && !store.scriptExecutionHistory.isEmpty {
                        Button(t("ui_clear_history")) {
                            historyFilterScriptName = nil
                            inspectedRecordID = nil
                            store.clearScriptExecutionHistory()
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.accentColor)
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            if let record = inspectedRecord {
                outputDetailView(for: record)
            } else if selectedTab == .scripts {
                scriptsListContent
            } else {
                executionHistoryContent
            }
        }
        .padding(18)
        .frame(minWidth: 520, minHeight: 380)
    }

    @ViewBuilder
    private func tabPill(title: String, symbol: String, active: Bool, showDot: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: active ? .semibold : .regular))
                if showDot {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                }
            }
            .foregroundColor(active ? .accentColor : .primary.opacity(0.8))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var scriptsListContent: some View {
        if store.customScripts.isEmpty {
            VStack(spacing: 10) {
                Spacer(minLength: 24)
                Image(systemName: "applescript")
                    .font(.system(size: 30))
                    .foregroundColor(.secondary.opacity(0.6))
                Text(t("ui_scripts_win_empty"))
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                Button(action: { chooseCustomScriptFiles() }) {
                    Label(t("ui_add_script"), systemImage: "plus")
                }
                .controlSize(.regular)
                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(store.customScripts) { item in
                        scriptCard(for: item)
                            .onDrag {
                                draggingScriptID = item.id
                                return NSItemProvider(object: item.id.uuidString as NSString)
                            }
                            .onDrop(
                                of: [.plainText],
                                delegate: ListReorderDropDelegate(
                                    targetID: item.id,
                                    draggingID: $draggingScriptID,
                                    ids: store.customScripts.map(\.id),
                                    onMove: { fromIndex, toIndex in
                                        withAnimation(.easeInOut(duration: 0.14)) {
                                            store.moveCustomScript(from: fromIndex, to: toIndex)
                                        }
                                    }
                                )
                            )
                    }
                }
                .padding(.vertical, 2)
            }
            .onDrop(of: [.plainText], delegate: DragCleanupDropDelegate(draggingID: $draggingScriptID))
        }

        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
            Text(t("ui_scripts_win_placeholder_tip"))
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func statusBadge(for record: ScriptExecutionRecord) -> some View {
        if record.isRunning {
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
                Text(t("ui_script_status_running"))
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundColor(.accentColor)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
        } else if record.isSuccess {
            HStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10))
                Text(t("ui_script_status_ok"))
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundColor(.green)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.green.opacity(0.14)))
        } else {
            HStack(spacing: 3) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 10))
                let codeStr = record.exitCode.map { "exit \($0)" } ?? t("ui_script_status_fail")
                Text("\(t("ui_script_status_fail")) · \(codeStr)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
            }
            .foregroundColor(.red)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.red.opacity(0.14)))
        }
    }

    @ViewBuilder
    private func scriptCard(for item: CustomScriptItem) -> some View {
        let latest = latestRecord(for: item)
        let isDragging = draggingScriptID == item.id
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if store.customScripts.count > 1 {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.secondary.opacity(0.65))
                        .frame(width: 14)
                }
                Toggle("", isOn: Binding(
                    get: { item.enabled },
                    set: { store.setCustomScriptItemEnabled(id: item.id, enabled: $0) }
                ))
                .toggleStyle(.checkbox)
                .labelsHidden()

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(item.enabled ? .primary : .secondary)
                        .lineLimit(1)
                    Text((item.path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 10.5).monospaced())
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                Spacer(minLength: 6)

                Button(action: {
                    let expanded = (item.path as NSString).expandingTildeInPath
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: expanded)])
                }) {
                    Image(systemName: "folder")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t("ui_reveal_in_finder"))

                Button(action: {
                    store.duplicateCustomScriptItem(id: item.id)
                }) {
                    Image(systemName: "plus.square.on.square")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t("ui_script_duplicate"))

                if let runningRec = latest, runningRec.isRunning {
                    Button(t("ui_script_stop_btn")) {
                        store.stopRunningScript(recordId: runningRec.id)
                    }
                    .controlSize(.small)
                    .foregroundColor(.red)
                } else {
                    Button(t("ui_test_script")) {
                        _ = store.testCustomScript(at: item.path, id: item.id)
                    }
                    .controlSize(.small)
                }

                Button(action: {
                    store.removeCustomScriptItem(id: item.id)
                }) {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t("ui_delete"))
            }

            TriggerEventChipsRow(selected: item.triggers) { ev in
                var next = item.triggers
                if next.contains(ev) {
                    next.remove(ev)
                } else {
                    next.insert(ev)
                }
                store.setCustomScriptItemTriggers(id: item.id, triggers: next)
            }
            .padding(.leading, 24)

            HStack(spacing: 6) {
                Text(t("ui_script_args_label"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                DebouncedTextField(
                    placeholder: t("ui_script_args_placeholder"),
                    value: item.arguments,
                    onCommit: { store.setCustomScriptItemArguments(id: item.id, arguments: $0) }
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11).monospaced())
                .help(t("ui_script_args_help"))
            }
            .padding(.leading, 24)

            HStack(spacing: 4) {
                Text(t("ui_script_insert_var"))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary.opacity(0.8))
                ForEach(placeholderTokens, id: \.self) { token in
                    Button(action: {
                        let sep = item.arguments.isEmpty || item.arguments.hasSuffix(" ") ? "" : " "
                        store.setCustomScriptItemArguments(id: item.id, arguments: item.arguments + sep + token)
                    }) {
                        Text(token)
                            .font(.system(size: 10).monospaced())
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                let isAdvOpen = expandedAdvancedIDs.contains(item.id)
                let hasAdvancedConfigured = item.useLoginShell || item.cooldownSeconds > 0 || item.timeoutSeconds != 120 || !item.customEnv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(action: {
                    if isAdvOpen {
                        expandedAdvancedIDs.remove(item.id)
                    } else {
                        expandedAdvancedIDs.insert(item.id)
                    }
                }) {
                    HStack(spacing: 3) {
                        Image(systemName: isAdvOpen ? "chevron.down" : "slider.horizontal.3")
                            .font(.system(size: 9.5))
                        Text(t("ui_script_advanced_btn"))
                            .font(.system(size: 10.5, weight: hasAdvancedConfigured ? .semibold : .regular))
                    }
                    .foregroundColor(hasAdvancedConfigured ? .accentColor : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(hasAdvancedConfigured ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 24)

            if expandedAdvancedIDs.contains(item.id) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 12) {
                        Toggle(t("ui_script_login_shell"), isOn: Binding(
                            get: { item.useLoginShell },
                            set: { store.setCustomScriptItemUseLoginShell(id: item.id, useLoginShell: $0) }
                        ))
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .font(.system(size: 11))

                        Spacer()

                        HStack(spacing: 4) {
                            Text(t("ui_script_timeout_label"))
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                            Picker("", selection: Binding(
                                get: { item.timeoutSeconds },
                                set: { store.setCustomScriptItemTimeout(id: item.id, timeoutSeconds: $0) }
                            )) {
                                Text(t("ui_script_no_limit")).tag(0)
                                Text("30s").tag(30)
                                Text("60s").tag(60)
                                Text("120s").tag(120)
                                Text("300s").tag(300)
                            }
                            .labelsHidden()
                            .controlSize(.mini)
                            .frame(width: AppPickerWidth.compact)
                        }

                        HStack(spacing: 4) {
                            Text(t("ui_script_cooldown_label"))
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                            Picker("", selection: Binding(
                                get: { item.cooldownSeconds },
                                set: { store.setCustomScriptItemCooldown(id: item.id, cooldownSeconds: $0) }
                            )) {
                                Text(t("ui_off")).tag(0)
                                Text("1m").tag(60)
                                Text("5m").tag(300)
                                Text("10m").tag(600)
                                Text("30m").tag(1800)
                                Text("60m").tag(3600)
                            }
                            .labelsHidden()
                            .controlSize(.mini)
                            .frame(width: AppPickerWidth.compact)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(t("ui_script_env_label"))
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                        DebouncedTextField(
                            placeholder: "KEY=VALUE; KEY2=VALUE2",
                            value: item.customEnv
                                .components(separatedBy: .newlines)
                                .map { $0.trimmingCharacters(in: .whitespaces) }
                                .filter { !$0.isEmpty }
                                .joined(separator: "; "),
                            onCommit: { raw in
                                let normalized = raw
                                    .components(separatedBy: CharacterSet(charactersIn: ";\n\r"))
                                    .map { $0.trimmingCharacters(in: .whitespaces) }
                                    .filter { !$0.isEmpty }
                                    .joined(separator: "\n")
                                store.setCustomScriptItemCustomEnv(id: item.id, customEnv: normalized)
                            }
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 10.5).monospaced())
                        .help(t("ui_script_env_help"))
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.035)))
                .padding(.leading, 24)
            }

            // Latest run visual status strip (click to open full output console)
            if let rec = latest {
                Button(action: {
                    inspectedRecordID = rec.id
                }) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            statusBadge(for: rec)
                            Text(localizedEventName(rec.eventLabel))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.primary.opacity(0.07)))
                            if let dur = rec.formattedDuration {
                                Text(dur)
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                            Text(Self.recordTimeFormatter.string(from: rec.startedAt))
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundColor(.secondary.opacity(0.8))
                            Spacer(minLength: 4)
                            HStack(spacing: 2) {
                                Text(t("ui_script_view_output"))
                                    .font(.system(size: 10.5, weight: .medium))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .foregroundColor(.accentColor)
                        }
                        let preview = rec.summaryLine
                        if !preview.isEmpty {
                            Text(preview)
                                .font(.system(size: 10.5).monospaced())
                                .foregroundColor(.primary.opacity(0.82))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                rec.isRunning ? Color.accentColor.opacity(0.35)
                                    : (rec.isSuccess ? Color.green.opacity(0.22) : Color.red.opacity(0.28)),
                                lineWidth: 0.75
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.leading, 24)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isDragging ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isDragging ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: isDragging ? 1.0 : 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .opacity(store.customScriptEnabled ? (isDragging ? 0.85 : 1.0) : 0.65)
    }

    @ViewBuilder
    private var executionHistoryContent: some View {
        if store.scriptExecutionHistory.isEmpty {
            VStack(spacing: 10) {
                Spacer(minLength: 24)
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 28))
                    .foregroundColor(.secondary.opacity(0.6))
                Text(t("ui_script_history_empty"))
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            if distinctHistoryScriptNames.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        filterChip(title: t("ui_script_filter_all"), active: historyFilterScriptName == nil) {
                            historyFilterScriptName = nil
                        }
                        ForEach(distinctHistoryScriptNames, id: \.self) { name in
                            filterChip(title: name, active: historyFilterScriptName == name) {
                                historyFilterScriptName = name
                            }
                        }
                    }
                }
            }

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(filteredHistory) { rec in
                        Button(action: {
                            inspectedRecordID = rec.id
                        }) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    statusBadge(for: rec)
                                    Text(rec.scriptName)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    if !rec.arguments.isEmpty {
                                        Text(rec.arguments.joined(separator: " "))
                                            .font(.system(size: 10).monospaced())
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                    Text(localizedEventName(rec.eventLabel))
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(.secondary)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                                    Spacer(minLength: 4)
                                    if let dur = rec.formattedDuration {
                                        Text(dur)
                                            .font(.system(size: 10.5).monospacedDigit())
                                            .foregroundColor(.secondary)
                                    }
                                    Text(Self.recordTimeFormatter.string(from: rec.startedAt))
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundColor(.secondary.opacity(0.8))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundColor(.secondary.opacity(0.7))
                                }

                                let preview = rec.summaryLine
                                Text(preview.isEmpty ? t("ui_script_output_empty_inline") : preview)
                                    .font(.system(size: 10.5).monospaced())
                                    .foregroundColor(preview.isEmpty ? .secondary.opacity(0.7) : .secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.primary.opacity(0.045))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private func filterChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                .foregroundColor(active ? .white : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(active ? Color.accentColor : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func outputDetailView(for rec: ScriptExecutionRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Toolbar: Back + Script name + Status + Copy
            HStack(spacing: 8) {
                Button(action: {
                    inspectedRecordID = nil
                }) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text(t("ui_back"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundColor(.accentColor)
                }
                .buttonStyle(.plain)

                Text(rec.scriptName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                statusBadge(for: rec)

                Spacer()

                if rec.isRunning {
                    Button(action: {
                        store.stopRunningScript(recordId: rec.id)
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 9.5))
                            Text(t("ui_script_stop_btn"))
                                .font(.system(size: 11))
                        }
                        .foregroundColor(.red)
                    }
                    .controlSize(.small)
                } else {
                    Button(action: {
                        store.rerunScriptRecord(recordId: rec.id)
                        if let newest = store.scriptExecutionHistory.first {
                            inspectedRecordID = newest.id
                        }
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10))
                            Text(t("ui_script_rerun_btn"))
                                .font(.system(size: 11))
                        }
                    }
                    .controlSize(.small)
                }

                Button(action: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rec.output, forType: .string)
                    copiedOutputRecordID = rec.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if copiedOutputRecordID == rec.id {
                            copiedOutputRecordID = nil
                        }
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: copiedOutputRecordID == rec.id ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5))
                        Text(copiedOutputRecordID == rec.id ? t("ui_copied") : t("ui_script_copy_output"))
                            .font(.system(size: 11))
                    }
                }
                .controlSize(.small)
                .disabled(rec.output.isEmpty)
            }

            // Metadata grid
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 14) {
                    metaItem(label: t("ui_script_meta_event"), value: localizedEventName(rec.eventLabel))
                    metaItem(label: t("ui_script_meta_time"), value: Self.recordTimeFormatter.string(from: rec.startedAt))
                    if let dur = rec.formattedDuration {
                        metaItem(label: t("ui_script_meta_duration"), value: dur)
                    }
                    if let code = rec.exitCode {
                        metaItem(label: t("ui_script_meta_exit"), value: "\(code)")
                    }
                    Spacer(minLength: 0)
                }
                if !rec.arguments.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Text(t("ui_script_args_label") + ":")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                        Text(rec.arguments.joined(separator: " "))
                            .font(.system(size: 10.5).monospaced())
                            .foregroundColor(.primary.opacity(0.9))
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )

            // Full scrollable terminal output console
            ScrollView([.vertical, .horizontal], showsIndicators: true) {
                Group {
                    if rec.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(rec.isRunning ? t("ui_script_waiting_output") : t("ui_script_output_empty"))
                            .font(.system(size: 11.5).monospaced())
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(rec.output)
                            .font(.system(size: 11.5).monospaced())
                            .foregroundColor(.primary.opacity(0.92))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.black.opacity(0.28))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
            )
        }
    }

    @ViewBuilder
    private func metaItem(label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(label + ":")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundColor(.primary)
        }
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
                if !store.customScriptEnabled {
                    store.setCustomScriptEnabled(true)
                }
            }
        }
    }
}

// MARK: - Standalone Event Push Notifications Manager Window

struct EventNotificationsManagerView: View {
    private enum NotifTab: Hashable {
        case channels
        case history
        case preferences
    }

    @ObservedObject var store: BLEUnlockUIStore
    @State private var selectedTab: NotifTab = .channels
    @State private var editingChannel: EventNotificationChannel? = nil
    @State private var isCreatingNew: Bool = false
    @State private var testingChannelIDs: Set<UUID> = []
    @State private var editorTesting: Bool = false
    @State private var editorTestResult: (ok: Bool, message: String)? = nil
    @State private var showEditorSecret: Bool = false
    @State private var draggingChannelID: UUID? = nil

    private static let recordTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df
    }()

    private func displayWidth(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { acc, scalar in
            acc + (scalar.isASCII ? 1 : 2)
        }
    }

    private var sortedProviders: [NotificationProviderKind] {
        NotificationProviderKind.allCases.sorted { a, b in
            let na = providerDisplayName(a)
            let nb = providerDisplayName(b)
            let wa = displayWidth(na)
            let wb = displayWidth(nb)
            if wa != wb { return wa < wb }
            if na.count != nb.count { return na.count < nb.count }
            return na.localizedStandardCompare(nb) == .orderedAscending
        }
    }

    private func providerDisplayName(_ p: NotificationProviderKind) -> String {
        switch p {
        case .bark: return "Bark"
        case .telegram: return "Telegram Bot"
        case .feishu: return t("ui_notif_provider_feishu")
        case .dingtalk: return t("ui_notif_provider_dingtalk")
        case .wecom: return t("ui_notif_provider_wecom")
        case .pushdeer: return "PushDeer"
        case .ntfy: return "ntfy"
        case .email: return t("ui_notif_provider_email")
        case .webhook: return t("ui_notif_provider_webhook")
        }
    }

    private func endpointLabel(for p: NotificationProviderKind) -> String {
        switch p {
        case .bark: return t("ui_notif_field_bark_url")
        case .telegram: return t("ui_notif_field_tg_api")
        case .feishu, .dingtalk, .wecom: return "Webhook URL"
        case .pushdeer: return t("ui_notif_field_server_url")
        case .ntfy: return t("ui_notif_field_ntfy_url")
        case .email: return t("ui_notif_field_smtp_server")
        case .webhook: return "Webhook URL"
        }
    }

    private func endpointPlaceholder(for p: NotificationProviderKind) -> String {
        switch p {
        case .bark: return "https://api.day.app/YOUR_DEVICE_KEY"
        case .telegram: return "https://api.telegram.org"
        case .feishu: return "https://open.feishu.cn/open-apis/bot/v2/hook/..."
        case .dingtalk: return "https://oapi.dingtalk.com/robot/send?access_token=..."
        case .wecom: return "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=..."
        case .pushdeer: return "https://api2.pushdeer.com/message/push"
        case .ntfy: return "https://ntfy.sh/bleunlock-alerts"
        case .email: return "smtp.qq.com:465"
        case .webhook: return "https://example.com/api/bleunlock-hook"
        }
    }

    private func tokenFieldMeta(for p: NotificationProviderKind) -> (label: String, placeholder: String)? {
        switch p {
        case .bark:
            return (t("ui_notif_field_bark_key"), t("ui_notif_field_bark_key_ph"))
        case .telegram:
            return ("Bot Token", "123456789:AAHxxxxxxxxxxxxxxxxxxxxxxxx")
        case .feishu:
            return (t("ui_notif_field_sign_secret"), t("ui_notif_field_optional_secret"))
        case .dingtalk:
            return (t("ui_notif_field_sign_secret"), t("ui_notif_field_dingtalk_secret_ph"))
        case .pushdeer:
            return ("PushKey", "PDUxxxxxxxxxxxxxxxxxxxxxxxx")
        case .ntfy:
            return ("Token", t("ui_notif_field_optional_token"))
        case .email:
            return (t("ui_notif_field_smtp_pass"), t("ui_notif_field_smtp_pass_ph"))
        case .webhook:
            return ("Auth Token", t("ui_notif_field_optional_token"))
        case .wecom:
            return nil
        }
    }

    private func targetFieldMeta(for p: NotificationProviderKind) -> (label: String, placeholder: String)? {
        switch p {
        case .bark:
            return (t("ui_notif_field_bark_group"), "BLEUnlock")
        case .telegram:
            return ("Chat ID", "123456789")
        case .email:
            return (t("ui_notif_field_smtp_to"), t("ui_notif_field_smtp_to_ph"))
        default:
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_notif_win_title"))
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(t("ui_notif_win_subtitle"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { store.eventNotificationsEnabled },
                    set: { store.setEventNotificationsEnabled($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .help(t("ui_event_notif_enable"))

                if editingChannel == nil {
                    NotificationProviderMenuButton(
                        providers: sortedProviders,
                        titleProvider: { providerDisplayName($0) },
                        pullsDownTitle: t("ui_notif_add_channel"),
                        pullsDownSymbol: "plus",
                        selected: nil,
                        onSelect: { beginCreating(provider: $0) }
                    )
                    .fixedSize()
                }
            }

            // Tab bar when not in channel editor
            if editingChannel == nil {
                HStack(spacing: 6) {
                    notifTabPill(
                        title: String(format: t("ui_notif_tab_channels"), store.eventNotificationChannels.count),
                        symbol: "bell.badge",
                        active: selectedTab == .channels
                    ) { selectedTab = .channels }
                    notifTabPill(
                        title: String(format: t("ui_notif_tab_history"), store.notificationDeliveryHistory.count),
                        symbol: "clock.arrow.circlepath",
                        active: selectedTab == .history
                    ) { selectedTab = .history }
                    notifTabPill(
                        title: t("ui_notif_tab_prefs"),
                        symbol: "moon.zzz",
                        active: selectedTab == .preferences
                    ) { selectedTab = .preferences }
                    Spacer()
                    if selectedTab == .history && !store.notificationDeliveryHistory.isEmpty {
                        Button(t("ui_clear_history")) {
                            store.clearNotificationDeliveryHistory()
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.accentColor)
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            if editingChannel != nil {
                channelEditorView
            } else if selectedTab == .history {
                deliveryHistoryView
            } else if selectedTab == .preferences {
                quietHoursAndTemplateView
            } else if store.eventNotificationChannels.isEmpty {
                VStack(spacing: 12) {
                    Spacer(minLength: 20)
                    Image(systemName: "bell.and.waves.left.and.right")
                        .font(.system(size: 30))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text(t("ui_notif_win_empty"))
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 8) {
                        let quickProviders: [NotificationProviderKind] = [.bark, .email, .feishu, .wecom, .telegram, .webhook].sorted { a, b in
                            let wa = displayWidth(providerDisplayName(a))
                            let wb = displayWidth(providerDisplayName(b))
                            if wa != wb { return wa < wb }
                            return providerDisplayName(a).localizedStandardCompare(providerDisplayName(b)) == .orderedAscending
                        }
                        ForEach(quickProviders, id: \.self) { provider in
                            Button(action: { beginCreating(provider: provider) }) {
                                HStack(spacing: 4) {
                                    Image(systemName: provider.symbolName)
                                        .font(.system(size: 10.5))
                                    Text(providerDisplayName(provider))
                                        .font(.system(size: 11))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(Color.primary.opacity(0.07))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Spacer(minLength: 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(store.eventNotificationChannels) { channel in
                            channelCard(for: channel)
                                .onDrag {
                                    draggingChannelID = channel.id
                                    return NSItemProvider(object: channel.id.uuidString as NSString)
                                }
                                .onDrop(
                                    of: [.plainText],
                                    delegate: ListReorderDropDelegate(
                                        targetID: channel.id,
                                        draggingID: $draggingChannelID,
                                        ids: store.eventNotificationChannels.map(\.id),
                                        onMove: { fromIndex, toIndex in
                                            withAnimation(.easeInOut(duration: 0.14)) {
                                                store.moveEventNotificationChannel(from: fromIndex, to: toIndex)
                                            }
                                        }
                                    )
                                )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onDrop(of: [.plainText], delegate: DragCleanupDropDelegate(draggingID: $draggingChannelID))
            }
        }
        .padding(18)
        .frame(minWidth: 520, minHeight: 400)
    }

    @ViewBuilder
    private func channelCard(for channel: EventNotificationChannel) -> some View {
        let isTesting = testingChannelIDs.contains(channel.id)
        let isDragging = draggingChannelID == channel.id
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if store.eventNotificationChannels.count > 1 {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.secondary.opacity(0.65))
                        .frame(width: 14)
                }
                Toggle("", isOn: Binding(
                    get: { channel.enabled },
                    set: { store.setEventNotificationChannelEnabled(id: channel.id, enabled: $0) }
                ))
                .toggleStyle(.checkbox)
                .labelsHidden()

                Image(systemName: channel.provider.symbolName)
                    .font(.system(size: 12.5))
                    .foregroundColor(channel.enabled ? .accentColor : .secondary)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(channel.effectiveDisplayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(channel.enabled ? .primary : .secondary)
                            .lineLimit(1)
                        Text(providerDisplayName(channel.provider))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                    if channel.provider == .email {
                        let recipient = channel.chatIDOrTarget.trimmingCharacters(in: .whitespacesAndNewlines)
                        let fallbackFrom = channel.smtpFromAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? channel.smtpUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                            : channel.smtpFromAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                        let targetSummary = recipient.isEmpty ? fallbackFrom : recipient
                        let subtitle = [channel.endpointURL, targetSummary].filter { !$0.isEmpty }.joined(separator: " → ")
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 10.5).monospaced())
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    } else if !channel.endpointURL.isEmpty {
                        Text(channel.endpointURL)
                            .font(.system(size: 10.5).monospaced())
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 6)

                if isTesting {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                } else {
                    Button(t("ui_notif_test_btn")) {
                        runQuickTest(channel)
                    }
                    .controlSize(.small)
                }

                Button(t("ui_edit")) {
                    beginEditing(channel)
                }
                .controlSize(.small)

                Button(action: {
                    store.removeEventNotificationChannel(id: channel.id)
                }) {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t("ui_delete"))
            }

            TriggerEventChipsRow(selected: channel.triggers) { ev in
                var next = channel.triggers
                if next.contains(ev) {
                    next.remove(ev)
                } else {
                    next.insert(ev)
                }
                store.setEventNotificationChannelTriggers(id: channel.id, triggers: next)
            }
            .padding(.leading, 24)

            if let status = store.notificationLastStatuses[channel.id] {
                HStack(spacing: 5) {
                    Image(systemName: status.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(status.ok ? .green : .orange)
                    Text(status.message)
                        .font(.system(size: 10.5).monospaced())
                        .foregroundColor(status.ok ? .secondary : .orange)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
                .padding(.leading, 24)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isDragging ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isDragging ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: isDragging ? 1.0 : 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .opacity(store.eventNotificationsEnabled ? (isDragging ? 0.85 : 1.0) : 0.65)
    }

    @ViewBuilder
    private var channelEditorView: some View {
        let draftBinding = Binding<EventNotificationChannel>(
            get: { editingChannel ?? EventNotificationChannel(name: "Bark", provider: .bark) },
            set: { editingChannel = $0 }
        )
        let draft = draftBinding.wrappedValue

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(isCreatingNew ? t("ui_notif_editor_new_title") : t("ui_notif_editor_edit_title"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    NotificationProviderMenuButton(
                        providers: sortedProviders,
                        titleProvider: { providerDisplayName($0) },
                        pullsDownTitle: nil,
                        pullsDownSymbol: nil,
                        selected: draft.provider,
                        onSelect: { newProvider in
                            var copy = draft
                            let oldDefault = providerDisplayName(copy.provider)
                            let oldURL = copy.provider.defaultEndpointURL
                            copy.provider = newProvider
                            if copy.name.isEmpty || copy.name == oldDefault || copy.name == copy.provider.defaultDisplayName {
                                copy.name = providerDisplayName(newProvider)
                            }
                            if copy.endpointURL.isEmpty || copy.endpointURL == oldURL {
                                copy.endpointURL = newProvider.defaultEndpointURL
                            }
                            editingChannel = copy
                            editorTestResult = nil
                        }
                    )
                    .frame(width: 160)
                }

                VStack(spacing: 0) {
                    editorRow(label: t("ui_notif_field_name")) {
                        TextField(providerDisplayName(draft.provider), text: draftBinding.name)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                    }
                    SettingsRowDivider()
                    editorRow(label: endpointLabel(for: draft.provider)) {
                        TextField(endpointPlaceholder(for: draft.provider), text: draftBinding.endpointURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12).monospaced())
                    }
                    if draft.provider == .email {
                        HStack(spacing: 5) {
                            Text(t("ui_notif_smtp_presets"))
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .frame(width: 88, alignment: .leading)
                            let presets: [(label: String, host: String, sec: String)] = [
                                ("QQ", "smtp.qq.com:465", "ssl"),
                                ("163", "smtp.163.com:465", "ssl"),
                                ("Gmail", "smtp.gmail.com:587", "starttls"),
                                ("iCloud", "smtp.mail.me.com:587", "starttls"),
                                ("Outlook", "smtp.office365.com:587", "starttls")
                            ]
                            ForEach(presets, id: \.label) { preset in
                                Button(action: {
                                    var copy = draft
                                    copy.endpointURL = preset.host
                                    copy.smtpSecurity = preset.sec
                                    editingChannel = copy
                                }) {
                                    Text(preset.label)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundColor(draft.endpointURL.caseInsensitiveCompare(preset.host) == .orderedSame ? .accentColor : .secondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .fill(draft.endpointURL.caseInsensitiveCompare(preset.host) == .orderedSame
                                                      ? Color.accentColor.opacity(0.14)
                                                      : Color.primary.opacity(0.06))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                        SettingsRowDivider()
                        editorRow(label: t("ui_notif_field_smtp_security")) {
                            Picker("", selection: draftBinding.smtpSecurity) {
                                Text(t("ui_notif_smtp_sec_auto")).tag("auto")
                                Text("SSL/TLS (465)").tag("ssl")
                                Text("STARTTLS (587)").tag("starttls")
                                Text(t("ui_notif_smtp_sec_none")).tag("none")
                            }
                            .labelsHidden()
                            .frame(width: 170)
                            Spacer()
                        }
                        SettingsRowDivider()
                        editorRow(label: t("ui_notif_field_smtp_user")) {
                            TextField("you@example.com", text: draftBinding.smtpUsername)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12).monospaced())
                        }
                    }
                    if let tok = tokenFieldMeta(for: draft.provider) {
                        SettingsRowDivider()
                        editorRow(label: tok.label) {
                            HStack(spacing: 6) {
                                Group {
                                    if showEditorSecret {
                                        TextField(tok.placeholder, text: draftBinding.tokenOrKey)
                                    } else {
                                        SecureField(tok.placeholder, text: draftBinding.tokenOrKey)
                                    }
                                }
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12).monospaced())

                                Button(action: { showEditorSecret.toggle() }) {
                                    Image(systemName: showEditorSecret ? "eye.slash" : "eye")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if let tgt = targetFieldMeta(for: draft.provider) {
                        SettingsRowDivider()
                        editorRow(label: tgt.label) {
                            TextField(tgt.placeholder, text: draftBinding.chatIDOrTarget)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                        }
                    }
                    if draft.provider == .email {
                        SettingsRowDivider()
                        editorRow(label: t("ui_notif_field_smtp_from")) {
                            TextField(t("ui_notif_field_smtp_from_ph"), text: draftBinding.smtpFromAddress)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12).monospaced())
                        }
                    }
                    if draft.provider == .bark {
                        SettingsRowDivider()
                        editorRow(label: t("ui_notif_bark_level")) {
                            Picker("", selection: draftBinding.barkLevel) {
                                Text(t("ui_notif_bark_level_auto")).tag("auto")
                                Text(t("ui_notif_bark_level_active")).tag("active")
                                Text(t("ui_notif_bark_level_sensitive")).tag("timeSensitive")
                                Text(t("ui_notif_bark_level_passive")).tag("passive")
                            }
                            .labelsHidden()
                            .frame(width: AppPickerWidth.standard)
                            Spacer()
                        }
                        SettingsRowDivider()
                        editorRow(label: t("ui_notif_bark_sound")) {
                            TextField(t("ui_notif_bark_sound_ph"), text: draftBinding.barkSound)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                        }
                        SettingsRowDivider()
                        editorRow(label: t("ui_notif_bark_icon")) {
                            TextField(t("ui_notif_bark_icon_ph"), text: draftBinding.barkIcon)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12).monospaced())
                        }
                        SettingsRowDivider()
                        HStack {
                            Text(t("ui_notif_bark_archive"))
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                            Spacer()
                            Toggle("", isOn: draftBinding.barkArchive)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                    }
                    SettingsRowDivider()
                    HStack {
                        TriggerEventChipsRow(selected: draft.triggers) { ev in
                            var copy = draft
                            if copy.triggers.contains(ev) {
                                copy.triggers.remove(ev)
                            } else {
                                copy.triggers.insert(ev)
                            }
                            editingChannel = copy
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    SettingsRowDivider()
                    HStack {
                        Text(t("ui_webdav_allow_insecure_ssl"))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        Spacer()
                        Toggle("", isOn: draftBinding.allowInsecureSSL)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )

                if editorTesting {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                        Text(t("ui_notif_sending_test"))
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                } else if let res = editorTestResult {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: res.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(res.ok ? .green : .orange)
                            .padding(.top, 1.5)
                        Text(res.message)
                            .font(.system(size: 11.5))
                            .foregroundColor(res.ok ? .primary : .orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }

                HStack(spacing: 8) {
                    Button(t("ui_notif_test_btn")) {
                        runEditorTest(draft)
                    }
                    .disabled(editorTesting)

                    Spacer()

                    Button(t("cancel")) {
                        editingChannel = nil
                        editorTestResult = nil
                    }

                    Button(t("save")) {
                        var toSave = draft
                        toSave.name = toSave.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if toSave.name.isEmpty {
                            toSave.name = providerDisplayName(toSave.provider)
                        }
                        toSave.endpointURL = toSave.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
                        toSave.tokenOrKey = toSave.tokenOrKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        toSave.chatIDOrTarget = toSave.chatIDOrTarget.trimmingCharacters(in: .whitespacesAndNewlines)
                        toSave.barkSound = toSave.barkSound.trimmingCharacters(in: .whitespacesAndNewlines)
                        toSave.barkIcon = toSave.barkIcon.trimmingCharacters(in: .whitespacesAndNewlines)
                        toSave.smtpUsername = toSave.smtpUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                        toSave.smtpFromAddress = toSave.smtpFromAddress.trimmingCharacters(in: .whitespacesAndNewlines)

                        // Validate channel configuration before saving
                        if case .failure(let err) = EventNotificationClient.validateConfig(for: toSave) {
                            editorTestResult = (false, err.localizedDescription)
                            return
                        }

                        store.upsertEventNotificationChannel(toSave)
                        if !store.eventNotificationsEnabled {
                            store.setEventNotificationsEnabled(true)
                        }
                        editingChannel = nil
                        editorTestResult = nil
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 2)
            }
        }
    }

    @ViewBuilder
    private func notifTabPill(title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
            }
            .foregroundColor(active ? .white : .primary.opacity(0.82))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(active ? Color.accentColor : Color.primary.opacity(0.07)))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var deliveryHistoryView: some View {
        if store.notificationDeliveryHistory.isEmpty {
            VStack(spacing: 10) {
                Spacer(minLength: 24)
                Image(systemName: "tray")
                    .font(.system(size: 28))
                    .foregroundColor(.secondary.opacity(0.6))
                Text(t("ui_notif_history_empty"))
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(store.notificationDeliveryHistory) { rec in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Image(systemName: rec.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                    .foregroundColor(rec.succeeded ? .green : .orange)
                                Text(rec.channelName)
                                    .font(.system(size: 12, weight: .semibold))
                                Text(providerDisplayName(rec.provider))
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                                Text(rec.event)
                                    .font(.system(size: 9.5, weight: .medium).monospaced())
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text(Self.recordTimeFormatter.string(from: rec.date))
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundColor(.secondary)
                                if !rec.succeeded && store.eventNotificationChannels.contains(where: { $0.id == rec.channelId }) {
                                    Button(t("ui_notif_retry_btn")) {
                                        store.retryNotificationDelivery(recordId: rec.id)
                                    }
                                    .controlSize(.mini)
                                }
                            }
                            Text(rec.statusMessage)
                                .font(.system(size: 10.5).monospaced())
                                .foregroundColor(rec.succeeded ? .secondary : .orange)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.045)))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var quietHoursAndTemplateView: some View {
        let qh = store.notificationQuietHours
        let tpl = store.notificationTemplate
        let templateTokens = ["{event}", "{event_name}", "{device}", "{rssi}", "{host}", "{time}"]
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Quiet Hours section
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("ui_notif_quiet_title"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)
                    VStack(spacing: 0) {
                        HStack {
                            Text(t("ui_notif_quiet_enable"))
                                .font(.system(size: 12.5))
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { qh.enabled },
                                set: { var copy = qh; copy.enabled = $0; store.setNotificationQuietHours(copy) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        if qh.enabled {
                            SettingsRowDivider()
                            let halfHourSlots = Array(stride(from: 0, to: 24 * 60, by: 30))
                            HStack(spacing: 10) {
                                Text(t("ui_notif_quiet_range"))
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Picker("", selection: Binding(
                                    get: { (qh.startHour * 60) + (qh.startMinute >= 30 ? 30 : 0) },
                                    set: { mins in
                                        var copy = qh
                                        copy.startHour = mins / 60
                                        copy.startMinute = mins % 60
                                        store.setNotificationQuietHours(copy)
                                    }
                                )) {
                                    ForEach(halfHourSlots, id: \.self) { m in
                                        Text(String(format: "%02d:%02d", m / 60, m % 60)).tag(m)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 82)
                                Text("–").foregroundColor(.secondary)
                                Picker("", selection: Binding(
                                    get: { (qh.endHour * 60) + (qh.endMinute >= 30 ? 30 : 0) },
                                    set: { mins in
                                        var copy = qh
                                        copy.endHour = mins / 60
                                        copy.endMinute = mins % 60
                                        store.setNotificationQuietHours(copy)
                                    }
                                )) {
                                    ForEach(halfHourSlots, id: \.self) { m in
                                        Text(String(format: "%02d:%02d", m / 60, m % 60)).tag(m)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 82)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)

                            SettingsRowDivider()
                            HStack {
                                Text(t("ui_notif_quiet_urgent_bypass"))
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { qh.allowUrgentBypass },
                                    set: { var copy = qh; copy.allowUrgentBypass = $0; store.setNotificationQuietHours(copy) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                }

                // Custom message template section
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(t("ui_notif_template_title"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        if !tpl.titleTemplate.isEmpty || !tpl.bodyTemplate.isEmpty {
                            Button(t("ui_notif_template_reset")) {
                                store.setNotificationTemplate(.defaultTemplate)
                            }
                            .font(.system(size: 11))
                            .buttonStyle(.plain)
                            .foregroundColor(.accentColor)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(t("ui_notif_template_title_field"))
                                .font(.system(size: 11.5))
                                .frame(width: 68, alignment: .leading)
                            DebouncedTextField(
                                placeholder: "BLEUnlock · {event_name}",
                                value: tpl.titleTemplate,
                                onCommit: {
                                    var copy = store.notificationTemplate
                                    copy.titleTemplate = $0
                                    store.setNotificationTemplate(copy)
                                }
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5).monospaced())
                        }
                        HStack(spacing: 8) {
                            Text(t("ui_notif_template_body_field"))
                                .font(.system(size: 11.5))
                                .frame(width: 68, alignment: .leading)
                            DebouncedTextField(
                                placeholder: "{device} ({rssi}) · {host} · {time}",
                                value: tpl.bodyTemplate,
                                onCommit: {
                                    var copy = store.notificationTemplate
                                    copy.bodyTemplate = $0
                                    store.setNotificationTemplate(copy)
                                }
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5).monospaced())
                        }
                        HStack(spacing: 4) {
                            Text(t("ui_script_insert_var"))
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                            ForEach(templateTokens, id: \.self) { tok in
                                Button(action: {
                                    var copy = store.notificationTemplate
                                    let sep = copy.bodyTemplate.isEmpty || copy.bodyTemplate.hasSuffix(" ") ? "" : " "
                                    copy.bodyTemplate += sep + tok
                                    store.setNotificationTemplate(copy)
                                }) {
                                    Text(tok)
                                        .font(.system(size: 10).monospaced())
                                        .foregroundColor(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(11)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                }
            }
        }
    }

    private func editorRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .frame(width: 88, alignment: .leading)
            content()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func beginCreating(provider: NotificationProviderKind) {
        isCreatingNew = true
        showEditorSecret = false
        editorTestResult = nil
        editingChannel = EventNotificationChannel(
            name: providerDisplayName(provider),
            provider: provider,
            enabled: true,
            endpointURL: provider.defaultEndpointURL,
            tokenOrKey: "",
            chatIDOrTarget: provider == .bark ? "BLEUnlock" : "",
            triggers: ScriptTriggerEvent.allSet,
            allowInsecureSSL: false
        )
    }

    private func beginEditing(_ channel: EventNotificationChannel) {
        isCreatingNew = false
        showEditorSecret = false
        editorTestResult = nil
        editingChannel = channel
    }

    private func runQuickTest(_ channel: EventNotificationChannel) {
        testingChannelIDs.insert(channel.id)
        store.testEventNotificationChannel(channel) { _ in
            testingChannelIDs.remove(channel.id)
        }
    }

    private func runEditorTest(_ draft: EventNotificationChannel) {
        editorTesting = true
        editorTestResult = nil
        store.testEventNotificationChannel(draft) { result in
            editorTesting = false
            switch result {
            case .success(let code):
                let key = draft.provider == .email ? "ui_notif_test_ok_smtp" : "ui_notif_test_ok"
                editorTestResult = (true, String(format: t(key), code))
            case .failure(let err):
                editorTestResult = (false, err.localizedDescription)
            }
        }
    }
}

/// Native AppKit `NSPopUpButton` wrapper that reliably renders SF Symbol icons
/// on every menu item across all macOS 12+ versions (where SwiftUI `Menu` strips `Label` icons).
private struct NotificationProviderMenuButton: NSViewRepresentable {
    let providers: [NotificationProviderKind]
    let titleProvider: (NotificationProviderKind) -> String
    let pullsDownTitle: String?
    let pullsDownSymbol: String?
    let selected: NotificationProviderKind?
    let onSelect: (NotificationProviderKind) -> Void

    final class Coordinator: NSObject {
        var onSelect: (NotificationProviderKind) -> Void
        var cachedSignature: [String] = []

        init(onSelect: @escaping (NotificationProviderKind) -> Void) {
            self.onSelect = onSelect
        }

        @objc func didSelectItem(_ sender: NSPopUpButton) {
            guard let item = sender.selectedItem,
                  let provider = item.representedObject as? NotificationProviderKind else {
                return
            }
            onSelect(provider)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let pullsDown = (pullsDownTitle != nil)
        let button = NSPopUpButton(frame: .zero, pullsDown: pullsDown)
        button.controlSize = .small
        button.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        button.target = context.coordinator
        button.action = #selector(Coordinator.didSelectItem(_:))
        button.setContentHuggingPriority(.required, for: .vertical)
        if pullsDown {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        rebuildMenuIfNeeded(button, coordinator: context.coordinator)
        return button
    }

    func updateNSView(_ nsView: NSPopUpButton, context: Context) {
        context.coordinator.onSelect = onSelect
        rebuildMenuIfNeeded(nsView, coordinator: context.coordinator)
        if let selected, pullsDownTitle == nil {
            if let idx = nsView.itemArray.firstIndex(where: { ($0.representedObject as? NotificationProviderKind) == selected }),
               nsView.indexOfSelectedItem != idx {
                nsView.selectItem(at: idx)
            }
        }
    }

    private func symbolImage(_ name: String, pointSize: CGFloat, weight: NSFont.Weight) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let img = base.withSymbolConfiguration(cfg) ?? base
        img.isTemplate = true
        return img
    }

    private func rebuildMenuIfNeeded(_ button: NSPopUpButton, coordinator: Coordinator) {
        let signature = [pullsDownTitle ?? "", pullsDownSymbol ?? ""] + providers.map { "\($0.rawValue):\(titleProvider($0))" }
        guard coordinator.cachedSignature != signature else { return }
        coordinator.cachedSignature = signature

        let menu = NSMenu()
        if let title = pullsDownTitle {
            let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            if let sym = pullsDownSymbol {
                header.image = symbolImage(sym, pointSize: 11, weight: .medium)
            }
            menu.addItem(header)
        }
        for provider in providers {
            let item = NSMenuItem(title: titleProvider(provider), action: nil, keyEquivalent: "")
            item.representedObject = provider
            item.image = symbolImage(provider.symbolName, pointSize: 13, weight: .regular)
            menu.addItem(item)
        }
        button.menu = menu
        if let selected, pullsDownTitle == nil,
           let idx = button.itemArray.firstIndex(where: { ($0.representedObject as? NotificationProviderKind) == selected }) {
            button.selectItem(at: idx)
        }
    }
}

