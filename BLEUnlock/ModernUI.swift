import Cocoa
import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

// MARK: - Signal Strength Bars (Apple Control Center Style)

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

struct ControlCenterPopoverView: View {
    @ObservedObject var store: BLEUnlockUIStore
    var onClose: () -> Void
    var onOpenSettings: (SettingsTab) -> Void
    var onOpenPassword: () -> Void
    var onLockNow: () -> Void
    var onOpenBluetoothSettings: () -> Void
    var onOpenAbout: () -> Void
    var onOpenLogs: () -> Void
    var onOpenCalibration: () -> Void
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

            if let statusCard = popoverStatusSummary {
                HStack(spacing: 7) {
                    Image(systemName: statusCard.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(statusCard.color)
                    Text(statusCard.text)
                        .font(.system(size: 11))
                        .foregroundColor(statusCard.isWarning ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if statusCard.showResetBreaker {
                        Button(t("ui_password_breaker_reset_btn")) {
                            store.resetPasswordUnlockBreaker()
                        }
                        .controlSize(.mini)
                    } else {
                        Button(action: onOpenLogs) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(.secondary.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                        .help(t("ui_view_logs"))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(statusCard.isWarning ? statusCard.color.opacity(0.10) : Color.primary.opacity(0.03))
                .contentShape(Rectangle())
                .onTapGesture {
                    if !statusCard.showResetBreaker {
                        onOpenLogs()
                    }
                }

                hairline
            }

            if let suggestion = store.falseLockSuggestion {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "lightbulb.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                        Text(String(format: t("ui_false_lock_banner_title"), suggestion.eventCount))
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button(action: { store.dismissFalseLockSuggestion() }) {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    HStack(spacing: 6) {
                        if let median = suggestion.medianRSSI {
                            Text(String(format: t("ui_false_lock_banner_rssi"), median, suggestion.recommendedLockRSSI))
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button(String(format: t("ui_false_lock_relax_btn"), suggestion.recommendedLockRSSI)) {
                            store.applyFalseLockRelaxation()
                        }
                        .controlSize(.mini)
                        Button(t("ui_calib_wizard_open_btn")) {
                            onClose()
                            onOpenCalibration()
                        }
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.09))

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

            if !store.recentDevices.isEmpty {
                hairline

                // Recent devices section: previously selected devices that were removed.
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(t("ui_recent_devices"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 9)
                    .padding(.bottom, 2)

                    if store.recentDevices.count <= 4 {
                        VStack(spacing: 2) {
                            ForEach(store.recentDevices) { row in
                                deviceRowView(row)
                            }
                        }
                        .padding(.horizontal, 6)
                    } else {
                        ScrollView(.vertical, showsIndicators: true) {
                            VStack(spacing: 2) {
                                ForEach(store.recentDevices) { row in
                                    deviceRowView(row)
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                        }
                        .frame(height: 160)
                    }
                }
                .padding(.bottom, 8)
            }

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

    private static let popoverTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    private var popoverStatusSummary: (symbol: String, color: Color, text: String, isWarning: Bool, showResetBreaker: Bool)? {
        if store.passwordBreakerTripped {
            return ("exclamationmark.triangle.fill", .orange, t("ui_password_breaker_title"), true, true)
        }
        if let blocker = store.activeLockBlockerHint {
            return ("shield.lefthalf.filled", .orange, blocker, true, false)
        }
        let relevant: Set<ActivityEventKind> = [.unlocked, .woke, .lockedAway, .lockedSignalLost, .lockedManual,
                                                .lockedAntiTamper, .lockUnconfirmed, .lockCanceled, .intruded]
        if let latest = store.activityHistory.first(where: { relevant.contains($0.kind) }),
           Date().timeIntervalSince(latest.date) <= 12 * 3600 {
            let timeStr = Self.popoverTimeFormatter.string(from: latest.date)
            let kindLabel: (String, String, Color) = {
                switch latest.kind {
                case .unlocked, .woke: return ("lock.open.fill", t("ui_event_unlocked"), .green)
                case .lockedAway: return ("lock.fill", t("ui_event_locked_away"), .orange)
                case .lockedManual: return ("lock.fill", t("ui_event_locked_manual"), .secondary)
                case .lockedAntiTamper: return ("lock.shield.fill", t("ui_lock_anti_tamper"), .orange)
                case .lockUnconfirmed: return ("exclamationmark.triangle.fill", t("ui_lock_unconfirmed"), .red)
                case .lockedSignalLost: return ("wifi.slash", t("ui_event_locked_lost"), .orange)
                case .lockCanceled: return ("arrow.uturn.backward.circle.fill", t("ui_event_lock_canceled"), .accentColor)
                case .intruded: return ("exclamationmark.shield.fill", t("ui_trigger_intruded"), .red)
                default: return ("info.circle", "", .secondary)
                }
            }()
            let cleanName = ActivityHistoryInsightsBuilder.normalizedTriggerDeviceName(latest.deviceName)
            let devPart = cleanName.map { " · \($0)" } ?? ""
            let rssiPart = latest.rssi.map { " (\($0) dBm)" } ?? ""
            return (kindLabel.0, kindLabel.2, "\(timeStr) \(kindLabel.1)\(devPart)\(rssiPart)", false, false)
        }
        return nil
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.09))
            .frame(height: 0.5)
    }
}

// MARK: - Apple System Settings Style Window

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

struct SettingsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.07))
            .frame(height: 0.5)
            .padding(.leading, 14)
    }
}

// MARK: - Shared Wi-Fi SSID Selector (Select / Current Wi-Fi / Manual Input)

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

