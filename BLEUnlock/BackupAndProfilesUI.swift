import Cocoa
import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

// MARK: - WebDAV Cloud Backup Window

struct WebDAVBackupView: View {
    private enum BackupCenterTab: String, CaseIterable {
        case localAndFolder
        case webdav
    }

    @ObservedObject var store: BLEUnlockUIStore
    weak var appDelegate: AppDelegate?
    var onPreviewRestore: (String, [BackupDiffItem], @escaping (Bool) -> Void) -> Void
    var onClose: () -> Void

    @State private var selectedTab: BackupCenterTab
    @State private var serverURL: String
    @State private var remoteFileName: String
    @State private var username: String
    @State private var allowInsecureSSL: Bool
    @State private var autoBackupEnabled: Bool
    @State private var keepVersionsCount: Int
    @State private var excludeSensitiveTokens: Bool
    @State private var encryptBackup: Bool
    @State private var passwordInput: String = ""
    @State private var showPassword: Bool = false
    @State private var hasStoredPassword: Bool
    @State private var passphraseInput: String = ""
    @State private var showPassphrase: Bool = false
    @State private var hasStoredPassphrase: Bool
    @State private var isWorking: Bool = false
    @State private var statusMessage: String? = nil
    @State private var statusIsError: Bool = false
    @State private var lastSyncAt: Date?
    @State private var lastSyncSummary: String?
    @State private var versions: [WebDAVVersionItem] = []
    @State private var loadingVersions: Bool = false
    @State private var showVersionsSection: Bool = false

    private static let syncDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df
    }()

    init(
        store: BLEUnlockUIStore,
        appDelegate: AppDelegate?,
        onPreviewRestore: @escaping (String, [BackupDiffItem], @escaping (Bool) -> Void) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.store = store
        self.appDelegate = appDelegate
        self.onPreviewRestore = onPreviewRestore
        self.onClose = onClose
        let cfg = appDelegate?.webDAVConfig() ?? .defaultConfig
        _selectedTab = State(initialValue: cfg.serverURL.isEmpty ? .localAndFolder : .webdav)
        _serverURL = State(initialValue: cfg.serverURL)
        _remoteFileName = State(initialValue: cfg.normalizedFileName)
        _username = State(initialValue: cfg.username)
        _allowInsecureSSL = State(initialValue: cfg.allowInsecureSSL)
        _autoBackupEnabled = State(initialValue: cfg.autoBackupEnabled)
        _keepVersionsCount = State(initialValue: cfg.keepVersionsCount)
        _excludeSensitiveTokens = State(initialValue: cfg.excludeSensitiveTokens)
        _encryptBackup = State(initialValue: cfg.encryptBackup)
        _hasStoredPassword = State(initialValue: appDelegate?.hasWebDAVPassword() ?? false)
        _hasStoredPassphrase = State(initialValue: appDelegate?.hasBackupEncryptionPassphrase() ?? false)
        _lastSyncAt = State(initialValue: cfg.lastSyncAt)
        _lastSyncSummary = State(initialValue: cfg.lastSyncSummary)
    }

    private var currentDraftConfig: WebDAVConfig {
        WebDAVConfig(
            serverURL: serverURL.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            remoteFileName: remoteFileName.trimmingCharacters(in: .whitespacesAndNewlines),
            allowInsecureSSL: allowInsecureSSL,
            autoBackupEnabled: autoBackupEnabled,
            keepVersionsCount: keepVersionsCount,
            encryptBackup: encryptBackup,
            excludeSensitiveTokens: excludeSensitiveTokens,
            lastSyncAt: lastSyncAt,
            lastSyncSummary: lastSyncSummary
        )
    }

    private var canSubmit: Bool {
        !isWorking && currentDraftConfig.resolvedFileURL() != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 11) {
                    ZStack {
                        Circle()
                            .fill(Color.accentColor.opacity(0.15))
                            .frame(width: 34, height: 34)
                        Image(systemName: "icloud.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.accentColor)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("ui_backup_center_title"))
                            .font(.system(size: 14, weight: .semibold))
                        Text(selectedTab == .webdav ? t("ui_webdav_subtitle") : t("ui_backup_center_subtitle"))
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                }

                Picker("", selection: $selectedTab) {
                    Text(t("ui_backup_tab_local")).tag(BackupCenterTab.localAndFolder)
                    Text(t("ui_webdav_short")).tag(BackupCenterTab.webdav)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if selectedTab == .localAndFolder {
                    // Local JSON File Export / Import
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t("ui_backup_json_title"))
                                    .font(.system(size: 12.5, weight: .medium))
                                Text(t("ui_config_backup_caption"))
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button(t("ui_export_short")) {
                                store.exportConfigurationJSON()
                            }
                            .controlSize(.small)
                            Button(t("ui_import_short")) {
                                store.importConfigurationJSON()
                            }
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

                    // iCloud Drive / Local Synced Folder
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t("ui_icloud_sync_row"))
                                    .font(.system(size: 12.5, weight: .medium))
                                Text(
                                    store.localSyncFolderPath.isEmpty
                                        ? t("ui_icloud_sync_caption")
                                        : (store.localSyncFolderPath as NSString).abbreviatingWithTildeInPath
                                )
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                            }
                            Spacer(minLength: 8)
                            Button(t("ui_icloud_sync_choose_btn")) {
                                store.chooseLocalSyncBackupFolder()
                            }
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)

                        SettingsRowDivider()
                        compactToggleRow(
                            title: t("ui_icloud_sync_auto_help"),
                            isOn: Binding(
                                get: { store.localSyncAutoBackupEnabled },
                                set: { store.setLocalSyncAutoBackupEnabled($0) }
                            )
                        )

                        if !store.localSyncFolderPath.isEmpty {
                            SettingsRowDivider()
                            HStack(spacing: 8) {
                                if let lastAt = store.localSyncLastBackupAt {
                                    HStack(spacing: 5) {
                                        Image(systemName: "clock")
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                        Text(String(format: t("ui_webdav_last_sync"), Self.syncDateFormatter.string(from: lastAt), t("ui_icloud_sync_backup_ok")))
                                            .font(.system(size: 11).monospacedDigit())
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }
                                Spacer(minLength: 8)
                                Button(t("ui_icloud_sync_restore_btn")) {
                                    store.restoreFromLocalSyncFolder()
                                }
                                .controlSize(.small)
                                Button(t("ui_icloud_sync_backup_btn")) {
                                    store.backupToLocalSyncFolder()
                                }
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                } else {
                // Connection settings card
                VStack(spacing: 0) {
                    formRow(label: t("ui_webdav_server_label")) {
                        TextField("https://dav.jianguoyun.com/dav/BLEUnlock/", text: $serverURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                    }
                    SettingsRowDivider()
                    formRow(label: t("ui_webdav_filename_label")) {
                        TextField("BLEUnlock-config.json", text: $remoteFileName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                    }
                    SettingsRowDivider()
                    formRow(label: t("ui_webdav_username_label")) {
                        TextField(t("ui_webdav_username_placeholder"), text: $username)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                    }
                    SettingsRowDivider()
                    formRow(label: t("ui_webdav_password_label")) {
                        HStack(spacing: 6) {
                            Group {
                                if showPassword {
                                    TextField(
                                        hasStoredPassword ? t("ui_webdav_password_saved_ph") : t("ui_webdav_password_ph"),
                                        text: $passwordInput
                                    )
                                } else {
                                    SecureField(
                                        hasStoredPassword ? t("ui_webdav_password_saved_ph") : t("ui_webdav_password_ph"),
                                        text: $passwordInput
                                    )
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))

                            Button(action: { showPassword.toggle() }) {
                                Image(systemName: showPassword ? "eye.slash" : "eye")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    SettingsRowDivider()
                    compactToggleRow(title: t("ui_webdav_allow_insecure_ssl"), isOn: $allowInsecureSSL)
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

                // Sync & Security options card
                VStack(spacing: 0) {
                    compactToggleRow(title: t("ui_webdav_auto_backup"), isOn: $autoBackupEnabled)
                    SettingsRowDivider()
                    HStack(spacing: 10) {
                        Text(t("ui_webdav_keep_versions"))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        Spacer()
                        Picker("", selection: $keepVersionsCount) {
                            Text(t("ui_webdav_versions_none")).tag(0)
                            Text(String(format: t("ui_webdav_versions_n"), 5)).tag(5)
                            Text(String(format: t("ui_webdav_versions_n"), 10)).tag(10)
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: AppPickerWidth.standard)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    SettingsRowDivider()
                    compactToggleRow(title: t("ui_webdav_exclude_tokens"), isOn: $excludeSensitiveTokens)
                    SettingsRowDivider()
                    compactToggleRow(title: t("ui_webdav_encrypt_backup"), isOn: $encryptBackup)
                    if encryptBackup {
                        SettingsRowDivider()
                        formRow(label: t("ui_backup_crypto_pass_label")) {
                            HStack(spacing: 6) {
                                Group {
                                    if showPassphrase {
                                        TextField(
                                            hasStoredPassphrase ? t("ui_webdav_password_saved_ph") : t("ui_backup_crypto_pass_placeholder"),
                                            text: $passphraseInput
                                        )
                                    } else {
                                        SecureField(
                                            hasStoredPassphrase ? t("ui_webdav_password_saved_ph") : t("ui_backup_crypto_pass_placeholder"),
                                            text: $passphraseInput
                                        )
                                    }
                                }
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))

                                Button(action: { showPassphrase.toggle() }) {
                                    Image(systemName: showPassphrase ? "eye.slash" : "eye")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

                // Remote version history section
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button(action: {
                            showVersionsSection.toggle()
                            if showVersionsSection && versions.isEmpty {
                                loadVersions()
                            }
                        }) {
                            HStack(spacing: 5) {
                                Image(systemName: showVersionsSection ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(t("ui_webdav_versions_history"))
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .foregroundColor(.primary)
                        }
                        .buttonStyle(.plain)

                        Spacer()
                        if showVersionsSection {
                            Button(t("ui_refresh")) {
                                loadVersions()
                            }
                            .controlSize(.mini)
                            .disabled(!canSubmit || loadingVersions)
                        }
                    }

                    if showVersionsSection {
                        if loadingVersions {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini).scaleEffect(0.75)
                                Text(t("ui_webdav_loading_versions"))
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 4)
                        } else if versions.isEmpty {
                            Text(t("ui_webdav_versions_empty"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .padding(.vertical, 4)
                        } else {
                            VStack(spacing: 4) {
                                ForEach(versions.prefix(12)) { item in
                                    HStack(spacing: 8) {
                                        Image(systemName: item.isLatest ? "doc.fill" : "clock.arrow.circlepath")
                                            .font(.system(size: 10.5))
                                            .foregroundColor(item.isLatest ? .accentColor : .secondary)
                                        Text(item.displayLabel)
                                            .font(.system(size: 11).monospaced())
                                            .lineLimit(1)
                                        if item.isLatest {
                                            Text(t("ui_webdav_version_latest"))
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundColor(.accentColor)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                        }
                                        Spacer()
                                        Button(t("ui_webdav_restore_this")) {
                                            runRestore(fileNameOverride: item.isLatest ? nil : item.fileName)
                                        }
                                        .controlSize(.mini)
                                        .disabled(!canSubmit)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.04)))
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)

                if isWorking {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                        Text(t("ui_webdav_working"))
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 4)
                } else if let msg = statusMessage {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(statusIsError ? .orange : .green)
                            .padding(.top, 1.5)
                        Text(msg)
                            .font(.system(size: 11.5))
                            .foregroundColor(statusIsError ? .orange : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, 4)
                } else if let syncAt = lastSyncAt {
                    HStack(spacing: 6) {
                        Image(systemName: "clock")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Text(String(format: t("ui_webdav_last_sync"), Self.syncDateFormatter.string(from: syncAt), lastSyncSummary ?? ""))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 4)
                }

                HStack(spacing: 8) {
                    Button(t("ui_webdav_test_btn")) {
                        runTest()
                    }
                    .disabled(!canSubmit)

                    Spacer()

                    Button(t("ui_webdav_restore_btn")) {
                        runRestore(fileNameOverride: nil)
                    }
                    .disabled(!canSubmit)

                    Button(t("ui_webdav_upload_btn")) {
                        runUpload()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
                }
                .padding(.top, 2)
                } // end WebDAV tab
            }
            .padding(18)
        }
        .frame(width: 480, height: 520)
        .onChange(of: autoBackupEnabled) { _ in saveOptionsOnly() }
        .onChange(of: keepVersionsCount) { _ in saveOptionsOnly() }
        .onChange(of: excludeSensitiveTokens) { _ in saveOptionsOnly() }
        .onChange(of: encryptBackup) { _ in saveOptionsOnly() }
        .onDisappear { saveOptionsOnly() }
    }

    private func saveOptionsOnly() {
        appDelegate?.saveWebDAVConfig(currentDraftConfig)
    }

    private func compactToggleRow(title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func formRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12.5))
                .frame(width: 78, alignment: .leading)
            content()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func loadVersions() {
        loadingVersions = true
        appDelegate?.listWebDAVBackupVersions(config: currentDraftConfig, passwordInput: passwordInput) { result in
            loadingVersions = false
            switch result {
            case .success(let items):
                versions = items
            case .failure(let err):
                statusIsError = true
                statusMessage = err.localizedDescription
            }
        }
    }

    private func runTest() {
        isWorking = true
        statusMessage = nil
        appDelegate?.testWebDAVConnection(config: currentDraftConfig, passwordInput: passwordInput) { result in
            isWorking = false
            if !passwordInput.isEmpty {
                hasStoredPassword = true
                passwordInput = ""
            }
            switch result {
            case .success:
                statusIsError = false
                statusMessage = t("ui_webdav_test_ok")
            case .failure(let err):
                statusIsError = true
                statusMessage = err.localizedDescription
            }
        }
    }

    private func runUpload() {
        isWorking = true
        statusMessage = nil
        appDelegate?.uploadBackupToWebDAV(
            config: currentDraftConfig,
            passwordInput: passwordInput,
            passphraseInput: passphraseInput
        ) { result in
            isWorking = false
            if !passwordInput.isEmpty {
                hasStoredPassword = true
                passwordInput = ""
            }
            if !passphraseInput.isEmpty {
                hasStoredPassphrase = true
                passphraseInput = ""
            }
            switch result {
            case .success(let updated):
                lastSyncAt = updated.lastSyncAt
                lastSyncSummary = updated.lastSyncSummary
                statusIsError = false
                statusMessage = t("ui_webdav_upload_ok")
                if showVersionsSection {
                    loadVersions()
                }
            case .failure(let err):
                statusIsError = true
                statusMessage = err.localizedDescription
            }
        }
    }

    private func runRestore(fileNameOverride: String?) {
        isWorking = true
        statusMessage = nil
        appDelegate?.fetchWebDAVBackupForPreview(
            config: currentDraftConfig,
            passwordInput: passwordInput,
            passphraseInput: passphraseInput,
            fileNameOverride: fileNameOverride
        ) { result in
            isWorking = false
            if !passwordInput.isEmpty {
                hasStoredPassword = true
                passwordInput = ""
            }
            if !passphraseInput.isEmpty {
                hasStoredPassphrase = true
                passphraseInput = ""
            }
            switch result {
            case .success(let fetched):
                let sourceName = fileNameOverride ?? currentDraftConfig.normalizedFileName
                onPreviewRestore(sourceName, fetched.diffs) { keepLocalDevices in
                    if let updated = appDelegate?.commitWebDAVRestore(
                        backup: fetched.backup,
                        cleanConfig: fetched.cleanConfig,
                        fileName: sourceName,
                        keepLocalDevices: keepLocalDevices
                    ) {
                        lastSyncAt = updated.lastSyncAt
                        lastSyncSummary = updated.lastSyncSummary
                        statusIsError = false
                        statusMessage = t("ui_webdav_restore_ok")
                    }
                }
            case .failure(let err):
                statusIsError = true
                statusMessage = err.localizedDescription
            }
        }
    }
}

// MARK: - Backup Restore Diff Preview Dialog

struct BackupDiffConfirmView: View {
    let sourceLabel: String
    let diffs: [BackupDiffItem]
    var onCancel: () -> Void
    var onConfirm: (Bool) -> Void

    @State private var keepLocalDevices: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_backup_diff_title"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(String(format: t("ui_backup_diff_subtitle"), sourceLabel, diffs.count))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Spacer()
            }

            Divider()

            if diffs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24))
                        .foregroundColor(.green)
                    Text(t("ui_backup_diff_identical"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(diffs) { item in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.field)
                                        .font(.system(size: 12, weight: .medium))
                                    Text(item.category)
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Text(item.oldValue)
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundColor(.secondary)
                                    .strikethrough()
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 9.5))
                                    .foregroundColor(.secondary)
                                Text(item.newValue)
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundColor(.accentColor)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.045)))
                        }
                    }
                }
                .frame(maxHeight: 240)
            }

            Toggle(t("ui_backup_keep_local_devices"), isOn: $keepLocalDevices)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)

            HStack {
                Spacer()
                Button(t("cancel")) {
                    onCancel()
                }
                Button(t("ui_backup_diff_apply_btn")) {
                    onConfirm(keepLocalDevices)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 420)
    }
}

// MARK: - Standalone Activity History Manager Window

struct ActivityHistoryManagerView: View {
    private enum EventFilter: String, CaseIterable, Identifiable {
        case all
        case lock
        case unlock
        case pause
        case script
        case alert

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return t("ui_activity_filter_all")
            case .lock: return t("ui_activity_filter_lock")
            case .unlock: return t("ui_activity_filter_unlock")
            case .pause: return t("ui_activity_filter_pause")
            case .script: return t("ui_activity_filter_script")
            case .alert: return t("ui_activity_filter_alert")
            }
        }

        func matches(_ kind: ActivityEventKind) -> Bool {
            switch self {
            case .all: return true
            case .lock:
                return [.lockedAway, .lockedSignalLost, .lockedManual, .lockedAntiTamper, .lockCanceled, .lockUnconfirmed].contains(kind)
            case .unlock:
                return kind == .unlocked || kind == .woke
            case .pause:
                return kind == .paused || kind == .resumed
            case .script:
                return kind == .scriptExecuted || kind == .scriptFailed
            case .alert:
                return kind == .intruded || kind == .powerUnplugged || kind == .lockUnconfirmed
            }
        }
    }

    @ObservedObject var store: BLEUnlockUIStore
    @State private var selectedFilter: EventFilter = .all
    @State private var searchText: String = ""

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    private var filteredEvents: [ActivityEvent] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.activityHistory.filter { ev in
            guard selectedFilter.matches(ev.kind) else { return false }
            guard !query.isEmpty else { return true }
            let info = displayInfo(for: ev.kind)
            if info.label.lowercased().contains(query) { return true }
            if let name = ev.deviceName, name.lowercased().contains(query) { return true }
            if let detail = ev.detail, detail.lowercased().contains(query) { return true }
            return false
        }
    }

    private func displayInfo(for kind: ActivityEventKind) -> (symbol: String, label: String, color: Color) {
        switch kind {
        case .lockedAway: return ("lock.fill", t("ui_event_locked_away"), .orange)
        case .lockedSignalLost: return ("wifi.slash", t("ui_event_locked_lost"), .orange)
        case .lockedManual: return ("lock.fill", t("ui_event_locked_manual"), .secondary)
        case .lockedAntiTamper: return ("lock.shield.fill", t("ui_lock_anti_tamper"), .orange)
        case .lockUnconfirmed: return ("exclamationmark.triangle.fill", t("ui_lock_unconfirmed"), .red)
        case .unlocked: return ("lock.open.fill", t("ui_event_unlocked"), .green)
        case .woke: return ("sun.max.fill", t("ui_event_woke"), .accentColor)
        case .paused: return ("pause.circle.fill", t("ui_event_paused"), .accentColor)
        case .resumed: return ("play.circle.fill", t("ui_event_resumed"), .green)
        case .lockCanceled: return ("hand.raised.fill", t("ui_event_lock_canceled"), .secondary)
        case .scriptExecuted: return ("terminal.fill", t("ui_event_script_ok"), .accentColor)
        case .scriptFailed: return ("exclamationmark.triangle.fill", t("ui_event_script_fail"), .red)
        case .intruded: return ("exclamationmark.shield.fill", t("ui_notif_ev_intruded"), .red)
        case .powerUnplugged: return ("bolt.slash.fill", t("ui_notif_ev_power_unplugged"), .red)
        }
    }

    private var insights: ActivityHistoryInsights {
        ActivityHistoryInsightsBuilder.build(from: store.activityHistory)
    }

    private func insightStatTile(title: String, value: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 14, weight: .bold).monospacedDigit())
                .foregroundColor(tint)
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 10).monospacedDigit())
                .foregroundColor(.secondary.opacity(0.85))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_activity_history_section"))
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(
                        store.activityHistory.isEmpty
                            ? t("ui_activity_history_row_empty")
                            : String(format: t("ui_activity_win_subtitle"), filteredEvents.count, store.activityHistory.count)
                    )
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                }
                Spacer(minLength: 8)
                Button(t("ui_export_history")) {
                    store.exportActivityHistoryCSV()
                }
                .controlSize(.small)
                .disabled(store.activityHistory.isEmpty)

                Button(t("ui_clear_history")) {
                    store.clearActivityHistory()
                }
                .controlSize(.small)
                .disabled(store.activityHistory.isEmpty)
            }

            // Insights Dashboard Strip
            if !store.activityHistory.isEmpty {
                let stats = insights
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        insightStatTile(
                            title: t("ui_insights_today"),
                            value: "\(stats.todayUnlocks) / \(stats.todayLocks)",
                            subtitle: t("ui_insights_unlock_lock"),
                            tint: .green
                        )
                        insightStatTile(
                            title: t("ui_insights_week"),
                            value: "\(stats.weekUnlocks) / \(stats.weekLocks)",
                            subtitle: t("ui_insights_unlock_lock"),
                            tint: .accentColor
                        )
                        let topDevText = stats.topDevices.first.map { "\($0.name)" } ?? "-"
                        let topDevSub = stats.topDevices.first.map { String(format: t("ui_insights_device_share"), Int(round($0.share * 100)), $0.count) } ?? t("ui_insights_no_device")
                        insightStatTile(
                            title: t("ui_insights_top_device"),
                            value: topDevText,
                            subtitle: topDevSub,
                            tint: .primary
                        )
                        insightStatTile(
                            title: t("ui_insights_canceled_alerts"),
                            value: "\(stats.weekCanceledLocks) / \(stats.weekAlerts)",
                            subtitle: t("ui_insights_canceled_alerts_sub"),
                            tint: (stats.weekAlerts > 0 || stats.highCancelRateHint) ? .orange : .secondary
                        )
                    }
                    if stats.highCancelRateHint {
                        HStack(spacing: 6) {
                            Image(systemName: "lightbulb.fill")
                                .font(.system(size: 10.5))
                                .foregroundColor(.orange)
                            Text(t("ui_insights_high_cancel_hint"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.orange.opacity(0.09)))
                    }
                }
            }

            // Filter & Search bar
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    ForEach(EventFilter.allCases) { filter in
                        let active = selectedFilter == filter
                        Button(action: { selectedFilter = filter }) {
                            Text(filter.title)
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .foregroundColor(active ? .white : .secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(active ? Color.accentColor : Color.primary.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 6)
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    TextField(t("ui_activity_search_placeholder"), text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                    if !searchText.isEmpty {
                        Button(action: { searchText = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(width: 170)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.06)))
            }

            Divider()

            if filteredEvents.isEmpty {
                VStack(spacing: 10) {
                    Spacer(minLength: 24)
                    Image(systemName: "clock.badge.questionmark")
                        .font(.system(size: 28))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text(store.activityHistory.isEmpty ? t("ui_activity_history_empty") : t("ui_activity_filter_empty"))
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer(minLength: 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(filteredEvents) { ev in
                            let info = displayInfo(for: ev.kind)
                            HStack(spacing: 10) {
                                ZStack {
                                    Circle()
                                        .fill(info.color.opacity(0.14))
                                        .frame(width: 26, height: 26)
                                    Image(systemName: info.symbol)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundColor(info.color)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(info.label)
                                            .font(.system(size: 12.5, weight: .semibold))
                                        if let name = ev.deviceName, !name.isEmpty {
                                            Text(name)
                                                .font(.system(size: 11))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                        if let rssi = ev.rssi {
                                            Text("\(rssi) dBm")
                                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                                .foregroundColor(.secondary)
                                                .padding(.horizontal, 5.5)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(Color.primary.opacity(0.07)))
                                        }
                                    }
                                    if let detail = ev.detail, !detail.isEmpty {
                                        Text(detail)
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }

                                Spacer(minLength: 6)

                                Text(Self.timeFormatter.string(from: ev.date))
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundColor(.secondary.opacity(0.85))

                                Button(action: {
                                    store.removeActivityEvent(id: ev.id)
                                }) {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary.opacity(0.75))
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(t("ui_delete"))
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.045)))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(18)
        .frame(minWidth: 540, minHeight: 400)
    }
}


// MARK: - Wi-Fi Context Profiles Manager

struct WiFiProfilesManagerView: View {
    @ObservedObject var store: BLEUnlockUIStore
    @State private var editingProfile: WiFiProfile? = nil
    @State private var draggingProfileID: UUID? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: "wifi.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_profiles_win_title"))
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(t("ui_profiles_win_subtitle"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                if editingProfile == nil {
                    if store.activeWiFiProfileName != nil {
                        Button(t("ui_profiles_restore_default")) {
                            store.activateManualWiFiProfile(name: nil)
                        }
                        .controlSize(.small)
                    }
                    Button(action: {
                        let draft = WiFiProfile(
                            name: t("ui_profiles_new_default_name"),
                            ssids: store.currentWiFiSSID.map { [$0] } ?? [],
                            unlockRSSI: store.unlockRSSI == -100 ? -50 : store.unlockRSSI,
                            lockRSSI: store.lockRSSI == -100 ? -60 : store.lockRSSI,
                            lockDelay: store.lockDelay
                        )
                        editingProfile = draft
                    }) {
                        Label(t("ui_profiles_add_btn"), systemImage: "plus")
                    }
                    .controlSize(.small)
                }
            }

            Divider()

            if let draft = editingProfile {
                profileEditor(draft)
            } else if store.wifiProfiles.isEmpty {
                VStack(spacing: 10) {
                    Spacer(minLength: 20)
                    Image(systemName: "wifi.router")
                        .font(.system(size: 30))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text(t("ui_profiles_empty"))
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer(minLength: 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 9) {
                        ForEach(store.wifiProfiles) { profile in
                            let isActive = store.activeWiFiProfileName == profile.name
                            let isDragging = draggingProfileID == profile.id
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    if store.wifiProfiles.count > 1 {
                                        Image(systemName: "line.3.horizontal")
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundColor(.secondary.opacity(0.65))
                                            .frame(width: 14)
                                    }
                                    Toggle("", isOn: Binding(
                                        get: { profile.enabled },
                                        set: { val in
                                            var updated = profile
                                            updated.enabled = val
                                            store.upsertWiFiProfile(updated)
                                        }
                                    ))
                                    .toggleStyle(.checkbox)
                                    .labelsHidden()

                                    Text(profile.name)
                                        .font(.system(size: 13, weight: .semibold))
                                    if isActive {
                                        Text(t("ui_profiles_active_badge"))
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundColor(.green)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(Color.green.opacity(0.14)))
                                    }
                                    Spacer()
                                    Button(isActive ? t("ui_profiles_restore_default") : t("ui_profiles_activate_now")) {
                                        store.activateManualWiFiProfile(name: isActive ? nil : profile.name)
                                    }
                                    .controlSize(.small)
                                    Button(t("ui_edit")) {
                                        editingProfile = profile
                                    }
                                    .controlSize(.small)
                                    Button(action: { store.removeWiFiProfile(id: profile.id) }) {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11.5))
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }

                                HStack(spacing: 8) {
                                    Text(profileTriggerSummary(profile))
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(profile.pauseAutoLock
                                         ? t("ui_profile_paused_hint")
                                         : "\(profile.unlockRSSI) / \(profile.lockRSSI) dBm · \(profile.lockDelay)s")
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundColor(.secondary)
                                }
                                .padding(.leading, 24)
                            }
                            .padding(11)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isDragging ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.045)))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(isDragging ? Color.accentColor.opacity(0.45) : (isActive ? Color.green.opacity(0.4) : Color.primary.opacity(0.08)), lineWidth: isDragging ? 1.0 : 0.75)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .opacity(isDragging ? 0.85 : 1.0)
                            .onDrag {
                                draggingProfileID = profile.id
                                return NSItemProvider(object: profile.id.uuidString as NSString)
                            }
                            .onDrop(
                                of: [.plainText],
                                delegate: ListReorderDropDelegate(
                                    targetID: profile.id,
                                    draggingID: $draggingProfileID,
                                    ids: store.wifiProfiles.map(\.id),
                                    onMove: { fromIndex, toIndex in
                                        withAnimation(.easeInOut(duration: 0.14)) {
                                            store.moveWiFiProfile(from: fromIndex, to: toIndex)
                                        }
                                    }
                                )
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onDrop(of: [.plainText], delegate: DragCleanupDropDelegate(draggingID: $draggingProfileID))
            }
        }
        .padding(18)
        .frame(minWidth: 520, minHeight: 400)
    }

    @ViewBuilder
    private func profileEditor(_ draft: WiFiProfile) -> some View {
        let binding = Binding<WiFiProfile>(
            get: { editingProfile ?? draft },
            set: { editingProfile = $0 }
        )
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(spacing: 0) {
                    profileRow(label: t("ui_profiles_field_name")) {
                        TextField(t("ui_profiles_new_default_name"), text: binding.name)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                    }
                    SettingsRowDivider()
                    WiFiSSIDSelectorBlock(
                        store: store,
                        title: "Wi-Fi SSID",
                        horizontalPadding: 12,
                        titleFontSize: 12,
                        selectedSSIDs: binding.wrappedValue.ssids,
                        onToggle: { ssid in
                            var list = binding.wrappedValue.ssids
                            if let idx = list.firstIndex(where: { $0.caseInsensitiveCompare(ssid) == .orderedSame }) {
                                list.remove(at: idx)
                            } else {
                                list.append(ssid)
                            }
                            binding.wrappedValue.ssids = list
                        },
                        onAdd: { ssid in
                            let trimmed = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            var list = binding.wrappedValue.ssids
                            if !list.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                                list.append(trimmed)
                                binding.wrappedValue.ssids = list
                            }
                        },
                        onRemove: { ssid in
                            var list = binding.wrappedValue.ssids
                            list.removeAll { $0.caseInsensitiveCompare(ssid) == .orderedSame }
                            binding.wrappedValue.ssids = list
                        },
                        onMove: { fromIndex, toIndex in
                            var list = binding.wrappedValue.ssids
                            guard fromIndex >= 0, fromIndex < list.count,
                                  toIndex >= 0, toIndex < list.count,
                                  fromIndex != toIndex else { return }
                            let moved = list.remove(at: fromIndex)
                            list.insert(moved, at: toIndex)
                            binding.wrappedValue.ssids = list
                        }
                    )
                    SettingsRowDivider()
                    profileRow(label: t("ui_profiles_display_label")) {
                        let allDisplays: [String] = {
                            var seen = Set<String>()
                            var merged: [String] = []
                            for d in store.connectedDisplayNames + binding.wrappedValue.displayNames {
                                let k = d.lowercased()
                                if !d.isEmpty && seen.insert(k).inserted {
                                    merged.append(d)
                                }
                            }
                            return merged
                        }()
                        if allDisplays.isEmpty {
                            Text(t("ui_profiles_display_none"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Spacer()
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(allDisplays, id: \.self) { disp in
                                        let selected = binding.wrappedValue.displayNames.contains {
                                            $0.caseInsensitiveCompare(disp) == .orderedSame
                                        }
                                        Button(action: {
                                            var list = binding.wrappedValue.displayNames
                                            if let idx = list.firstIndex(where: { $0.caseInsensitiveCompare(disp) == .orderedSame }) {
                                                list.remove(at: idx)
                                            } else {
                                                list.append(disp)
                                            }
                                            binding.wrappedValue.displayNames = list
                                        }) {
                                            HStack(spacing: 4) {
                                                Image(systemName: "display")
                                                    .font(.system(size: 9.5))
                                                Text(disp)
                                                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                                    .lineLimit(1)
                                            }
                                            .foregroundColor(selected ? .white : .primary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3.5)
                                            .background(Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(0.08)))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    SettingsRowDivider()
                    profileRow(label: t("ui_profiles_audio_label")) {
                        let allAudio: [String] = {
                            var seen = Set<String>()
                            var merged: [String] = []
                            for dev in store.connectedAudioDevices + binding.wrappedValue.audioDeviceNames {
                                let k = dev.lowercased()
                                if !dev.isEmpty && seen.insert(k).inserted {
                                    merged.append(dev)
                                }
                            }
                            return merged
                        }()
                        if allAudio.isEmpty {
                            Text(t("ui_trusted_audio_empty"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Spacer()
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(allAudio, id: \.self) { dev in
                                        let selected = binding.wrappedValue.audioDeviceNames.contains {
                                            $0.caseInsensitiveCompare(dev) == .orderedSame
                                        }
                                        Button(action: {
                                            var list = binding.wrappedValue.audioDeviceNames
                                            if let idx = list.firstIndex(where: { $0.caseInsensitiveCompare(dev) == .orderedSame }) {
                                                list.remove(at: idx)
                                            } else {
                                                list.append(dev)
                                            }
                                            binding.wrappedValue.audioDeviceNames = list
                                        }) {
                                            HStack(spacing: 4) {
                                                Image(systemName: "headphones")
                                                    .font(.system(size: 9.5))
                                                Text(dev)
                                                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                                    .lineLimit(1)
                                            }
                                            .foregroundColor(selected ? .white : .primary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3.5)
                                            .background(Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(0.08)))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    SettingsRowDivider()
                    profileRow(label: t("ui_profiles_power_label")) {
                        Picker("", selection: binding.powerRequirement) {
                            Text(t("ui_profiles_power_any")).tag(ProfilePowerRequirement.any)
                            Text(t("ui_profiles_power_ac")).tag(ProfilePowerRequirement.acPower)
                            Text(t("ui_profiles_power_battery")).tag(ProfilePowerRequirement.battery)
                        }
                        .labelsHidden()
                        .frame(width: AppPickerWidth.standard)
                        Spacer()
                    }
                    SettingsRowDivider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Text(t("ui_profiles_schedule_label"))
                                .font(.system(size: 12))
                                .frame(width: 86, alignment: .leading)
                            Toggle("", isOn: Binding(
                                get: { binding.wrappedValue.schedule?.enabled == true },
                                set: { enabled in
                                    var sched = binding.wrappedValue.schedule ?? AutoLockSchedule(
                                        enabled: enabled,
                                        startHour: 9,
                                        startMinute: 0,
                                        endHour: 19,
                                        endMinute: 0,
                                        activeWeekdays: AutoLockSchedule.allWeekdays
                                    )
                                    sched.enabled = enabled
                                    binding.wrappedValue.schedule = sched
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            if let sched = binding.wrappedValue.schedule, sched.enabled {
                                Picker("", selection: Binding(
                                    get: { sched.startHour },
                                    set: { h in
                                        var next = binding.wrappedValue.schedule ?? AutoLockSchedule.defaultSchedule
                                        next.enabled = true
                                        next.startHour = h
                                        binding.wrappedValue.schedule = next
                                    }
                                )) {
                                    ForEach(0..<24, id: \.self) { h in
                                        Text(String(format: "%02d:00", h)).tag(h)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                                .frame(width: AppPickerWidth.compact)
                                Text("–")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                Picker("", selection: Binding(
                                    get: { sched.endHour },
                                    set: { h in
                                        var next = binding.wrappedValue.schedule ?? AutoLockSchedule.defaultSchedule
                                        next.enabled = true
                                        next.endHour = h
                                        binding.wrappedValue.schedule = next
                                    }
                                )) {
                                    ForEach(0..<24, id: \.self) { h in
                                        Text(String(format: "%02d:00", h)).tag(h)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                                .frame(width: AppPickerWidth.compact)
                            }
                            Spacer()
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    SettingsRowDivider()
                    profileRow(label: t("ui_profiles_script_label")) {
                        Picker("", selection: Binding<String>(
                            get: { binding.wrappedValue.onEnterScriptID?.uuidString ?? "" },
                            set: { raw in binding.wrappedValue.onEnterScriptID = UUID(uuidString: raw) }
                        )) {
                            Text(t("ui_profiles_script_none")).tag("")
                            ForEach(store.customScripts) { script in
                                Text(script.displayLabel).tag(script.id.uuidString)
                            }
                        }
                        .labelsHidden()
                        .frame(width: AppPickerWidth.standard)
                        Spacer()
                    }
                    SettingsRowDivider()
                    profileRow(label: t("unlock_rssi")) {
                        HStack {
                            Slider(value: Binding(
                                get: { Double(binding.wrappedValue.unlockRSSI) },
                                set: { newVal in
                                    let clamped = Int(newVal.rounded())
                                    binding.wrappedValue.unlockRSSI = clamped
                                    if binding.wrappedValue.lockRSSI > clamped {
                                        binding.wrappedValue.lockRSSI = max(-95, clamped)
                                    }
                                }
                            ), in: -95 ... -30, step: 1)
                            Text("\(binding.wrappedValue.unlockRSSI) dBm")
                                .font(.system(size: 11.5).monospacedDigit())
                                .frame(width: 62, alignment: .trailing)
                        }
                    }
                    SettingsRowDivider()
                    profileRow(label: t("lock_rssi")) {
                        HStack {
                            Slider(value: Binding(
                                get: { Double(binding.wrappedValue.lockRSSI) },
                                set: { newVal in
                                    let clamped = Int(newVal.rounded())
                                    binding.wrappedValue.lockRSSI = clamped
                                    if binding.wrappedValue.unlockRSSI < clamped {
                                        binding.wrappedValue.unlockRSSI = min(-30, clamped)
                                    }
                                }
                            ), in: -95 ... -30, step: 1)
                            Text("\(binding.wrappedValue.lockRSSI) dBm")
                                .font(.system(size: 11.5).monospacedDigit())
                                .frame(width: 62, alignment: .trailing)
                        }
                    }
                    SettingsRowDivider()
                    profileRow(label: t("lock_delay")) {
                        Picker("", selection: binding.lockDelay) {
                            Text("2s").tag(2)
                            Text("5s").tag(5)
                            Text("15s").tag(15)
                            Text("30s").tag(30)
                            Text("60s").tag(60)
                            Text("120s").tag(120)
                            Text("300s").tag(300)
                        }
                        .labelsHidden()
                        .frame(width: AppPickerWidth.standard)
                        Spacer()
                    }
                    SettingsRowDivider()
                    profileRow(label: t("ui_unlock_mode_title")) {
                        Picker("", selection: Binding<String>(
                            get: { binding.wrappedValue.unlockModeRaw ?? "" },
                            set: { binding.wrappedValue.unlockModeRaw = $0.isEmpty ? nil : $0 }
                        )) {
                            Text(t("ui_profiles_keep_default")).tag("")
                            Text(t("ui_unlock_mode_adaptive")).tag(ProximityUnlockMode.adaptive.rawValue)
                            Text(t("ui_unlock_mode_password")).tag(ProximityUnlockMode.password.rawValue)
                            Text(t("ui_unlock_mode_watch")).tag(ProximityUnlockMode.appleWatch.rawValue)
                            Text(t("ui_unlock_mode_wake_only")).tag(ProximityUnlockMode.wakeOnly.rawValue)
                        }
                        .labelsHidden()
                        .frame(width: AppPickerWidth.standard)
                        Spacer()
                    }
                    SettingsRowDivider()
                    HStack {
                        Text(t("ui_profiles_pause_autolock"))
                            .font(.system(size: 12))
                        Spacer()
                        Toggle("", isOn: binding.pauseAutoLock)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    SettingsRowDivider()
                    HStack {
                        Text(t("ui_intruded_only_when_away"))
                            .font(.system(size: 12))
                        Spacer()
                        Toggle("", isOn: binding.intrudedOnlyWhenAway)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

                HStack {
                    Spacer()
                    Button(t("cancel")) {
                        editingProfile = nil
                    }
                    Button(t("save")) {
                        var toSave = binding.wrappedValue
                        toSave.name = toSave.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if toSave.name.isEmpty {
                            toSave.name = t("ui_profiles_new_default_name")
                        }
                        store.upsertWiFiProfile(toSave)
                        editingProfile = nil
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func profileTriggerSummary(_ profile: WiFiProfile) -> String {
        var parts: [String] = []
        if !profile.ssids.isEmpty {
            parts.append("Wi-Fi: " + profile.ssids.joined(separator: ", "))
        }
        if !profile.displayNames.isEmpty {
            parts.append("\(t("ui_profiles_display_label")): " + profile.displayNames.joined(separator: ", "))
        }
        if !profile.audioDeviceNames.isEmpty {
            parts.append("\(t("ui_profiles_audio_label")): " + profile.audioDeviceNames.joined(separator: ", "))
        }
        switch profile.powerRequirement {
        case .acPower:
            parts.append(t("ui_profiles_power_ac"))
        case .battery:
            parts.append(t("ui_profiles_power_battery"))
        case .any:
            break
        }
        if let sched = profile.schedule, sched.enabled {
            parts.append(sched.formattedRange)
        }
        if let scriptID = profile.onEnterScriptID,
           let script = store.customScripts.first(where: { $0.id == scriptID }) {
            parts.append("⚡ \(script.displayLabel)")
        }
        return parts.isEmpty ? "Wi-Fi: -" : parts.joined(separator: " · ")
    }

    private func profileRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .frame(width: 86, alignment: .leading)
            content()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}

