import SwiftUI
import AppKit

private extension ReturnBrief.Kind {
    var label: String {
        switch self {
        case .away: return t("ui_brief_away")
        case .lost: return t("ui_brief_lost")
        case .locked: return t("ui_brief_locked")
        case .alreadyLocked: return t("ui_brief_already_locked")
        case .relocked: return t("ui_lock_anti_tamper")
        case .unconfirmed: return t("ui_lock_unconfirmed")
        case .unusualUnlock: return t("ui_brief_unusual")
        case .unplugged: return t("ui_brief_unplugged")
        case .pluggedIn: return t("ui_brief_plugged")
        case .mediaPaused: return t("ui_brief_paused")
        case .backupSaved: return t("ui_brief_backup_saved")
        case .backupFailed: return t("ui_brief_backup_failed")
        case .uploadSaved: return t("ui_brief_upload_saved")
        case .uploadFailed: return t("ui_brief_upload_failed")
        case .scriptRan: return t("ui_event_script_ok")
        case .scriptFailed: return t("ui_event_script_fail")
        case .approached: return t("ui_brief_approach")
        case .unlocked: return t("ui_brief_unlocked")
        }
    }

    var symbol: String {
        switch self {
        case .away: return "figure.walk"
        case .lost: return "antenna.radiowaves.left.and.right"
        case .locked, .alreadyLocked, .relocked: return "lock.fill"
        case .unconfirmed, .unusualUnlock: return "exclamationmark.shield.fill"
        case .unplugged: return "bolt.slash.fill"
        case .pluggedIn: return "bolt.fill"
        case .mediaPaused: return "pause.fill"
        case .backupSaved, .backupFailed: return "folder.fill"
        case .uploadSaved, .uploadFailed: return "icloud.and.arrow.up.fill"
        case .scriptRan, .scriptFailed: return "terminal.fill"
        case .approached: return "wave.3.right"
        case .unlocked: return "lock.open.fill"
        }
    }

    var tint: Color {
        switch self {
        case .unusualUnlock, .unconfirmed, .unplugged, .backupFailed, .uploadFailed, .scriptFailed:
            return .orange
        case .unlocked, .pluggedIn:
            return .green
        case .approached:
            return .teal
        case .away, .lost, .locked, .alreadyLocked, .relocked:
            return .accentColor
        case .mediaPaused, .backupSaved, .uploadSaved, .scriptRan:
            return .secondary
        }
    }
}

private enum BriefText {
    private static let shortTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let standardTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private static let monthDayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MM/dd"
        return df
    }()

    static func duration(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        let roundedSeconds = Int(clamped.rounded())
        if roundedSeconds < 60 {
            return String(format: t("ui_brief_seconds"), roundedSeconds)
        }
        let totalMinutes = max(1, Int((clamped / 60.0).rounded()))
        if totalMinutes < 60 {
            return String(format: t("ui_pause_duration_mins"), totalMinutes)
        }
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if mins == 0 {
            return String(format: t("ui_brief_hours_exact"), hours)
        }
        return String(format: t("ui_brief_hours"), hours, mins)
    }

    static func clock(_ date: Date, seconds: Bool = false) -> String {
        (seconds ? standardTimeFormatter : shortTimeFormatter).string(from: date)
    }

    static func dayHeading(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().weekday(.abbreviated))
    }

    static func isCrossDay(_ brief: ReturnBrief) -> Bool {
        guard let end = brief.endedAt else { return false }
        return !Calendar.current.isDate(brief.startedAt, inSameDayAs: end)
    }

    /// Compact single-line range for sidebar cards (date is already shown above).
    static func sidebarRange(_ brief: ReturnBrief) -> String {
        guard let end = brief.endedAt else { return clock(brief.startedAt) }
        if !Calendar.current.isDate(brief.startedAt, inSameDayAs: end) {
            return "\(clock(brief.startedAt)) – \(monthDayFormatter.string(from: end)) \(clock(end))"
        }
        return "\(clock(brief.startedAt)) – \(clock(end))"
    }

    /// Full range with month/day on both ends when spanning across midnight.
    static func fullRange(_ brief: ReturnBrief) -> String {
        guard let end = brief.endedAt else { return clock(brief.startedAt) }
        if !Calendar.current.isDate(brief.startedAt, inSameDayAs: end) {
            return "\(monthDayFormatter.string(from: brief.startedAt)) \(clock(brief.startedAt)) – \(monthDayFormatter.string(from: end)) \(clock(end))"
        }
        return "\(clock(brief.startedAt)) – \(clock(end))"
    }

    static func lockStatus(_ brief: ReturnBrief) -> String? {
        guard let seconds = brief.lockDelay else { return brief.firstLock?.kind.label }
        return seconds > 0 ? String(format: t("ui_brief_lock_delay"), seconds) : t("ui_brief_locked")
    }

    static func today(_ totals: ReturnBriefStore.DayTotals) -> String {
        guard totals.visits > 0 else { return t("ui_brief_today_empty") }
        let dur = duration(totals.seconds)
        if totals.clippedFromPriorDay {
            if totals.visits == 1 {
                return String(format: t("ui_brief_once_since_midnight"), dur)
            }
            return String(format: t("ui_brief_totals_since_midnight"), totals.visits, dur)
        }
        if totals.visits == 1 {
            return String(format: t("ui_brief_once"), dur)
        }
        return String(format: t("ui_brief_totals"), totals.visits, dur)
    }

    static func centerSummary(today: ReturnBriefStore.DayTotals, week: (visits: Int, seconds: TimeInterval)) -> String {
        guard week.visits > 0 else { return t("ui_brief_today_empty") }
        if today.visits == 0 {
            return String(format: t("ui_brief_week_summary_only"), week.visits, duration(week.seconds))
        }
        let todayText = Self.today(today)
        if week.visits == today.visits && !today.clippedFromPriorDay {
            return todayText
        }
        let weekPart = String(format: t("ui_brief_week_part"), week.visits, duration(week.seconds))
        return "\(todayText) · \(weekPart)"
    }

    static func elapsedOffset(_ seconds: TimeInterval) -> String {
        let n = max(0, Int(seconds.rounded()))
        if n == 0 { return t("ui_brief_offset_start") }
        if n < 60 { return "+\(n)s" }
        if n < 3600 {
            let m = n / 60
            let s = n % 60
            return s == 0 ? "+\(m)m" : "+\(m)m \(s)s"
        }
        let totalMinutes = max(1, Int((max(0, seconds) / 60.0).rounded()))
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        return m == 0 ? "+\(h)h" : "+\(h)h \(m)m"
    }
}

/// Accept the first click without activating the menu bar application.
final class ReturnBriefHostingView: NSHostingView<ReturnBriefCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A compact icon action for the top-right corner of the brief card.
private struct BriefIconButton: View {
    let symbol: String
    let help: String
    var tint: Color? = nil
    var prominent = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(prominent ? .white : (hovering ? .primary : .secondary))
                .frame(width: 24, height: 24)
                .background(
                    Circle().fill(
                        prominent
                            ? (tint ?? .accentColor).opacity(hovering ? 1.0 : 0.88)
                            : Color.primary.opacity(hovering ? 0.12 : 0.07)
                    )
                )
                .overlay(Circle().strokeBorder(
                    prominent ? Color.white.opacity(0.12) : Color.primary.opacity(0.08),
                    lineWidth: 0.6))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hovering = $0 }
    }
}

private struct BriefSidebarTimelineRow: View {
    let brief: ReturnBrief
    let isSelected: Bool
    let isLastInDay: Bool
    let action: () -> Void
    @State private var hovering = false

    private var crossDay: Bool { BriefText.isCrossDay(brief) }

    private var nodeColor: Color {
        if brief.needsAcknowledgement { return .orange }
        if isSelected { return .accentColor }
        return Color.secondary.opacity(0.55)
    }

    var body: some View {
        HStack(spacing: 6) {
            // Left vertical timeline rail + node
            GeometryReader { geo in
                let midX = geo.size.width / 2
                let midY = geo.size.height / 2
                ZStack {
                    // Upper stem (always connects to day header or prior session in same day)
                    Path { p in
                        p.move(to: CGPoint(x: midX, y: 0))
                        p.addLine(to: CGPoint(x: midX, y: midY))
                    }
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 1.5)

                    // Lower stem (only if another session follows in the same day)
                    if !isLastInDay {
                        Path { p in
                            p.move(to: CGPoint(x: midX, y: midY))
                            p.addLine(to: CGPoint(x: midX, y: geo.size.height))
                        }
                        .stroke(Color.secondary.opacity(0.22), lineWidth: 1.5)
                    }

                    // Node dot with clean halo
                    if isSelected || brief.needsAcknowledgement {
                        Circle()
                            .fill(nodeColor.opacity(0.20))
                            .frame(width: 15, height: 15)
                            .position(x: midX, y: midY)
                    }
                    Circle()
                        .fill(Color(NSColor.windowBackgroundColor))
                        .frame(width: isSelected ? 10 : 9, height: isSelected ? 10 : 9)
                        .position(x: midX, y: midY)
                    Circle()
                        .fill(nodeColor)
                        .frame(width: isSelected ? 7.5 : 6, height: isSelected ? 7.5 : 6)
                        .position(x: midX, y: midY)
                }
            }
            .frame(width: 18)

            Button(action: action) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(BriefText.sidebarRange(brief))
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if crossDay {
                            Text(t("ui_brief_cross_day"))
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(isSelected ? .accentColor : .secondary)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule().fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.07))
                                )
                        }
                        if brief.hasAlerts {
                            Image(systemName: brief.needsAcknowledgement ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .font(.system(size: 10.5))
                                .foregroundColor(brief.needsAcknowledgement ? .orange : .secondary)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(BriefText.duration(brief.duration))
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundColor(isSelected ? .accentColor : .secondary)
                        Spacer(minLength: 2)
                        Text(String(format: t("ui_brief_event_count"), brief.events.count))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundColor(Color.secondary.opacity(0.68))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9)
                .padding(.vertical, 7.5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            isSelected
                                ? Color.accentColor.opacity(0.15)
                                : (hovering ? Color.primary.opacity(0.055) : Color.clear)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isSelected
                                ? Color.accentColor.opacity(0.35)
                                : (hovering ? Color.primary.opacity(0.08) : Color.clear),
                            lineWidth: isSelected ? 1 : 0.7
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.vertical, 2.5)
            .onHover { hovering = $0 }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct BriefSidebarDayHeader: View {
    let date: Date
    let count: Int
    let isFirstSection: Bool

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { geo in
                let midX = geo.size.width / 2
                let dotY = geo.size.height / 2
                ZStack {
                    // Downward stem connecting day header into its first session
                    Path { p in
                        p.move(to: CGPoint(x: midX, y: dotY))
                        p.addLine(to: CGPoint(x: midX, y: geo.size.height))
                    }
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 1.5)

                    Circle()
                        .fill(Color(NSColor.windowBackgroundColor))
                        .frame(width: 8, height: 8)
                        .position(x: midX, y: dotY)
                    Circle()
                        .strokeBorder(Color.secondary.opacity(0.55), lineWidth: 1.5)
                        .frame(width: 6.5, height: 6.5)
                        .position(x: midX, y: dotY)
                }
            }
            .frame(width: 18, height: 24)

            Text(BriefText.dayHeading(date))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if count > 1 {
                Text("×\(count)")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundColor(Color.secondary.opacity(0.72))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
        }
        .padding(.top, isFirstSection ? 2 : 10)
        .padding(.trailing, 4)
    }
}

/// A fixed-width, content-sized panel that never takes keyboard focus on return.
struct ReturnBriefCard: View {
    let brief: ReturnBrief
    let options: ReturnBriefSettings
    let today: ReturnBriefStore.DayTotals
    let openTimeline: () -> Void
    let close: () -> Void

    private struct Row {
        let symbol: String
        let text: String
        let count: Int
        let tint: Color
        let emphasized: Bool
    }

    private var accent: Color { brief.hasAlerts ? .orange : .accentColor }

    private var highlights: [ReturnBrief.Kind] {
        let unique = brief.events.reduce(into: [ReturnBrief.Kind]()) { list, event in
            if !list.contains(event.kind) && (event.kind.isAlert || event.kind.isVisible(in: options)) {
                list.append(event.kind)
            }
        }
        let normal: [ReturnBrief.Kind] = [.pluggedIn, .backupSaved, .uploadSaved, .mediaPaused, .scriptRan]
        return unique.filter(\.isAlert) + unique.filter { normal.contains($0) }
    }

    private var rows: [Row] {
        var result: [Row] = highlights.prefix(4).map { kind in
            Row(symbol: kind.symbol,
                text: kind.label,
                count: brief.events.filter { $0.kind == kind }.count,
                tint: kind.isAlert ? .orange : .secondary,
                emphasized: kind.isAlert)
        }
        if options.showSecurity {
            if let status = BriefText.lockStatus(brief) {
                result.append(Row(symbol: "lock.fill", text: status, count: 1,
                                  tint: .secondary, emphasized: false))
            }
            if brief.firstLock != nil && !brief.events.contains(where: { $0.kind == .unusualUnlock }) {
                result.append(Row(symbol: "checkmark.shield.fill", text: t("ui_brief_no_unlock_alert"),
                                  count: 1, tint: .green, emphasized: false))
            }
        }
        return result
    }

    private func row(_ item: Row) -> some View {
        HStack(spacing: 9) {
            Image(systemName: item.symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(item.tint)
                .frame(width: 17)
            Text(item.text)
                .font(.system(size: 12.5, weight: item.emphasized ? .medium : .regular))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
            if item.count > 1 {
                Text("×\(item.count)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
            Spacer(minLength: 0)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.32), accent.opacity(0.12)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(accent.opacity(0.24), lineWidth: 0.8)
                Image(systemName: brief.hasAlerts ? "exclamationmark.triangle.fill" : "hand.wave.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(accent)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(t("ui_brief_welcome"))
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundColor(.primary)
                HStack(spacing: 5) {
                    Text(BriefText.fullRange(brief))
                    Text("·")
                    Text(BriefText.duration(brief.duration))
                        .fontWeight(.medium)
                        .foregroundColor(.primary)
                }
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundColor(.secondary)
                .lineLimit(1)
            }
            .padding(.top, 1)
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                BriefIconButton(symbol: "list.bullet",
                                help: t("ui_brief_timeline_button"),
                                action: openTimeline)
                if brief.needsAcknowledgement {
                    BriefIconButton(symbol: "checkmark",
                                    help: t("ui_brief_ack"),
                                    tint: accent,
                                    prominent: true,
                                    action: close)
                } else {
                    BriefIconButton(symbol: "xmark",
                                    help: t("ui_close"),
                                    action: close)
                }
            }
        }
    }

    private var alertBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
            Text(String(format: t("ui_brief_warnings"), brief.events.filter(\.kind.isAlert).count))
                .font(.system(size: 12, weight: .medium))
            Spacer(minLength: 0)
        }
        .foregroundColor(.orange)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.orange.opacity(0.11)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(Color.orange.opacity(0.22), lineWidth: 0.7))
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, item in
                row(item)
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            if brief.hasAlerts {
                alertBanner
            }
            if !rows.isEmpty {
                summary
            }
            if options.showToday {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 10.5, weight: .medium))
                    Text(BriefText.today(today))
                        .font(.system(size: 11.5).monospacedDigit())
                    Spacer(minLength: 0)
                }
                .foregroundColor(.secondary)
            }
        }
        .padding(18)
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.12), Color.clear],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8)
            .allowsHitTesting(false))
    }
}

struct ReturnBriefCenter: View {
    @ObservedObject var store: ReturnBriefStore
    let configure: (ReturnBriefSettings) -> Void
    let acknowledge: (UUID) -> Void
    let clear: () -> Void
    let test: (Bool) -> Void
    @State var selectedID: UUID?
    @State var showingOptions = false
    @State private var confirmClear = false
    @State private var previewAlert = false
    @State private var previewDate = Date()

    private var selected: ReturnBrief? {
        store.history.first(where: { $0.id == selectedID }) ?? store.history.first
    }

    var body: some View {
        let now = Date()
        let todayTotals = store.dayTotals(for: now)
        let weekTotals = store.historyTotals()

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(colors: [Color.accentColor.opacity(0.28), Color.accentColor.opacity(0.10)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 0.8)
                    Image(systemName: "hand.wave.fill")
                        .foregroundColor(.accentColor)
                        .font(.system(size: 16, weight: .semibold))
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(t("ui_brief_title"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(BriefText.centerSummary(today: todayTotals, week: weekTotals))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)
                Picker("", selection: $showingOptions) {
                    Text(t("ui_brief_history")).tag(false)
                    Text(t("ui_brief_options")).tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 212)
            }
            if showingOptions {
                settingsView
            } else if store.history.isEmpty {
                emptyView
            } else {
                historyView(now: now)
            }
            if !showingOptions && !store.history.isEmpty {
                HStack {
                    Spacer()
                    Button(t("ui_brief_clear")) { confirmClear = true }
                        .controlSize(.small)
                }
            }
        }
        .padding(18)
        .frame(minWidth: 680, minHeight: 480)
        .alert(t("ui_brief_clear_prompt"), isPresented: $confirmClear) {
            Button(t("ui_clear_history"), role: .destructive) { clear() }
            Button(t("cancel"), role: .cancel) {}
        } message: { Text(t("ui_brief_clear_detail")) }
    }

    private var emptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock.badge.checkmark").font(.system(size: 32)).foregroundColor(.secondary)
            Text(store.settings.enabled ? t("ui_brief_empty") : t("ui_brief_disabled")).font(.headline)
            Text(t("ui_brief_empty_help")).foregroundColor(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 356)
            Button(t("ui_brief_options")) { showingOptions = true }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
    }

    private struct DaySection: Identifiable {
        let dayStart: Date
        let briefs: [ReturnBrief]
        var id: Date { dayStart }
    }

    private var groupedHistory: [DaySection] {
        let cal = Calendar.current
        var sections: [DaySection] = []
        for brief in store.history {
            let day = cal.startOfDay(for: brief.startedAt)
            if let last = sections.last, cal.isDate(last.dayStart, inSameDayAs: day) {
                sections[sections.count - 1] = DaySection(dayStart: last.dayStart, briefs: last.briefs + [brief])
            } else {
                sections.append(DaySection(dayStart: day, briefs: [brief]))
            }
        }
        return sections
    }

    private func historyView(now: Date) -> some View {
        let sections = groupedHistory
        return HStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(sections.enumerated()), id: \.element.id) { sectionIdx, section in
                        BriefSidebarDayHeader(
                            date: section.dayStart,
                            count: section.briefs.count,
                            isFirstSection: sectionIdx == 0
                        )
                        ForEach(Array(section.briefs.enumerated()), id: \.element.id) { idx, brief in
                            BriefSidebarTimelineRow(
                                brief: brief,
                                isSelected: selected?.id == brief.id,
                                isLastInDay: idx == section.briefs.count - 1,
                                action: { selectedID = brief.id }
                            )
                        }
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, 14)
                .padding(.vertical, 8)
            }
            .frame(width: 252)
            Divider()
            if let selected { timeline(selected, now: now).id(selected.id) }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)).allowsHitTesting(false))
    }

    @ViewBuilder
    private func detailChip(symbol: String, text: String, tint: Color = .secondary) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(tint)
            Text(text)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundColor(tint == .secondary ? .secondary : tint)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            Capsule().fill(tint == .secondary ? Color.primary.opacity(0.055) : tint.opacity(0.12))
        )
    }

    private func timeline(_ brief: ReturnBrief, now: Date) -> some View {
        let cal = Calendar.current
        let crossDay = BriefText.isCrossDay(brief)
        let todayStart = cal.startOfDay(for: now)
        let todayClippedDuration: TimeInterval? = {
            guard crossDay, brief.startedAt < todayStart else { return nil }
            return brief.duration(within: now, calendar: cal)
        }()
        let alertCount = brief.events.filter(\.kind.isAlert).count

        return VStack(alignment: .leading, spacing: 12) {
            // Session summary header card
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(BriefText.fullRange(brief))
                            .font(.system(size: 14.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(.primary)
                        Text(BriefText.dayHeading(brief.startedAt))
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 6)
                    Text(BriefText.duration(brief.duration))
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    if brief.needsAcknowledgement {
                        Button(t("ui_brief_ack")) { acknowledge(brief.id) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }

                HStack(spacing: 6) {
                    if let status = BriefText.lockStatus(brief) {
                        detailChip(symbol: "lock.fill", text: status)
                    }
                    if alertCount > 0 {
                        detailChip(
                            symbol: "exclamationmark.triangle.fill",
                            text: String(format: t("ui_brief_warnings"), alertCount),
                            tint: .orange
                        )
                    } else if brief.firstLock != nil {
                        detailChip(
                            symbol: "checkmark.shield.fill",
                            text: t("ui_brief_no_unlock_alert"),
                            tint: .green
                        )
                    }
                    if let todayPart = todayClippedDuration {
                        detailChip(
                            symbol: "sun.horizon.fill",
                            text: String(format: t("ui_brief_today_portion"), BriefText.duration(todayPart)),
                            tint: .accentColor
                        )
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))

            // Section heading
            HStack {
                Text(t("ui_brief_timeline"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text(String(format: t("ui_brief_event_count"), brief.events.count))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(Color.secondary.opacity(0.75))
            }
            .padding(.horizontal, 2)

            // Timeline list
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(brief.events.enumerated()), id: \.offset) { index, event in
                        let isNewDay = index > 0 && !cal.isDate(brief.events[index - 1].date, inSameDayAs: event.date)
                        let nextIsNewDay = index + 1 < brief.events.count && !cal.isDate(event.date, inSameDayAs: brief.events[index + 1].date)

                        if isNewDay {
                            HStack(spacing: 8) {
                                Rectangle()
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(height: 1)
                                Text(BriefText.dayHeading(event.date))
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                                Rectangle()
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(height: 1)
                            }
                            .padding(.vertical, 8)
                        }

                        HStack(spacing: 12) {
                            Text(BriefText.clock(event.date, seconds: true))
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundColor(.secondary)
                                .frame(width: 60, alignment: .trailing)

                            ZStack {
                                Rectangle()
                                    .fill(Color.secondary.opacity(0.18))
                                    .frame(width: 1.5)
                                    .padding(.top, (index == 0 || isNewDay) ? 18 : 0)
                                    .padding(.bottom, (index == brief.events.count - 1 || nextIsNewDay) ? 18 : 0)

                                ZStack {
                                    Circle()
                                        .fill(Color(NSColor.windowBackgroundColor))
                                    Circle()
                                        .fill(event.kind.tint.opacity(event.kind.tint == .secondary ? 0.12 : 0.16))
                                    Circle()
                                        .strokeBorder(event.kind.tint.opacity(0.28), lineWidth: 0.7)
                                    Image(systemName: event.kind.symbol)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(event.kind.tint)
                                }
                                .frame(width: 24, height: 24)
                            }
                            .frame(width: 24, height: 36)

                            Text(event.kind.label)
                                .font(.system(size: 12.5, weight: event.kind.isAlert ? .semibold : .regular))
                                .foregroundColor(event.kind.isAlert ? .orange : .primary)

                            Spacer(minLength: 8)

                            Text(BriefText.elapsedOffset(event.date.timeIntervalSince(brief.startedAt)))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundColor(Color.secondary.opacity(0.68))
                        }
                        .padding(.horizontal, 4)
                    }
                    if brief.omitted > 0 {
                        Text(String(format: t("ui_brief_omitted"), brief.omitted))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.top, 8)
                            .padding(.leading, 4)
                    }
                }
                .padding(.vertical, 2)
                .padding(.trailing, 14)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func setting<Value>(_ key: WritableKeyPath<ReturnBriefSettings, Value>) -> Binding<Value> {
        Binding(get: { store.settings[keyPath: key] }, set: { value in
            var updated = store.settings
            updated[keyPath: key] = value
            configure(updated)
        })
    }

    private var testHelpText: String {
        String(format: t("ui_brief_test_help"), store.settings.dismissSeconds)
    }

    private var settingsView: some View {
        HStack(alignment: .top, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(t("ui_brief_enable"), isOn: setting(\.enabled))
                        .toggleStyle(.switch).controlSize(.small).font(.headline)
                    VStack(alignment: .leading, spacing: 11) {
                        Toggle(t("ui_brief_alerts_only"), isOn: setting(\.alertsOnly))
                        HStack(spacing: 5) {
                            Text(t("ui_brief_threshold"))
                            Spacer()
                            Picker("", selection: setting(\.minimumMinutes)) {
                                ForEach(ReturnBriefSettings.intervals, id: \.self) { minutes in
                                    Text(minutes == 0 ? t("ui_brief_always") :
                                            String(format: t("ui_pause_duration_mins"), minutes)).tag(minutes)
                                }
                            }
                            .labelsHidden().frame(width: 92).controlSize(.small)
                        }
                        .disabled(store.settings.alertsOnly)
                        HStack(spacing: 5) {
                            Text(t("ui_brief_dismiss_countdown"))
                            Spacer()
                            Picker("", selection: setting(\.dismissSeconds)) {
                                ForEach(ReturnBriefSettings.dismissIntervals, id: \.self) { seconds in
                                    Text(String(format: t("ui_brief_seconds"), seconds)).tag(seconds)
                                }
                            }
                            .labelsHidden().frame(width: 92).controlSize(.small)
                        }
                        Text(String(format: t("ui_brief_behavior"), store.settings.dismissSeconds))
                            .font(.caption).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Divider()
                        Text(t("ui_brief_contents")).font(.headline)
                        Toggle(t("ui_brief_security"), isOn: setting(\.showSecurity))
                        Toggle(t("ui_brief_power"), isOn: setting(\.showPower))
                        Toggle(t("ui_brief_backups"), isOn: setting(\.showBackups))
                        Toggle(t("ui_brief_scripts"), isOn: setting(\.showScripts))
                        Toggle(t("ui_brief_media"), isOn: setting(\.showMedia))
                        Toggle(t("ui_brief_today"), isOn: setting(\.showToday))
                        Text(t("ui_brief_module_hint")).font(.caption).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .toggleStyle(.checkbox)
                    .disabled(!store.settings.enabled)
                }
                .font(.system(size: 12.5))
                .padding(4)
                .padding(.trailing, 5)
            }
            Divider()
            VStack(spacing: 12) {
                HStack {
                    Text(t("ui_brief_preview")).font(.headline)
                    Spacer()
                    Picker("", selection: $previewAlert) {
                        Text(t("ui_brief_normal")).tag(false)
                        Text(t("ui_brief_alert")).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 136)
                }
                ScrollView {
                    ReturnBriefCard(
                        brief: .preview(alert: previewAlert, now: previewDate),
                        options: store.settings,
                        today: ReturnBriefStore.DayTotals(visits: 5, seconds: 4320, clippedFromPriorDay: false),
                        openTimeline: {},
                        close: {}
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .padding(.vertical, 4)
                }
                Button(action: { test(previewAlert) }) {
                    Label(t("ui_brief_test_button"), systemImage: "hand.tap")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.regular)
                .disabled(!store.settings.enabled)
                .help(testHelpText)
                Text(testHelpText)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 388)
        }
    }
}
