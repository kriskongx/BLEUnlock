import Cocoa
import SwiftUI

struct OnboardingWizardView: View {
    @ObservedObject var store: BLEUnlockUIStore
    var onOpenPassword: () -> Void
    var onOpenCalibration: () -> Void
    var onComplete: () -> Void

    @State private var step: Int = 0

    private let totalSteps = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 12) {
                if let icon = NSImage(named: NSImage.applicationIconName) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 48, height: 48)
                        .shadow(color: Color.black.opacity(0.22), radius: 8, x: 0, y: 3)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("ui_onboarding_title"))
                        .font(.system(size: 16, weight: .bold))
                    Text(t("ui_onboarding_subtitle"))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            // Step indicator pills
            HStack(spacing: 6) {
                stepBadge(index: 0, title: t("ui_onboarding_step1_title"))
                stepBadge(index: 1, title: t("ui_onboarding_step2_title"))
                stepBadge(index: 2, title: t("ui_onboarding_step3_title"))
            }

            // Step content
            Group {
                switch step {
                case 0:
                    permissionsStep
                case 1:
                    devicesStep
                default:
                    unlockAndCalibrationStep
                }
            }
            .frame(minHeight: 220, maxHeight: 240, alignment: .top)

            // Footer navigation
            HStack {
                if step > 0 {
                    Button(t("ui_onboarding_prev")) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            step -= 1
                        }
                    }
                } else {
                    Button(t("ui_onboarding_skip")) {
                        onComplete()
                    }
                }
                Spacer()
                if step < totalSteps - 1 {
                    Button(t("ui_onboarding_next")) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            step += 1
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button(t("ui_onboarding_finish")) {
                        onComplete()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(.top, 28)
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
        .frame(width: 460)
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            store.refreshNow()
        }
    }

    private func stepBadge(index: Int, title: String) -> some View {
        let isActive = step == index
        let isDone = step > index
        return Button(action: {
            withAnimation(.easeInOut(duration: 0.16)) {
                step = index
            }
        }) {
            HStack(spacing: 5) {
                Image(systemName: isDone ? "checkmark.circle.fill" : "\(index + 1).circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundColor(isActive ? .white : (isDone ? .green : .secondary))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isActive ? Color.accentColor : Color.primary.opacity(0.05))
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                onboardingPermissionRow(
                    symbol: "dot.radiowaves.left.and.right",
                    title: t("ui_permission_bluetooth"),
                    caption: t("ui_permission_bluetooth_caption"),
                    granted: store.hasBluetoothPermission,
                    action: { store.openBluetoothPrivacySettings() }
                )
                SettingsRowDivider()
                onboardingPermissionRow(
                    symbol: "figure.walk.circle",
                    title: t("ui_permission_accessibility"),
                    caption: t("ui_permission_accessibility_caption"),
                    granted: store.hasAccessibilityPermission,
                    action: { store.openAccessibilitySettings() }
                )
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

            HStack {
                Text(t("ui_onboarding_perm_hint"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(t("ui_refresh")) {
                    store.recheckPermissions()
                }
                .controlSize(.small)
            }
        }
    }

    private func onboardingPermissionRow(
        symbol: String,
        title: String,
        caption: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(granted ? .green : .orange)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 8)
            if granted {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text(t("ui_permission_granted"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.green)
                }
            } else {
                Button(t("ui_permission_open_settings")) {
                    action()
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var devicesStep: some View {
        let combined = store.monitoredDevices + store.nearbyDevices
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("ui_onboarding_devices_hint"))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                Spacer()
                if store.isScanning {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.65)
                        .frame(width: 12, height: 12)
                }
                Button(t("ui_refresh")) {
                    store.refreshNow()
                }
                .controlSize(.small)
            }

            ScrollView {
                if combined.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 20))
                            .foregroundColor(.secondary)
                        Text(t("ui_onboarding_devices_empty"))
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 42)
                } else {
                    VStack(spacing: 4) {
                        ForEach(combined) { row in
                            onboardingDeviceRow(row)
                        }
                    }
                    .padding(6)
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
        }
    }

    private func onboardingDeviceRow(_ row: UIDeviceRow) -> some View {
        Button(action: {
            store.toggleDevice(row.id)
        }) {
            HStack(spacing: 9) {
                Image(systemName: row.isMonitored ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundColor(row.isMonitored ? .accentColor : .secondary.opacity(0.6))
                Image(systemName: row.symbolName)
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    if let model = row.subtitle, !model.isEmpty {
                        Text(model)
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if let rssi = row.rssi {
                    Text("\(rssi) dBm")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(row.isMonitored ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035))
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var unlockAndCalibrationStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                HStack {
                    Text(t("ui_unlock_mode_title"))
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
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
                    .frame(width: AppPickerWidth.standard)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                if store.proximityUnlockMode == .password || store.proximityUnlockMode == .adaptive {
                    SettingsRowDivider()
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t("ui_unlock_password"))
                                .font(.system(size: 12.5, weight: .medium))
                            Text(store.hasStoredPassword ? t("ui_password_stored_caption") : t("password_not_set"))
                                .font(.system(size: 11))
                                .foregroundColor(store.hasStoredPassword ? .green : .orange)
                        }
                        Spacer()
                        Button(store.hasStoredPassword ? t("ui_change_password") : t("set_password")) {
                            onOpenPassword()
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                }

                SettingsRowDivider()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("ui_calib_wizard_title"))
                            .font(.system(size: 12.5, weight: .medium))
                        Text(t("ui_onboarding_calib_hint"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(t("ui_calib_wizard_open_btn")) {
                        onOpenCalibration()
                    }
                    .controlSize(.small)
                    .disabled(store.monitoredDevices.isEmpty)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
        }
    }
}
