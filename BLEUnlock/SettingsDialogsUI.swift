import Cocoa
import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

// MARK: - Quick Actions Customization Window

struct QuickActionsEditorView: View {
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

struct PasswordEditorView: View {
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

struct AboutView: View {
    private enum UpdatePillState: Equatable {
        case idle
        case checking
        case upToDate
    }

    @ObservedObject var store: BLEUnlockUIStore
    let versionString: String
    var onCheckUpdates: (@escaping (UpdateCheckResult?) -> Void) -> Void
    var onClose: () -> Void

    @State private var hoveringVersion = false
    @State private var pillState: UpdatePillState = .idle
    @State private var statusGeneration: Int = 0

    private var versionTooltip: String {
        if pillState == .upToDate {
            return t("update_up_to_date")
        }
        if store.hasPendingUpdate {
            return "\(t("notification_update_available")) · \(t("ui_about_click_to_check_updates"))"
        }
        return t("ui_about_click_to_check_updates")
    }

    private var pillBackground: Color {
        switch pillState {
        case .upToDate:
            return Color.green.opacity(hoveringVersion ? 0.20 : 0.14)
        case .idle, .checking:
            if store.hasPendingUpdate {
                return Color.accentColor.opacity(hoveringVersion ? 0.20 : 0.12)
            }
            return Color.primary.opacity(hoveringVersion ? 0.11 : 0.065)
        }
    }

    private var pillBorder: Color {
        switch pillState {
        case .upToDate:
            return Color.green.opacity(hoveringVersion ? 0.45 : 0.30)
        case .idle, .checking:
            if store.hasPendingUpdate {
                return Color.accentColor.opacity(hoveringVersion ? 0.45 : 0.28)
            }
            return Color.primary.opacity(hoveringVersion ? 0.18 : 0.09)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 62, height: 62)
                    .blur(radius: 16)
                if let icon = NSImage(named: NSImage.applicationIconName) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 72, height: 72)
                        .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 4)
                }
            }

            Text("BLEUnlock")
                .font(.system(size: 19, weight: .bold))
                .tracking(-0.2)
                .padding(.top, 11)

            Button(action: triggerUpdateCheck) {
                HStack(spacing: 5) {
                    switch pillState {
                    case .checking:
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.72)
                            .frame(width: 11, height: 11)
                        Text(versionString)
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundColor(.secondary)
                    case .upToDate:
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.green)
                        Text(t("ui_about_up_to_date_pill"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.green)
                    case .idle:
                        if store.hasPendingUpdate {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                        }
                        Text(versionString)
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundColor(
                                store.hasPendingUpdate
                                    ? .accentColor
                                    : (hoveringVersion ? .primary : .secondary)
                            )
                        Image(systemName: store.hasPendingUpdate ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(
                                store.hasPendingUpdate || hoveringVersion
                                    ? .accentColor
                                    : .secondary.opacity(0.75)
                            )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(pillBackground))
                .overlay(Capsule().strokeBorder(pillBorder, lineWidth: 0.75))
                .contentShape(Capsule())
                .animation(.easeInOut(duration: 0.18), value: pillState)
            }
            .buttonStyle(.plain)
            .disabled(pillState == .checking)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.15)) {
                    hoveringVersion = hovering
                }
            }
            .help(versionTooltip)
            .padding(.top, 7)

            Text(t("ui_about_tagline"))
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                AboutLinkRow(
                    symbol: "globe",
                    title: t("ui_about_homepage"),
                    url: RepositoryLinks.homepage
                )
                SettingsRowDivider()
                    .padding(.leading, 44)
                AboutLinkRow(
                    symbol: "doc.text",
                    title: t("open_releases"),
                    url: RepositoryLinks.releases
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
            )
            .padding(.top, 18)
        }
        .padding(.top, 28)
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .frame(width: 320)
        .ignoresSafeArea(.container, edges: .top)
        .background(
            Button(action: onClose) {
                EmptyView()
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .frame(width: 0, height: 0)
            .opacity(0)
        )
    }

    private func triggerUpdateCheck() {
        guard pillState != .checking else { return }
        statusGeneration += 1
        let gen = statusGeneration
        withAnimation(.easeInOut(duration: 0.15)) {
            pillState = .checking
        }
        onCheckUpdates { result in
            guard statusGeneration == gen else { return }
            if case .upToDate = result {
                withAnimation(.easeInOut(duration: 0.18)) {
                    pillState = .upToDate
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                    guard statusGeneration == gen else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        pillState = .idle
                    }
                }
            } else {
                withAnimation(.easeInOut(duration: 0.18)) {
                    pillState = .idle
                }
            }
        }
    }
}

private struct AboutLinkRow: View {
    let symbol: String
    let title: String
    let url: URL

    @State private var isHovering = false

    var body: some View {
        Button(action: {
            NSWorkspace.shared.open(url)
        }) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(isHovering ? 0.18 : 0.12))
                        .frame(width: 24, height: 24)
                    Image(systemName: symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.primary)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(isHovering ? .primary.opacity(0.85) : .secondary.opacity(0.65))
                    .offset(x: isHovering ? 1 : 0, y: isHovering ? -1 : 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(isHovering ? 0.06 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
    }
}

// MARK: - In-App Update Installer Dialog

final class UpdateInstallerStore: ObservableObject {
    let currentVersion: String
    @Published var package: UpdatePackage
    @Published var state: AppUpdateInstallState = .idle

    private var installer: AppUpdateInstaller?
    private let onReadyToTerminate: () -> Void

    init(
        currentVersion: String,
        package: UpdatePackage,
        onReadyToTerminate: @escaping () -> Void
    ) {
        self.currentVersion = currentVersion
        self.package = package
        self.onReadyToTerminate = onReadyToTerminate
    }

    var canReplacePackage: Bool {
        switch state {
        case .idle, .failed, .cancelled:
            return true
        case .downloading, .verifyingChecksum, .extracting, .confirmingSignatureChange, .installing:
            return false
        }
    }

    var isBusy: Bool {
        switch state {
        case .downloading, .verifyingChecksum, .extracting, .installing:
            return true
        case .idle, .confirmingSignatureChange, .failed, .cancelled:
            return false
        }
    }

    var canCancel: Bool {
        switch state {
        case .downloading, .verifyingChecksum, .extracting, .confirmingSignatureChange:
            return true
        case .idle, .installing, .failed, .cancelled:
            return false
        }
    }

    func updatePackage(_ newPackage: UpdatePackage) {
        package = newPackage
        state = .idle
    }

    func startInstall() {
        guard let downloadURL = package.downloadURL else {
            NSWorkspace.shared.open(package.releaseURL)
            return
        }
        guard !isBusy else { return }

        let runner = AppUpdateInstaller()
        self.installer = runner
        runner.startInstall(
            downloadURL: downloadURL,
            sha256URL: package.sha256URL,
            onStateChange: { [weak self] newState in
                self?.state = newState
            },
            onReadyToTerminate: { [weak self] in
                self?.onReadyToTerminate()
            }
        )
    }

    func confirmSignatureChangeAndInstall() {
        installer?.confirmInstallAfterSignatureWarning()
    }

    func cancelIfActive() {
        guard canCancel else { return }
        installer?.cancel()
        installer = nil
    }
}

struct UpdateInstallerView: View {
    @ObservedObject var store: UpdateInstallerStore
    var onLayoutChange: () -> Void
    var onClose: () -> Void

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useKB, .useMB, .useGB]
        f.countStyle = .file
        return f
    }()

    private var normalizedTargetVersion: String {
        let v = store.package.version.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.hasPrefix("v") || v.hasPrefix("V") ? v : "v\(v)"
    }

    private var downloadFraction: Double? {
        guard case .downloading(let received, let total) = store.state, total > 0 else {
            return nil
        }
        return min(max(Double(received) / Double(total), 0), 1)
    }

    private var downloadDetailText: String? {
        guard case .downloading(let received, let total) = store.state else {
            return nil
        }
        let receivedText = Self.byteFormatter.string(fromByteCount: received)
        if total > 0 {
            let totalText = Self.byteFormatter.string(fromByteCount: total)
            let percent = Int((min(max(Double(received) / Double(total), 0), 1) * 100).rounded())
            return "\(receivedText) / \(totalText) · \(percent)%"
        }
        return received > 0 ? receivedText : nil
    }

    private var busyStatusLabel: String {
        switch store.state {
        case .downloading:
            return t("ui_update_status_downloading")
        case .verifyingChecksum:
            return t("ui_update_status_verifying")
        case .extracting:
            return t("ui_update_status_extracting")
        case .installing:
            return t("ui_update_status_installing")
        default:
            return ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if let icon = NSImage(named: NSImage.applicationIconName) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 52, height: 52)
                        .shadow(color: Color.black.opacity(0.22), radius: 8, x: 0, y: 3)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(t("update_available_title"))
                        .font(.system(size: 16, weight: .bold))
                    HStack(spacing: 6) {
                        if !store.currentVersion.isEmpty {
                            Text(store.currentVersion)
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundColor(.secondary)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(.secondary.opacity(0.75))
                        }
                        Text(normalizedTargetVersion)
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule().fill(Color.accentColor.opacity(0.14))
                            )
                    }
                    if store.package.sha256URL != nil {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.shield")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.green)
                            Text(t("ui_update_sha256_verified_hint"))
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if let notes = store.package.releaseNotes, !notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("ui_update_release_notes"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    ScrollView {
                        Text(notes)
                            .font(.system(size: 11.5))
                            .foregroundColor(.primary.opacity(0.9))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(10)
                    }
                    .frame(maxHeight: 140)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )
                }
            }

            if store.isBusy {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(busyStatusLabel)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.primary)
                        Spacer(minLength: 6)
                        if let detail = downloadDetailText {
                            Text(detail)
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                    }
                    if let fraction = downloadFraction {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                }
                .padding(11)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
            } else if case .confirmingSignatureChange(let detail) = store.state {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 14))
                        .foregroundColor(.orange)
                        .padding(.top, 1)
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.orange.opacity(0.11))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.30), lineWidth: 0.75)
                )
            } else if case .failed(let message) = store.state {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(.orange)
                        .padding(.top, 1)
                    Text(message)
                        .font(.system(size: 11.5))
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.75)
                )
            }

            footerButtons
                .padding(.top, 2)
        }
        .padding(.top, 28)
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
        .frame(width: 400)
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: store.state) { newState in
            // Avoid re-running full AppKit layoutSubtreeIfNeeded() on every byte chunk while downloading.
            if case .downloading(let received, _) = newState, received > 0 { return }
            onLayoutChange()
        }
        .onChange(of: store.package) { _ in
            onLayoutChange()
        }
    }

    @ViewBuilder
    private var footerButtons: some View {
        switch store.state {
        case .idle, .cancelled:
            HStack(spacing: 8) {
                Button(t("open_releases")) {
                    NSWorkspace.shared.open(store.package.releaseURL)
                }
                .controlSize(.regular)

                Spacer()

                Button(t("ui_update_later")) {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)

                if store.package.downloadURL != nil {
                    Button(t("ui_update_install_now")) {
                        store.startInstall()
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button(t("open_releases")) {
                        NSWorkspace.shared.open(store.package.releaseURL)
                        onClose()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        case .downloading, .verifyingChecksum, .extracting:
            HStack {
                Spacer()
                Button(t("cancel")) {
                    store.cancelIfActive()
                }
                .keyboardShortcut(.cancelAction)
            }
        case .confirmingSignatureChange:
            HStack(spacing: 8) {
                Spacer()
                Button(t("cancel")) {
                    store.cancelIfActive()
                }
                .keyboardShortcut(.cancelAction)
                Button(t("ui_update_continue_install")) {
                    store.confirmSignatureChangeAndInstall()
                }
                .keyboardShortcut(.defaultAction)
            }
        case .installing:
            HStack {
                Spacer()
                Button(t("ui_update_restarting_btn")) {}
                    .disabled(true)
            }
        case .failed:
            HStack(spacing: 8) {
                Button(t("ui_update_download_in_browser")) {
                    NSWorkspace.shared.open(store.package.downloadURL ?? store.package.releaseURL)
                }
                Spacer()
                Button(t("ui_close")) {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
                Button(t("ui_update_retry")) {
                    store.startInstall()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}


// MARK: - URL Scheme Integration Guide Dialog

struct URLSchemeGuideView: View {
    private struct CommandEntry: Identifiable {
        var id: String { url }
        let url: String
        let descKey: String
    }

    @State private var copiedURL: String? = nil

    private var sections: [(titleKey: String, items: [CommandEntry])] {
        [
            (
                "ui_url_guide_sec_control",
                [
                    CommandEntry(url: "bleunlock://lock", descKey: "ui_url_cmd_lock"),
                    CommandEntry(url: "bleunlock://pause?minutes=30", descKey: "ui_url_cmd_pause"),
                    CommandEntry(url: "bleunlock://resume", descKey: "ui_url_cmd_resume"),
                    CommandEntry(url: "bleunlock://toggle-pause", descKey: "ui_url_cmd_toggle_pause"),
                    CommandEntry(url: "bleunlock://passive?on=1", descKey: "ui_url_cmd_passive"),
                ]
            ),
            (
                "ui_url_guide_sec_automation",
                [
                    CommandEntry(url: "bleunlock://run-script?name=sync.sh", descKey: "ui_url_cmd_run_script"),
                    CommandEntry(url: "bleunlock://profile?name=Office", descKey: "ui_url_cmd_profile"),
                    CommandEntry(url: "bleunlock://webdav-backup", descKey: "ui_url_cmd_webdav"),
                    CommandEntry(url: "bleunlock://status", descKey: "ui_url_cmd_status"),
                ]
            ),
            (
                "ui_url_guide_sec_windows",
                [
                    CommandEntry(url: "bleunlock://toggle", descKey: "ui_url_cmd_toggle"),
                    CommandEntry(url: "bleunlock://settings", descKey: "ui_url_cmd_settings"),
                    CommandEntry(url: "bleunlock://calibrate", descKey: "ui_url_cmd_calibrate"),
                    CommandEntry(url: "bleunlock://logs", descKey: "ui_url_cmd_logs"),
                    CommandEntry(url: "bleunlock://events", descKey: "ui_url_cmd_events"),
                    CommandEntry(url: "bleunlock://scripts", descKey: "ui_url_cmd_scripts"),
                    CommandEntry(url: "bleunlock://notifications", descKey: "ui_url_cmd_notifications"),
                ]
            ),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: "link.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_url_scheme_row"))
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(t("ui_url_guide_subtitle"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(sections, id: \.titleKey) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(t(section.titleKey))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 4)

                            VStack(spacing: 0) {
                                ForEach(Array(section.items.enumerated()), id: \.element.id) { idx, item in
                                    if idx > 0 {
                                        SettingsRowDivider()
                                    }
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.url)
                                                .font(.system(size: 11.5, weight: .medium).monospaced())
                                                .foregroundColor(.primary)
                                                .textSelection(.enabled)
                                            Text(t(item.descKey))
                                                .font(.system(size: 10.5))
                                                .foregroundColor(.secondary)
                                        }
                                        Spacer(minLength: 6)
                                        copyPillButton(value: item.url)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                }
                            }
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(18)
        .frame(minWidth: 500, minHeight: 420)
    }

    private func copyPillButton(value: String) -> some View {
        let isCopied = copiedURL == value
        return Button(action: {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copiedURL = value
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                if copiedURL == value {
                    copiedURL = nil
                }
            }
        }) {
            HStack(spacing: 3.5) {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10))
                Text(isCopied ? t("ui_copied") : t("ui_copy"))
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundColor(isCopied ? .green : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isCopied ? Color.green.opacity(0.14) : Color.primary.opacity(0.06))
            )
        }
        .buttonStyle(.plain)
    }
}


// MARK: - Centered Factory Reset Confirmation Dialog

struct FactoryResetConfirmView: View {
    var onCancel: () -> Void
    var onConfirm: (_ clearKeychain: Bool) -> Void

    @State private var clearKeychain: Bool = false

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.red.opacity(0.15))
                    .frame(width: 44, height: 44)
                Image(systemName: "arrow.counterclockwise.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(.red)
            }
            .padding(.top, 4)

            VStack(spacing: 6) {
                Text(t("ui_factory_reset_confirm_title"))
                    .font(.system(size: 14.5, weight: .semibold))
                    .multilineTextAlignment(.center)
                Text(t("ui_factory_reset_confirm_body"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle(t("ui_factory_reset_clear_keychain"), isOn: $clearKeychain)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )

            HStack(spacing: 10) {
                Button(action: onCancel) {
                    Text(t("cancel"))
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)

                Button(action: { onConfirm(clearKeychain) }) {
                    Text(t("ui_factory_reset_confirm_btn"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.red)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(width: 368)
    }
}


// MARK: - Auto-Lock Schedule Editor Window

struct ScheduleEditorView: View {
    @ObservedObject var store: BLEUnlockUIStore
    var onClose: () -> Void

    @State private var enabled: Bool
    @State private var startHour: Int
    @State private var startMinute: Int
    @State private var endHour: Int
    @State private var endMinute: Int
    @State private var weekdays: Set<Int>

    private var weekdayOrder: [(Int, String)] {
        let symbols = Calendar.current.veryShortWeekdaySymbols
        let order = [2, 3, 4, 5, 6, 7, 1] // Mon..Sun
        return order.map { wd in
            let idx = max(0, min(symbols.count - 1, wd - 1))
            return (wd, symbols[idx])
        }
    }

    init(store: BLEUnlockUIStore, onClose: @escaping () -> Void) {
        self.store = store
        self.onClose = onClose
        let s = store.autoLockSchedule
        _enabled = State(initialValue: s.enabled)
        _startHour = State(initialValue: s.startHour)
        _startMinute = State(initialValue: s.startMinute)
        _endHour = State(initialValue: s.endHour)
        _endMinute = State(initialValue: s.endMinute)
        _weekdays = State(initialValue: s.activeWeekdays)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_schedule_row_title"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(t("ui_schedule_subtitle"))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 4)
            }

            VStack(spacing: 0) {
                HStack {
                    Text(t("ui_schedule_enable_toggle"))
                        .font(.system(size: 13))
                    Spacer()
                    Toggle("", isOn: $enabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                if enabled {
                    SettingsRowDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(t("ui_schedule_days_label"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button(t("ui_schedule_weekdays")) {
                                weekdays = AutoLockSchedule.workWeekdays
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.accentColor)
                            Button(t("ui_schedule_everyday")) {
                                weekdays = AutoLockSchedule.allWeekdays
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.accentColor)
                        }
                        HStack(spacing: 5) {
                            ForEach(weekdayOrder, id: \.0) { dayNum, label in
                                let active = weekdays.contains(dayNum)
                                Button(action: {
                                    if active {
                                        weekdays.remove(dayNum)
                                    } else {
                                        weekdays.insert(dayNum)
                                    }
                                }) {
                                    Text(label)
                                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                        .foregroundColor(active ? .white : .primary.opacity(0.8))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 26)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                                .fill(active ? Color.accentColor : Color.primary.opacity(0.07))
                                        )
                                        .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    SettingsRowDivider()
                    HStack(spacing: 8) {
                        Text(t("ui_schedule_start_time"))
                            .font(.system(size: 12.5))
                        Spacer()
                        Picker("", selection: $startHour) {
                            ForEach(0..<24, id: \.self) { h in
                                Text(String(format: "%02d", h)).tag(h)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 58)
                        Text(":").foregroundColor(.secondary)
                        Picker("", selection: $startMinute) {
                            ForEach([0, 15, 30, 45], id: \.self) { m in
                                Text(String(format: "%02d", m)).tag(m)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 58)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    SettingsRowDivider()
                    HStack(spacing: 8) {
                        Text(t("ui_schedule_end_time"))
                            .font(.system(size: 12.5))
                        Spacer()
                        Picker("", selection: $endHour) {
                            ForEach(0..<24, id: \.self) { h in
                                Text(String(format: "%02d", h)).tag(h)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 58)
                        Text(":").foregroundColor(.secondary)
                        Picker("", selection: $endMinute) {
                            ForEach([0, 15, 30, 45], id: \.self) { m in
                                Text(String(format: "%02d", m)).tag(m)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 58)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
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
                Spacer()
                Button(t("cancel")) {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
                Button(t("ok")) {
                    let next = AutoLockSchedule(
                        enabled: enabled,
                        startHour: startHour,
                        startMinute: startMinute,
                        endHour: endHour,
                        endMinute: endMinute,
                        activeWeekdays: weekdays
                    )
                    store.setAutoLockSchedule(next)
                    onClose()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(width: 360)
    }
}

// MARK: - Display Sleep Assertion Process Whitelist Window

struct AssertionWhitelistView: View {
    @ObservedObject var store: BLEUnlockUIStore
    var activeAssertionProcess: String?
    var onClose: () -> Void

    @State private var inputProcessName: String = ""
    @State private var draggingProcessName: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.16))
                        .frame(width: 34, height: 34)
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.orange)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_assertion_whitelist_title"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(t("ui_assertion_whitelist_subtitle"))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Menu {
                    let activeAssertions = store.activeDisplaySleepAssertionProcesses()
                    if !activeAssertions.isEmpty {
                        Section(header: Text(t("ui_assertion_active_header"))) {
                            ForEach(activeAssertions, id: \.self) { proc in
                                let already = store.ignoredAssertionProcesses.contains {
                                    $0.caseInsensitiveCompare(proc) == .orderedSame
                                }
                                Button(already ? "✓ \(proc)" : proc) {
                                    store.addIgnoredAssertionProcess(proc)
                                }
                            }
                        }
                        Divider()
                    }
                    let running = store.runningUserApplications()
                    if !running.isEmpty {
                        Section(header: Text(t("ui_app_guard_running_header"))) {
                            ForEach(running, id: \.bundleIdentifier) { app in
                                let already = store.ignoredAssertionProcesses.contains {
                                    $0.caseInsensitiveCompare(app.appName) == .orderedSame
                                }
                                Button(already ? "✓ \(app.appName)" : app.appName) {
                                    store.addIgnoredAssertionProcess(app.appName)
                                }
                            }
                        }
                        Divider()
                    }
                    Button(t("ui_app_guard_choose_app")) {
                        store.pickApplicationForAssertionWhitelist()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text(t("ui_app_guard_add_btn"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .controlSize(.small)
                .fixedSize()
            }

            VStack(spacing: 0) {
                if let active = activeAssertionProcess,
                   !store.ignoredAssertionProcesses.contains(where: { $0.caseInsensitiveCompare(active) == .orderedSame }) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(.orange)
                        Text(String(format: t("ui_assertion_detected_now"), active))
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button(t("ui_ignore_process_btn")) {
                            store.addIgnoredAssertionProcess(active)
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    SettingsRowDivider()
                }

                HStack(spacing: 8) {
                    TextField(t("ui_assertion_input_placeholder"), text: $inputProcessName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit { addEnteredProcess() }
                    Button(t("ui_add")) {
                        addEnteredProcess()
                    }
                    .controlSize(.small)
                    .disabled(inputProcessName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                SettingsRowDivider()

                if store.ignoredAssertionProcesses.isEmpty {
                    Text(t("ui_assertion_whitelist_empty"))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(store.ignoredAssertionProcesses.enumerated()), id: \.element) { idx, proc in
                            let isDragging = draggingProcessName == proc
                            if idx > 0 { SettingsRowDivider() }
                            HStack(spacing: 8) {
                                if store.ignoredAssertionProcesses.count > 1 {
                                    Image(systemName: "line.3.horizontal")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundColor(.secondary.opacity(0.65))
                                        .frame(width: 14)
                                }
                                Image(systemName: "app.badge.checkmark")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                Text(proc)
                                    .font(.system(size: 12.5))
                                Spacer()
                                Button(action: {
                                    store.removeIgnoredAssertionProcess(proc)
                                }) {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundColor(.secondary)
                                        .padding(2)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(isDragging ? Color.accentColor.opacity(0.09) : Color.clear)
                            .contentShape(Rectangle())
                            .onDrag {
                                draggingProcessName = proc
                                return NSItemProvider(object: proc as NSString)
                            }
                            .onDrop(
                                of: [.plainText],
                                delegate: ListReorderDropDelegate(
                                    targetID: proc,
                                    draggingID: $draggingProcessName,
                                    ids: store.ignoredAssertionProcesses,
                                    onMove: { fromIndex, toIndex in
                                        withAnimation(.easeInOut(duration: 0.14)) {
                                            store.moveIgnoredAssertionProcess(from: fromIndex, to: toIndex)
                                        }
                                    }
                                )
                            )
                        }
                    }
                    .onDrop(of: [.plainText], delegate: DragCleanupDropDelegate(draggingID: $draggingProcessName))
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
                Spacer()
                Button(t("ui_done")) {
                    onClose()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(width: 430)
    }

    private func addEnteredProcess() {
        let trimmed = inputProcessName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addIgnoredAssertionProcess(trimmed)
        inputProcessName = ""
    }
}

// MARK: - Device Calibration Sheet & Pre-Lock Countdown HUD

struct DeviceCalibrationView: View {
    @ObservedObject var store: BLEUnlockUIStore
    let row: UIDeviceRow
    @State var aliasText: String
    @State var offsetValue: Double
    @State var selectedRole: DeviceRole
    var onExpandChart: () -> Void
    var onSave: (String?, Int, DeviceRole) -> Void
    var onCancel: () -> Void

    init(
        store: BLEUnlockUIStore,
        row: UIDeviceRow,
        onExpandChart: @escaping () -> Void,
        onSave: @escaping (String?, Int, DeviceRole) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.store = store
        self.row = row
        _aliasText = State(initialValue: row.customAlias ?? "")
        _offsetValue = State(initialValue: Double(row.rssiOffset))
        _selectedRole = State(initialValue: row.role)
        self.onExpandChart = onExpandChart
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var previewRSSI: Int? {
        guard let current = row.rssi else { return nil }
        let raw = current - row.rssiOffset
        return max(-126, min(-1, raw + Int(offsetValue)))
    }

    var body: some View {
        let samples = store.rssiSamples(for: row.id)
        return VStack(alignment: .leading, spacing: 14) {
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

            if row.isMonitored {
                VStack(alignment: .leading, spacing: 5) {
                    Text(t("ui_device_role_menu"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                    Picker("", selection: $selectedRole) {
                        Text(t("ui_role_both")).tag(DeviceRole.both)
                        Text(t("ui_role_unlock_only")).tag(DeviceRole.unlockOnly)
                        Text(t("ui_role_lock_only")).tag(DeviceRole.lockOnly)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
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

            if row.isMonitored {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(t("ui_sparkline_title"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondary)
                        Spacer()
                        HStack(spacing: 8) {
                            HStack(spacing: 3) {
                                Circle().fill(Color.green).frame(width: 5, height: 5)
                                Text(t("ui_sparkline_unlock")).font(.system(size: 10)).foregroundColor(.secondary)
                            }
                            HStack(spacing: 3) {
                                Circle().fill(Color.orange).frame(width: 5, height: 5)
                                Text(t("ui_sparkline_lock")).font(.system(size: 10)).foregroundColor(.secondary)
                            }
                            Button(action: onExpandChart) {
                                HStack(spacing: 2.5) {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.system(size: 9, weight: .semibold))
                                    Text(t("ui_chart_expand_btn"))
                                        .font(.system(size: 10, weight: .medium))
                                }
                                .foregroundColor(.accentColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule().fill(Color.accentColor.opacity(0.12))
                                )
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Button(action: onExpandChart) {
                        RSSISparklineView(
                            samples: samples,
                            unlockRSSI: store.unlockEnabled ? store.unlockRSSI : nil,
                            lockRSSI: store.lockEnabled ? store.lockRSSI : nil,
                            compact: false
                        )
                        .frame(height: 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(t("ui_chart_expand_help"))
                }
            }

            HStack {
                Button(t("ui_reset")) {
                    aliasText = ""
                    offsetValue = 0
                    selectedRole = .both
                }
                .controlSize(.small)
                Spacer()
                Button(t("cancel")) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                Button(t("ok")) {
                    let trimmed = aliasText.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(trimmed.isEmpty ? nil : trimmed, Int(offsetValue), selectedRole)
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(16)
        .frame(width: 360)
    }
}

// MARK: - Intruder Snapshots In-App Gallery

struct IntruderSnapshotsGalleryView: View {
    @ObservedObject var store: BLEUnlockUIStore
    @State private var snapshots: [IntruderSnapshotFile] = []
    @State private var selectedID: String? = nil
    @State private var imageCache: [String: NSImage] = [:]

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    private var selectedItem: IntruderSnapshotFile? {
        if let id = selectedID, let hit = snapshots.first(where: { $0.id == id }) {
            return hit
        }
        return snapshots.first
    }

    private func reloadSnapshots() {
        let items = store.listIntruderSnapshots()
        snapshots = items
        let validIDs = Set(items.map(\.id))
        imageCache = imageCache.filter { validIDs.contains($0.key) }
        if let current = selectedID, items.contains(where: { $0.id == current }) {
            loadImageIfNeeded(for: items.first(where: { $0.id == current }))
            return
        }
        selectedID = items.first?.id
        loadImageIfNeeded(for: items.first)
    }

    private func loadImageIfNeeded(for item: IntruderSnapshotFile?) {
        guard let item = item, imageCache[item.id] == nil else { return }
        let id = item.id
        let url = item.url
        DispatchQueue.global(qos: .userInitiated).async {
            guard let img = NSImage(contentsOf: url) else { return }
            DispatchQueue.main.async {
                if self.snapshots.contains(where: { $0.id == id }) {
                    self.imageCache[id] = img
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.orange)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_intruder_gallery_title"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(String(format: t("ui_intruder_gallery_subtitle"), snapshots.count))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button(t("ui_status_reveal_btn")) {
                    store.openIntruderSnapshotsFolder()
                }
                .controlSize(.small)
                if !snapshots.isEmpty {
                    Button(t("ui_clear_history")) {
                        store.clearIntruderSnapshots()
                        reloadSnapshots()
                    }
                    .controlSize(.small)
                }
            }

            Divider()

            if snapshots.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 28))
                        .foregroundColor(.secondary.opacity(0.55))
                    Text(t("ui_intruder_gallery_empty"))
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 12) {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(snapshots) { item in
                                let active = selectedItem?.id == item.id
                                Button(action: {
                                    selectedID = item.id
                                    loadImageIfNeeded(for: item)
                                }) {
                                    HStack(spacing: 8) {
                                        if let img = imageCache[item.id] {
                                            Image(nsImage: img)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 48, height: 34)
                                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                        } else {
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .fill(Color.primary.opacity(0.08))
                                                .frame(width: 48, height: 34)
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(Self.dateFormatter.string(from: item.createdAt))
                                                .font(.system(size: 11, weight: active ? .semibold : .medium).monospacedDigit())
                                                .foregroundColor(.primary)
                                                .lineLimit(1)
                                            Text("\(max(1, item.sizeBytes / 1024)) KB")
                                                .font(.system(size: 10).monospacedDigit())
                                                .foregroundColor(.secondary)
                                        }
                                        Spacer(minLength: 2)
                                    }
                                    .padding(6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.035))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(active ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 0.75)
                                    )
                                }
                                .buttonStyle(.plain)
                                .onAppear {
                                    loadImageIfNeeded(for: item)
                                }
                            }
                        }
                        .padding(2)
                    }
                    .frame(width: 210)

                    if let current = selectedItem {
                        VStack(alignment: .leading, spacing: 8) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.black.opacity(0.85))
                                if let fullImg = imageCache[current.id] {
                                    Image(nsImage: fullImg)
                                        .resizable()
                                        .scaledToFit()
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                } else {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .onAppear {
                                loadImageIfNeeded(for: current)
                            }

                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(current.fileName)
                                        .font(.system(size: 11, weight: .medium).monospaced())
                                        .lineLimit(1)
                                    Text("\(Self.dateFormatter.string(from: current.createdAt)) · \(max(1, current.sizeBytes / 1024)) KB")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Button(t("ui_status_reveal_btn")) {
                                    NSWorkspace.shared.activateFileViewerSelecting([current.url])
                                }
                                .controlSize(.small)
                                Button(role: .destructive) {
                                    store.deleteIntruderSnapshot(url: current.url)
                                    reloadSnapshots()
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .controlSize(.small)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .padding(16)
        .onAppear { reloadSnapshots() }
        .onChange(of: store.intruderSnapshotCount) { _ in
            reloadSnapshots()
        }
    }
}

// MARK: - Media Apps Picker Dialog

struct MediaAppsPickerView: View {
    @ObservedObject var store: BLEUnlockUIStore
    var onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: "play.square.stack.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_media_apps_dialog_title"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(t("ui_media_apps_hint"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(ManagedMediaApp.allCases.enumerated()), id: \.element.id) { idx, app in
                    if idx > 0 {
                        SettingsRowDivider()
                    }
                    let isSelected = store.enabledMediaApps.contains(app)
                    let isInstalled = store.isMediaAppInstalled(app)
                    Button(action: {
                        store.setMediaAppEnabled(app, enabled: !isSelected)
                    }) {
                        HStack(spacing: 10) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 14))
                                .foregroundColor(isSelected ? .accentColor : .secondary.opacity(0.55))
                            Text(app.displayName)
                                .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                                .foregroundColor(.primary)
                            Spacer()
                            if isInstalled {
                                Text(t("ui_media_app_installed"))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(.green)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.green.opacity(0.12)))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

            HStack {
                Button(t("ui_reset")) {
                    store.resetEnabledMediaApps()
                }
                .controlSize(.small)
                Spacer()
                Button(t("ui_done")) {
                    onDone()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 390)
    }
}

// MARK: - Trusted Audio / Peripheral Devices Dialog

struct TrustedAudioDevicesView: View {
    @ObservedObject var store: BLEUnlockUIStore
    var onDone: () -> Void

    private var allDevices: [String] {
        var seen = Set<String>()
        var merged: [String] = []
        for dev in store.connectedAudioDevices + store.trustedAudioDevices {
            let key = dev.lowercased()
            if !dev.isEmpty && seen.insert(key).inserted {
                merged.append(dev)
            }
        }
        return merged
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: "headphones.circle.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_trusted_audio_title"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(t("ui_trusted_audio_caption"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 0) {
                if allDevices.isEmpty {
                    Text(t("ui_trusted_audio_empty"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    ForEach(Array(allDevices.enumerated()), id: \.element) { idx, dev in
                        if idx > 0 {
                            SettingsRowDivider()
                        }
                        let selected = store.trustedAudioDevices.contains {
                            $0.caseInsensitiveCompare(dev) == .orderedSame
                        }
                        let connected = store.connectedAudioDevices.contains {
                            $0.caseInsensitiveCompare(dev) == .orderedSame
                        }
                        Button(action: {
                            store.toggleTrustedAudioDevice(dev)
                        }) {
                            HStack(spacing: 10) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 14))
                                    .foregroundColor(selected ? .accentColor : .secondary.opacity(0.55))
                                Image(systemName: "headphones")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                Text(dev)
                                    .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                if connected {
                                    Text(t("ui_trusted_audio_connected"))
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(.green)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.green.opacity(0.12)))
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

            HStack {
                Button(t("ui_refresh")) {
                    store.refreshConnectedAudioDevices()
                }
                .controlSize(.small)
                Spacer()
                Button(t("ui_done")) {
                    onDone()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 410)
    }
}
