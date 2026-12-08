import Cocoa
import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

private struct SettingsTabBarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 46
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

private struct SettingsAnchorBodyHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 620
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 100 { value = next }
    }
}

private struct SettingsCurrentBodyHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 620
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 100 { value = next }
    }
}

@available(macOS 12.0, *)
struct BLEUnlockSettingsView: View {
    @ObservedObject var store: BLEUnlockUIStore
    var onOpenPassword: () -> Void
    var onClearPassword: () -> Void
    var onOpenAbout: () -> Void
    var onOpenLogs: () -> Void
    var onOpenQuickActions: () -> Void
    var onOpenSchedule: () -> Void
    var onOpenWiFiProfiles: () -> Void
    var onOpenAssertionWhitelist: () -> Void
    var onOpenWebDAV: () -> Void
    var onOpenScriptsManager: () -> Void
    var onOpenNotificationsManager: () -> Void
    var onOpenActivityHistory: () -> Void
    var onOpenCalibrationWizard: () -> Void
    var onOpenURLSchemeGuide: () -> Void
    var onResetFactoryDefaults: () -> Void
    var onStartRecordingShortcut: (HotKeyAction) -> Void
    var onCancelRecordingShortcut: () -> Void
    var onPreferredContentHeightChange: (CGFloat) -> Void

    @State private var hoveredTab: SettingsTab? = nil
    @State private var measuredTabBarHeight: CGFloat = 46
    @State private var anchorBodyHeight: CGFloat = 620
    @State private var hasMeasuredAnchorHeight: Bool = false
    @State private var currentBodyHeight: CGFloat = 620
    @State private var testingSnapshot: Bool = false
    @State private var testSnapshotStatus: (ok: Bool, text: String)? = nil
    @State private var draggingAppGuardID: UUID? = nil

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
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: SettingsTabBarHeightKey.self, value: geo.size.height)
                }
            )

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)

            ScrollView(.vertical, showsIndicators: currentBodyHeight > displayBodyHeight + 1) {
                VStack(alignment: .leading, spacing: 12) {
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
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(width: 460, alignment: .topLeading)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: SettingsCurrentBodyHeightKey.self, value: geo.size.height)
                    }
                )
            }
            .id(store.selectedTab)
            .frame(height: displayBodyHeight)
        }
        .frame(width: 460)
        // Only mount a one-shot hidden measurer when opened on a non-proximity tab before the anchor height is known.
        .background(
            Group {
                if store.selectedTab != .proximity && !hasMeasuredAnchorHeight {
                    VStack(alignment: .leading, spacing: 12) {
                        proximityTab
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .frame(width: 460, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: SettingsAnchorBodyHeightKey.self, value: geo.size.height)
                        }
                    )
                    .hidden()
                    .allowsHitTesting(false)
                }
            }
        )
        .onPreferenceChange(SettingsTabBarHeightKey.self) { h in
            guard h > 0, abs(h - measuredTabBarHeight) > 0.5 else { return }
            measuredTabBarHeight = h
            reportPreferredHeight()
        }
        .onPreferenceChange(SettingsAnchorBodyHeightKey.self) { h in
            guard h > 100 else { return }
            hasMeasuredAnchorHeight = true
            guard abs(h - anchorBodyHeight) > 0.5 else { return }
            anchorBodyHeight = h
            reportPreferredHeight()
        }
        .onPreferenceChange(SettingsCurrentBodyHeightKey.self) { h in
            guard h > 100 else { return }
            if abs(h - currentBodyHeight) > 0.5 {
                currentBodyHeight = h
            }
            if store.selectedTab == .proximity {
                hasMeasuredAnchorHeight = true
                if abs(h - anchorBodyHeight) > 0.5 {
                    anchorBodyHeight = h
                    reportPreferredHeight()
                }
            }
        }
        .onAppear {
            reportPreferredHeight()
        }
    }

    private var displayBodyHeight: CGFloat {
        let screenHeight = NSScreen.main?.visibleFrame.height ?? 900
        let maxAllowed = max(460, floor(screenHeight - 120))
        return min(anchorBodyHeight, maxAllowed)
    }

    private func reportPreferredHeight() {
        let total = ceil(measuredTabBarHeight + 1 + displayBodyHeight)
        onPreferredContentHeightChange(total)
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
                        liveRSSI: store.strongestRSSI,
                        onCalibrateCurrent: { store.calibrateUnlockThresholdToCurrentRSSI() }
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
                        liveRSSI: store.strongestRSSI,
                        onCalibrateCurrent: { store.calibrateLockThresholdToCurrentRSSI() }
                    )
                }

                if store.monitoredDevices.count > 1 {
                    SettingsRowDivider()
                    HStack {
                        Text(t("lock_device_logic"))
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: Binding(get: { store.lockLogic }, set: { store.setLockLogic($0) })) {
                            Text(t("any_short")).tag(LockDeviceLogic.anyAway)
                            Text(t("all_short")).tag(LockDeviceLogic.allAway)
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
                SettingsRowDivider()
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_calib_wizard_row_title"))
                            .font(.system(size: 13))
                        Text(t("ui_calib_wizard_row_caption"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 6)
                    Button(t("ui_calib_wizard_open_btn")) {
                        onOpenCalibrationWizard()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }

            // Active Schedule, Pause & Wi-Fi Profile Policy card
            SettingsCard(title: t("ui_pause_policy_section")) {
                HStack(spacing: 8) {
                    let scheduleActiveNow = store.autoLockSchedule.isActive(at: Date())
                    Circle()
                        .fill(
                            !store.autoLockSchedule.enabled
                                ? Color.green
                                : (scheduleActiveNow ? Color.green : Color.orange)
                        )
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_schedule_row_title"))
                            .font(.system(size: 13))
                        Text(scheduleSummaryCaption)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button(action: {
                        onOpenSchedule()
                    }) {
                        Text(t("ui_schedule_configure_btn"))
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .frame(width: 118)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

                SettingsRowDivider()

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

                SettingsRowDivider()

                HStack(spacing: 8) {
                    Circle()
                        .fill(store.activeWiFiProfileName != nil ? Color.green : (store.wifiProfiles.isEmpty ? Color.secondary.opacity(0.35) : Color.accentColor))
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_profiles_row_title"))
                            .font(.system(size: 13))
                        Text(wifiProfilesSummaryCaption)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button(action: {
                        onOpenWiFiProfiles()
                    }) {
                        Text(t("ui_manage_ellipsis"))
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .frame(width: 118)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
        }
    }

    private var wifiProfilesSummaryCaption: String {
        if let active = store.activeWiFiProfileName {
            return String(format: t("ui_profiles_summary_active"), active)
        }
        let enabledCount = store.wifiProfiles.filter(\.enabled).count
        if store.wifiProfiles.isEmpty {
            return t("ui_profiles_summary_empty")
        }
        return String(format: t("ui_profiles_summary_count"), enabledCount)
    }

    private var scheduleSummaryCaption: String {
        let s = store.autoLockSchedule
        guard s.enabled else { return t("ui_schedule_all_day") }
        let daysDesc: String
        if s.activeWeekdays == AutoLockSchedule.allWeekdays {
            daysDesc = t("ui_schedule_everyday")
        } else if s.activeWeekdays == AutoLockSchedule.workWeekdays {
            daysDesc = t("ui_schedule_weekdays")
        } else {
            daysDesc = String(format: t("ui_schedule_days_count"), s.activeWeekdays.count)
        }
        let stateTag = s.isActive(at: Date()) ? t("ui_schedule_state_active") : t("ui_schedule_state_inactive")
        return "\(daysDesc) · \(s.formattedRange)（\(stateTag)）"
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
        VStack(alignment: .leading, spacing: 10) {
            SettingsCard(title: t("wake_settings")) {
                toggleRow(
                    title: t("wake_on_proximity"),
                    isOn: Binding(get: { store.wakeOnProximity }, set: { store.setWakeOnProximity($0) })
                )
                SettingsRowDivider()
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("ui_unlock_mode_title"))
                            .font(.system(size: 13))
                        Text(unlockModeCaption(store.proximityUnlockMode))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 8)
                    Picker("", selection: Binding(
                        get: { store.proximityUnlockMode },
                        set: { store.setProximityUnlockMode($0) }
                    )) {
                        Text(t("ui_unlock_mode_adaptive")).tag(ProximityUnlockMode.adaptive)
                        Text(t("ui_unlock_mode_password")).tag(ProximityUnlockMode.password)
                        Text(t("ui_unlock_mode_watch")).tag(ProximityUnlockMode.appleWatch)
                        Text(t("ui_unlock_mode_wake_only")).tag(ProximityUnlockMode.wakeOnly)
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 152)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                if store.proximityUnlockMode == .adaptive {
                    SettingsRowDivider()
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("ui_adaptive_fallback_delay_title"))
                                .font(.system(size: 13))
                            Text(t("ui_adaptive_fallback_delay_caption"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 8)
                        Picker("", selection: Binding(
                            get: { store.adaptiveWatchFallbackSeconds },
                            set: { store.setAdaptiveWatchFallbackSeconds($0) }
                        )) {
                            ForEach(AdaptiveUnlockPolicy.supportedFallbackDelayOptions, id: \.self) { sec in
                                Text("\(sec) " + t("seconds")).tag(sec)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 84)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    if !store.hasStoredPassword {
                        SettingsRowDivider()
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.orange)
                            Text(t("ui_adaptive_missing_password_hint"))
                                .font(.system(size: 11))
                                .foregroundColor(.orange)
                            Spacer(minLength: 8)
                            Button(t("set_password")) {
                                onOpenPassword()
                            }
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                }
                if store.proximityUnlockMode != .wakeOnly {
                    SettingsRowDivider()
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("ui_intruded_only_when_away"))
                                .font(.system(size: 13))
                            Text(t("ui_intruded_only_when_away_caption"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { store.intrudedOnlyWhenAway },
                            set: { store.setIntrudedOnlyWhenAway($0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }

            SettingsCard(title: t("ui_lock_behavior")) {
                toggleRow(
                    title: NSLocalizedString("prevent_lock_while_active", value: "Prevent Locking While Mac Is in Use", comment: ""),
                    isOn: Binding(get: { store.preventLockWhileActive }, set: { store.setPreventLockWhileActive($0) })
                )
                SettingsRowDivider()
                HStack(spacing: 8) {
                    Text(t("ui_prevent_lock_presentation"))
                        .font(.system(size: 13))
                    Spacer()
                    if store.preventLockDuringPresentation {
                        Button(action: {
                            onOpenAssertionWhitelist()
                        }) {
                            let count = store.ignoredAssertionProcesses.count
                            Text(count > 0 ? String(format: t("ui_assertion_whitelist_count"), count) : t("ui_assertion_whitelist_btn"))
                                .font(.system(size: 11))
                        }
                        .controlSize(.small)
                    }
                    Toggle("", isOn: Binding(get: { store.preventLockDuringPresentation }, set: { store.setPreventLockDuringPresentation($0) }))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                SettingsRowDivider()
                toggleRow(
                    title: t("ui_prevent_lock_call"),
                    isOn: Binding(get: { store.preventLockDuringCall }, set: { store.setPreventLockDuringCall($0) })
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
                if store.showPreLockCountdown {
                    SettingsRowDivider()
                    HStack {
                        Text(t("ui_prelock_snooze_duration"))
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: Binding(
                            get: { store.preLockSnoozeSeconds },
                            set: { store.setPreLockSnoozeSeconds($0) }
                        )) {
                            Text("30 " + t("seconds")).tag(30)
                            Text("1 " + t("minute")).tag(60)
                            Text("5 " + t("minutes")).tag(300)
                            Text("10 " + t("minutes")).tag(600)
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 118)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
                SettingsRowDivider()
                HStack {
                    Text(t("ui_manual_lock_grace"))
                        .font(.system(size: 13))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { store.manualLockGraceSeconds },
                        set: { store.setManualLockGraceSeconds($0) }
                    )) {
                        Text(t("ui_threshold_off")).tag(0)
                        Text("10 " + t("seconds")).tag(10)
                        Text("15 " + t("seconds")).tag(15)
                        Text("30 " + t("seconds")).tag(30)
                        Text("1 " + t("minute")).tag(60)
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 118)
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
                    title: t("ui_mute_audio_on_lock"),
                    isOn: Binding(get: { store.muteAudioOnLock }, set: { store.setMuteAudioOnLock($0) })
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
                WiFiSSIDSelectorBlock(
                    store: store,
                    title: t("ui_trusted_wifi_row_title"),
                    horizontalPadding: 14,
                    titleFontSize: 13,
                    selectedSSIDs: store.trustedWiFiSSIDs,
                    onToggle: { store.toggleTrustedWiFi($0) },
                    onAdd: { store.addTrustedWiFi($0) },
                    onRemove: { store.removeTrustedWiFi($0) },
                    onMove: { store.moveTrustedWiFi(from: $0, to: $1) }
                )
            }

            SettingsCard(
                title: t("ui_app_guard_section"),
                footer: t("ui_app_guard_footer")
            ) {
                HStack(spacing: 8) {
                    Text(t("ui_app_guard_row_title"))
                        .font(.system(size: 13))
                    Spacer()
                    Menu {
                        let running = store.runningUserApplications()
                        if !running.isEmpty {
                            Section(header: Text(t("ui_app_guard_running_header"))) {
                                ForEach(running, id: \.bundleIdentifier) { app in
                                    let already = store.appLockGuardRules.contains {
                                        $0.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
                                    }
                                    Button(already ? "✓ \(app.appName)" : app.appName) {
                                        store.addAppLockGuardRule(bundleIdentifier: app.bundleIdentifier, appName: app.appName, matchMode: .frontmost)
                                    }
                                }
                            }
                            Divider()
                        }
                        Button(t("ui_app_guard_choose_app")) {
                            store.pickApplicationForLockGuard()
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
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

                ForEach(store.appLockGuardRules) { rule in
                    let isDragging = draggingAppGuardID == rule.id
                    SettingsRowDivider()
                    HStack(spacing: 8) {
                        if store.appLockGuardRules.count > 1 {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(.secondary.opacity(0.65))
                                .frame(width: 14)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(rule.appName)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(rule.enabled ? .primary : .secondary)
                                .lineLimit(1)
                            Text(rule.bundleIdentifier)
                                .font(.system(size: 10).monospaced())
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Picker("", selection: Binding(
                            get: { rule.matchMode },
                            set: { store.setAppLockGuardRuleMatchMode(id: rule.id, mode: $0) }
                        )) {
                            Text(t("ui_app_guard_mode_frontmost")).tag(AppGuardMatchMode.frontmost)
                            Text(t("ui_app_guard_mode_running")).tag(AppGuardMatchMode.running)
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 82)
                        Toggle("", isOn: Binding(
                            get: { rule.enabled },
                            set: { store.setAppLockGuardRuleEnabled(id: rule.id, enabled: $0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        Button(action: { store.removeAppLockGuardRule(id: rule.id) }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary.opacity(0.8))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(isDragging ? Color.accentColor.opacity(0.09) : Color.clear)
                    .contentShape(Rectangle())
                    .onDrag {
                        draggingAppGuardID = rule.id
                        return NSItemProvider(object: rule.id.uuidString as NSString)
                    }
                    .onDrop(
                        of: [.plainText],
                        delegate: ListReorderDropDelegate(
                            targetID: rule.id,
                            draggingID: $draggingAppGuardID,
                            ids: store.appLockGuardRules.map(\.id),
                            onMove: { fromIndex, toIndex in
                                withAnimation(.easeInOut(duration: 0.14)) {
                                    store.moveAppLockGuardRule(from: fromIndex, to: toIndex)
                                }
                            }
                        )
                    )
                }
            }
            .onDrop(of: [.plainText], delegate: DragCleanupDropDelegate(draggingID: $draggingAppGuardID))

            SettingsCard(
                title: t("ui_antitamper_section"),
                footer: t("ui_antitamper_footer")
            ) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_intruder_snapshot_toggle"))
                            .font(.system(size: 13))
                        Text(t("ui_intruder_snapshot_caption"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.intruderSnapshotEnabled },
                        set: { store.setIntruderSnapshotEnabled($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

                if store.intruderSnapshotEnabled {
                    SettingsRowDivider()
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t("ui_intruder_snapshot_push_toggle"))
                                .font(.system(size: 12.5))
                            Text(t("ui_intruder_snapshot_push_caption"))
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.intruderSnapshotSendToNotifications },
                            set: { store.setIntruderSnapshotSendToNotifications($0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)

                    SettingsRowDivider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Button(testingSnapshot ? t("ui_intruder_testing") : t("ui_intruder_test_btn")) {
                                testingSnapshot = true
                                testSnapshotStatus = nil
                                store.testIntruderSnapshot { result in
                                    testingSnapshot = false
                                    switch result {
                                    case .success(let url):
                                        testSnapshotStatus = (true, String(format: t("ui_intruder_test_ok"), url.lastPathComponent))
                                    case .failure(let err):
                                        testSnapshotStatus = (false, err.localizedDescription)
                                    }
                                }
                            }
                            .controlSize(.small)
                            .disabled(testingSnapshot)

                            Button(String(format: t("ui_intruder_open_folder"), store.intruderSnapshotCount)) {
                                store.openIntruderSnapshotsFolder()
                            }
                            .controlSize(.small)

                            Spacer()

                            if store.intruderSnapshotCount > 0 {
                                Button(t("ui_clear_history")) {
                                    store.clearIntruderSnapshots()
                                    testSnapshotStatus = nil
                                }
                                .controlSize(.small)
                            }
                        }
                        if let status = testSnapshotStatus {
                            Text(status.text)
                                .font(.system(size: 10.5))
                                .foregroundColor(status.ok ? .green : .orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }

                SettingsRowDivider()
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_power_unplug_alert_toggle"))
                            .font(.system(size: 13))
                        Text(t("ui_power_unplug_alert_caption"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.powerUnplugAlertEnabled },
                        set: { store.setPowerUnplugAlertEnabled($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }

            SettingsCard(title: t("ui_custom_script_section")) {
                let enabledScriptCount = store.customScripts.filter(\.enabled).count
                let totalScriptCount = store.customScripts.count
                let scriptDotColor: Color = !store.customScriptEnabled
                    ? .secondary.opacity(0.35)
                    : (enabledScriptCount > 0 ? .green : .orange)
                let scriptSummary: String = {
                    if totalScriptCount == 0 {
                        return t("ui_custom_script_summary_empty")
                    }
                    return String(format: t("ui_custom_script_summary_count"), enabledScriptCount, totalScriptCount)
                }()

                HStack(spacing: 10) {
                    Circle()
                        .fill(scriptDotColor)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("ui_custom_script_enable"))
                            .font(.system(size: 13))
                        Text(scriptSummary)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button(t("ui_manage_ellipsis")) {
                        onOpenScriptsManager()
                    }
                    .controlSize(.small)
                    Toggle("", isOn: Binding(get: { store.customScriptEnabled }, set: { enabled in
                        store.setCustomScriptEnabled(enabled)
                    }))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }

            SettingsCard(title: t("ui_event_notif_section")) {
                let enabledChannels = store.eventNotificationChannels.filter(\.enabled)
                let totalChannels = store.eventNotificationChannels.count
                let notifDotColor: Color = !store.eventNotificationsEnabled
                    ? .secondary.opacity(0.35)
                    : (!enabledChannels.isEmpty ? .green : .orange)
                let notifSummary: String = {
                    if totalChannels == 0 {
                        return t("ui_event_notif_summary_empty")
                    }
                    if enabledChannels.isEmpty {
                        return String(format: t("ui_event_notif_summary_none_enabled"), totalChannels)
                    }
                    let names = enabledChannels.prefix(3).map(\.effectiveDisplayName).joined(separator: "、")
                    let suffix = enabledChannels.count > 3 ? "…" : ""
                    return String(format: t("ui_event_notif_summary_active"), enabledChannels.count, names + suffix)
                }()

                HStack(spacing: 10) {
                    Circle()
                        .fill(notifDotColor)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("ui_event_notif_enable"))
                            .font(.system(size: 13))
                        Text(notifSummary)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button(t("ui_manage_ellipsis")) {
                        onOpenNotificationsManager()
                    }
                    .controlSize(.small)
                    Toggle("", isOn: Binding(get: { store.eventNotificationsEnabled }, set: { enabled in
                        store.setEventNotificationsEnabled(enabled)
                    }))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
        }
    }

    private func unlockModeCaption(_ mode: ProximityUnlockMode) -> String {
        switch mode {
        case .adaptive: return t("ui_unlock_mode_adaptive_caption")
        case .password: return t("ui_unlock_mode_password_caption")
        case .appleWatch: return t("ui_unlock_mode_watch_caption")
        case .wakeOnly: return t("ui_unlock_mode_wake_only_caption")
        }
    }

    // MARK: Tab 3 - Global Shortcuts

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
                shortcutRow(title: t("ui_shortcut_toggle_pause"), action: .togglePauseAutoLock)
                SettingsRowDivider()
                shortcutRow(title: t("ui_shortcut_toggle_passive"), action: .togglePassiveMode)
                SettingsRowDivider()
                shortcutRow(title: t("ui_shortcut_rescan_devices"), action: .rescanDevices)
            }

            SettingsCard(title: t("ui_shortcut_quick_entries_section")) {
                shortcutRow(title: t("ui_shortcut_open_settings"), action: .openSettings)
                SettingsRowDivider()
                shortcutRow(title: t("ui_shortcut_open_logs"), action: .openLogs)
                SettingsRowDivider()
                shortcutRow(title: t("ui_shortcut_open_activity_history"), action: .openActivityHistory)
                SettingsRowDivider()
                shortcutRow(title: t("ui_shortcut_open_scripts"), action: .openScriptsManager)
                SettingsRowDivider()
                shortcutRow(title: t("ui_shortcut_open_notifications"), action: .openNotificationsManager)
            }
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
            ZStack {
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
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, (combo != nil && !isRecording) ? 8 : 10)
                    .padding(.trailing, (combo != nil && !isRecording) ? 24 : 10)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)

                if combo != nil && !isRecording {
                    HStack {
                        Spacer(minLength: 0)
                        Button(action: {
                            store.setShortcut(nil, for: action)
                        }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary.opacity(0.85))
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(t("ui_shortcut_clear"))
                    }
                    .padding(.trailing, 2)
                }
            }
            .frame(width: 118, height: 24)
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
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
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

            SettingsCard(
                title: t("ui_startup_appearance_section")
            ) {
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
            }

            SettingsCard(
                title: t("ui_activity_integration_section")
            ) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_activity_history_section"))
                            .font(.system(size: 13))
                        Text(
                            store.activityHistory.isEmpty
                                ? t("ui_activity_history_row_empty")
                                : String(format: t("ui_activity_history_row_count"), store.activityHistory.count)
                        )
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(t("ui_manage_ellipsis")) {
                        onOpenActivityHistory()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                SettingsRowDivider()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_view_logs"))
                            .font(.system(size: 13))
                        Text(t("ui_logs_row_caption"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(t("ui_view_ellipsis")) {
                        onOpenLogs()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                SettingsRowDivider()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_url_scheme_row"))
                            .font(.system(size: 13))
                        Text(t("ui_url_scheme_row_caption"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(t("ui_url_scheme_view_btn")) {
                        onOpenURLSchemeGuide()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                SettingsRowDivider()
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_status_export_row"))
                            .font(.system(size: 13))
                        Text(t("ui_status_export_caption"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if store.externalStatusExportEnabled {
                        Button(t("ui_status_reveal_btn")) {
                            store.openExternalStatusFileInFinder()
                        }
                        .controlSize(.small)
                    }
                    Toggle("", isOn: Binding(
                        get: { store.externalStatusExportEnabled },
                        set: { store.setExternalStatusExportEnabled($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }

            SettingsCard(
                title: t("ui_backup_reset_section")
            ) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_config_backup_row"))
                            .font(.system(size: 13))
                        Text(t("ui_config_backup_caption"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(t("ui_webdav_short")) {
                        onOpenWebDAV()
                    }
                    .controlSize(.small)
                    Button(t("ui_export_short")) {
                        store.exportConfigurationJSON()
                    }
                    .controlSize(.small)
                    Button(t("ui_import_short")) {
                        store.importConfigurationJSON()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                SettingsRowDivider()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_factory_reset_row"))
                            .font(.system(size: 13))
                        Text(t("ui_factory_reset_caption"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(action: {
                        onResetFactoryDefaults()
                    }) {
                        Text(t("ui_factory_reset_btn"))
                            .foregroundColor(.red)
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }

            SettingsCard(
                title: t("ui_about_updates_section")
            ) {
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
                    Button(t("about")) {
                        onOpenAbout()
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
        .padding(.vertical, 7.5)
    }

    private func rssiSliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        liveRSSI: Int? = nil,
        onCalibrateCurrent: (() -> Void)? = nil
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

                    if let calibrate = onCalibrateCurrent {
                        Button(action: calibrate) {
                            Text(t("ui_set_current_rssi_btn"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(.primary.opacity(0.85))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule().fill(Color.primary.opacity(0.08))
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(t("ui_set_current_rssi_help"))
                    }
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

@available(macOS 12.0, *)
struct AboutView: View {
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
                    url: RepositoryLinks.homepage
                )
                SettingsRowDivider()
                aboutLinkRow(
                    symbol: "doc.text",
                    title: t("open_releases"),
                    url: RepositoryLinks.releases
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


// MARK: - URL Scheme Integration Guide Dialog

@available(macOS 12.0, *)
struct URLSchemeGuideView: View {
    private struct CommandEntry: Identifiable {
        let id = UUID()
        let url: String
        let descKey: String
    }

    @ObservedObject var store: BLEUnlockUIStore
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
                                        Button(action: {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(item.url, forType: .string)
                                            copiedURL = item.url
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                                if copiedURL == item.url {
                                                    copiedURL = nil
                                                }
                                            }
                                        }) {
                                            HStack(spacing: 3) {
                                                Image(systemName: copiedURL == item.url ? "checkmark" : "doc.on.doc")
                                                    .font(.system(size: 10))
                                                Text(copiedURL == item.url ? t("ui_copied") : t("ui_copy"))
                                                    .font(.system(size: 10.5, weight: .medium))
                                            }
                                            .foregroundColor(copiedURL == item.url ? .green : .secondary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3.5)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .fill(copiedURL == item.url ? Color.green.opacity(0.14) : Color.primary.opacity(0.06))
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                }
                            }
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                        }
                    }

                    // Live status.json section for SketchyBar / Raycast / Shortcuts
                    VStack(alignment: .leading, spacing: 6) {
                        Text(t("ui_status_json_guide_sec"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 4)

                        let path = store.externalStatusFilePath.isEmpty
                            ? "~/Library/Application Support/BLEUnlock/status.json"
                            : store.externalStatusFilePath
                        let cliSnippet = "jq -r '.state + \" \" + ((.nearestEffectiveRSSI // \"-\") | tostring)' \"\(path)\""

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(t("ui_status_export_caption"))
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button(t("ui_status_reveal_btn")) {
                                    store.openExternalStatusFileInFinder()
                                }
                                .controlSize(.small)
                            }
                            HStack(spacing: 8) {
                                Text(path)
                                    .font(.system(size: 10.5).monospaced())
                                    .foregroundColor(.primary)
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                                Spacer(minLength: 4)
                                Button(copiedURL == path ? t("ui_copied") : t("ui_copy")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(path, forType: .string)
                                    copiedURL = path
                                }
                                .controlSize(.small)
                            }
                            HStack(spacing: 8) {
                                Text(cliSnippet)
                                    .font(.system(size: 10).monospaced())
                                    .foregroundColor(.secondary)
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                                Spacer(minLength: 4)
                                Button(copiedURL == cliSnippet ? t("ui_copied") : t("ui_copy")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(cliSnippet, forType: .string)
                                    copiedURL = cliSnippet
                                }
                                .controlSize(.small)
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(18)
        .frame(minWidth: 500, minHeight: 420)
    }
}


// MARK: - Centered Factory Reset Confirmation Dialog

@available(macOS 12.0, *)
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

@available(macOS 12.0, *)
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

@available(macOS 12.0, *)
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
        .frame(width: 376)
    }

    private func addEnteredProcess() {
        let trimmed = inputProcessName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addIgnoredAssertionProcess(trimmed)
        inputProcessName = ""
    }
}

// MARK: - Device Calibration Sheet & Pre-Lock Countdown HUD

@available(macOS 12.0, *)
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
