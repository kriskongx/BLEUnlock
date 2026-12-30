import SwiftUI
import AppKit

struct WeeklyReportCenterView: View {
    @ObservedObject var store: BLEUnlockUIStore
    var onOpenNotificationsManager: () -> Void

    enum Tab: Int {
        case overview
        case schedule
        case aiConfig
    }

    @State private var selectedTab: Tab = .overview
    @State private var selectedRange: WeeklyReportRange = .days7
    @State private var rangeInitialized = false
    @State private var liveSnapshot: WeeklyReportSnapshot? = nil

    @State private var isAnalyzing = false
    @State private var isSending = false
    @State private var statusBanner: (ok: Bool, message: String)? = nil
    @State private var copiedFeedback = false
    @State private var copiedAIFeedback = false
    @State private var testingSchedulePush = false
    @State private var scheduleTestResult: (ok: Bool, message: String)? = nil

    // AI config draft
    @State private var aiDraft: AIAnalysisConfig = .defaultConfig
    @State private var aiDraftLoaded = false
    @State private var showAPIKey = false
    @State private var testingAI = false
    @State private var aiTestResult: (ok: Bool, message: String)? = nil

    private static let dayShortFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MM/dd"
        return df
    }()

    private static let sentTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }()

    private var activeSnapshot: WeeklyReportSnapshot {
        if let live = liveSnapshot, live.periodDays == selectedRange.rawValue {
            return live
        }
        return store.buildCurrentWeeklyReportSnapshot(periodDays: selectedRange.rawValue) ?? WeeklyReportBuilder.build(
            events: [], briefs: [], scriptHistory: [], configContext: nil, periodDays: selectedRange.rawValue
        )
    }

    private func rangeOptionLabel(_ range: WeeklyReportRange) -> String {
        String(format: t("ui_weekly_range_days"), range.rawValue)
    }

    private func weekdayLabel(_ wd: Int) -> String {
        switch wd {
        case 1: return t("ui_weekday_sun")
        case 2: return t("ui_weekday_mon")
        case 3: return t("ui_weekday_tue")
        case 4: return t("ui_weekday_wed")
        case 5: return t("ui_weekday_thu")
        case 6: return t("ui_weekday_fri")
        case 7: return t("ui_weekday_sat")
        default: return t("ui_weekday_mon")
        }
    }

    private var headerSubtitle: String {
        let cfg = store.weeklyReportConfig
        if cfg.enabled {
            return String(format: t("ui_weekly_subtitle_scheduled"), weekdayLabel(cfg.weekday), cfg.formattedTime)
        }
        return t("ui_weekly_subtitle")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(colors: [Color.accentColor.opacity(0.28), Color.accentColor.opacity(0.10)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 0.8)
                    Image(systemName: "chart.bar.doc.horizontal.fill")
                        .foregroundColor(.accentColor)
                        .font(.system(size: 15.5, weight: .semibold))
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(t("ui_weekly_title"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(headerSubtitle)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Picker("", selection: $selectedTab) {
                    Text(t("ui_weekly_tab_overview")).tag(Tab.overview)
                    Text(t("ui_weekly_tab_schedule")).tag(Tab.schedule)
                    Text(t("ui_weekly_tab_ai")).tag(Tab.aiConfig)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 264)
            }

            Divider()

            switch selectedTab {
            case .overview:
                overviewTab
            case .schedule:
                scheduleTab
            case .aiConfig:
                aiConfigTab
            }
        }
        .padding(18)
        .frame(minWidth: 680, minHeight: 520)
        .onAppear {
            if !rangeInitialized {
                selectedRange = WeeklyReportRange(rawValue: store.weeklyReportConfig.reportDays) ?? .days7
                rangeInitialized = true
            }
            if liveSnapshot == nil {
                loadSnapshot(for: selectedRange)
            }
            if !aiDraftLoaded {
                aiDraft = store.weeklyReportConfig.ai
                aiDraftLoaded = true
            }
        }
    }

    // MARK: - Tab 1: Overview

    private var overviewTab: some View {
        let snap = activeSnapshot
        let isZh = WeeklyReportBuilder.isPreferredChinese()

        return VStack(alignment: .leading, spacing: 12) {
            // Toolbar
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.accentColor)
                    Text(WeeklyReportBuilder.formatPeriodRange(snap))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.accentColor.opacity(0.12)))

                Picker("", selection: Binding(
                    get: { selectedRange },
                    set: { newRange in
                        selectedRange = newRange
                        var updated = store.weeklyReportConfig
                        if updated.reportDays != newRange.rawValue {
                            updated.reportDays = newRange.rawValue
                            store.saveWeeklyReportConfig(updated)
                        }
                        loadSnapshot(for: newRange)
                    }
                )) {
                    ForEach(WeeklyReportRange.allCases) { range in
                        Text(rangeOptionLabel(range)).tag(range)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 96)

                Spacer(minLength: 4)

                Button(action: refreshLiveReport) {
                    Label(t("ui_weekly_refresh"), systemImage: "arrow.clockwise")
                }
                .controlSize(.small)

                Button(action: copyReportText) {
                    Label(copiedFeedback ? t("ui_copied") : t("ui_weekly_copy"), systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                }
                .controlSize(.small)

                Button(action: triggerAIAnalysis) {
                    if isAnalyzing {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.small).scaleEffect(0.65)
                            Text(t("ui_weekly_ai_running"))
                        }
                    } else {
                        Label(t("ui_weekly_ai_run"), systemImage: "sparkles")
                    }
                }
                .controlSize(.small)
                .disabled(isAnalyzing)

                Button(action: triggerPushNow) {
                    if isSending {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.small).scaleEffect(0.65)
                            Text(t("ui_weekly_sending"))
                        }
                    } else {
                        Label(t("ui_weekly_send_now"), systemImage: "paperplane.fill")
                    }
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(isSending)
            }

            if let banner = statusBanner {
                HStack(spacing: 6) {
                    Image(systemName: banner.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundColor(banner.ok ? .green : .orange)
                    Text(banner.message)
                        .font(.system(size: 11.5))
                        .foregroundColor(banner.ok ? .primary : .orange)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    Spacer()
                    Button(action: { statusBanner = nil }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((banner.ok ? Color.green : Color.orange).opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder((banner.ok ? Color.green : Color.orange).opacity(0.24), lineWidth: 0.7)
                )
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 4 KPI Cards
                    HStack(spacing: 10) {
                        kpiCard(
                            symbol: "figure.walk",
                            tint: .accentColor,
                            title: t("ui_weekly_kpi_away"),
                            value: snap.awaySessionsCount > 0
                                ? WeeklyReportBuilder.formatDuration(snap.totalAwaySeconds, chinese: isZh)
                                : "0",
                            subtitle: String(format: t("ui_weekly_kpi_away_sub"), snap.awaySessionsCount)
                        )
                        kpiCard(
                            symbol: "lock.open.fill",
                            tint: .green,
                            title: t("ui_weekly_kpi_unlock_lock"),
                            value: "\(snap.totalUnlocks) / \(snap.totalAutoLocks)",
                            subtitle: String(format: t("ui_weekly_kpi_manual_sub"), snap.totalManualLocks)
                        )
                        kpiCard(
                            symbol: "arrow.uturn.backward.circle.fill",
                            tint: snap.cancelRatePercent >= 35 ? .orange : .teal,
                            title: t("ui_weekly_kpi_cancel"),
                            value: "\(snap.totalCanceledLocks)",
                            subtitle: String(format: t("ui_weekly_kpi_cancel_rate"), snap.cancelRatePercent)
                        )
                        kpiCard(
                            symbol: snap.totalAlerts > 0 ? "exclamationmark.shield.fill" : "checkmark.shield.fill",
                            tint: snap.totalAlerts > 0 ? .orange : .green,
                            title: t("ui_weekly_kpi_security"),
                            value: snap.totalAlerts > 0 ? "\(snap.totalAlerts)" : t("ui_weekly_kpi_safe"),
                            subtitle: String(format: t("ui_weekly_kpi_scripts_sub"), snap.totalScriptsOK, snap.totalScriptsFailed)
                        )
                    }

                    // 7-Day Trend Chart
                    dailyTrendCard(snap: snap, isZh: isZh)

                    // AI Insights Card
                    aiInsightsCard(snap: snap)

                    // Additional Breakdown (Devices & Lock timing)
                    if !snap.topDevices.isEmpty || snap.averageLockDelaySeconds != nil || snap.longestAwaySeconds > 0 {
                        extraBreakdownCard(snap: snap, isZh: isZh)
                    }
                }
                .padding(.vertical, 2)
                .padding(.trailing, 14)
            }
        }
    }

    private func kpiCard(symbol: String, tint: Color, title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(tint)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 16, weight: .semibold).monospacedDigit())
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(subtitle)
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.075), lineWidth: 0.75))
    }

    private func dailyTrendCard(snap: WeeklyReportSnapshot, isZh: Bool) -> some View {
        let maxAway = max(60.0, snap.dailyStats.map(\.awaySeconds).max() ?? 60.0)
        let maxActivity = max(1, snap.dailyStats.map { $0.unlocks + $0.locks }.max() ?? 1)
        let useAwayMetric = snap.totalAwaySeconds > 0
        let count = snap.dailyStats.count
        let compactBars = count > 7
        let barSpacing: CGFloat = count <= 7 ? 10 : (count <= 15 ? 5 : 2.5)
        let barRadius: CGFloat = count <= 15 ? 4 : 2.5

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(String(format: t("ui_weekly_trend_days_title"), snap.periodDays))
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text(useAwayMetric ? t("ui_weekly_trend_metric_away") : t("ui_weekly_trend_metric_events"))
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }

            HStack(alignment: .bottom, spacing: barSpacing) {
                ForEach(Array(snap.dailyStats.enumerated()), id: \.element.id) { idx, day in
                    let frac: CGFloat = useAwayMetric
                        ? CGFloat(min(1.0, day.awaySeconds / maxAway))
                        : CGFloat(min(1.0, Double(day.unlocks + day.locks) / Double(maxActivity)))
                    let valueText: String = {
                        if useAwayMetric {
                            if day.awaySeconds <= 0 { return "0" }
                            let hrs = day.awaySeconds / 3600.0
                            if hrs >= 1 { return String(format: "%.1fh", hrs) }
                            return "\(max(1, Int((day.awaySeconds / 60).rounded())))m"
                        } else {
                            return "\(day.unlocks + day.locks)"
                        }
                    }()
                    let showDateLabel: Bool = {
                        if count <= 7 { return true }
                        if count <= 15 { return idx == 0 || idx == count - 1 || idx % 3 == 0 }
                        return idx == 0 || idx == count - 1 || idx == count / 3 || idx == (count * 2) / 3
                    }()

                    VStack(spacing: 4) {
                        if !compactBars {
                            Text(valueText)
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundColor(frac > 0 ? .secondary : Color.secondary.opacity(0.45))
                        }

                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: barRadius, style: .continuous)
                                .fill(Color.primary.opacity(0.055))
                                .frame(height: 68)
                            RoundedRectangle(cornerRadius: barRadius, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: day.alerts > 0
                                            ? [Color.orange.opacity(0.9), Color.orange.opacity(0.55)]
                                            : [Color.accentColor.opacity(0.9), Color.accentColor.opacity(0.50)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(height: max(frac > 0 ? 5 : 2, frac * 68))
                        }

                        if count <= 15 {
                            Text(showDateLabel ? Self.dayShortFormatter.string(from: day.dayStart) : " ")
                                .font(.system(size: count <= 7 ? 10 : 9).monospacedDigit())
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .help(
                        isZh
                            ? "\(Self.dayShortFormatter.string(from: day.dayStart))：解锁 \(day.unlocks) / 锁屏 \(day.locks) / 离座 \(WeeklyReportBuilder.formatDuration(day.awaySeconds, chinese: true))"
                            : "\(Self.dayShortFormatter.string(from: day.dayStart)): \(day.unlocks) unlocks, \(day.locks) locks, away \(WeeklyReportBuilder.formatDuration(day.awaySeconds, chinese: false))"
                    )
                }
            }

            if count > 15, let firstDay = snap.dailyStats.first?.dayStart, let lastDay = snap.dailyStats.last?.dayStart {
                let mid1 = snap.dailyStats[count / 3].dayStart
                let mid2 = snap.dailyStats[(count * 2) / 3].dayStart
                HStack {
                    Text(Self.dayShortFormatter.string(from: firstDay))
                    Spacer()
                    Text(Self.dayShortFormatter.string(from: mid1))
                    Spacer()
                    Text(Self.dayShortFormatter.string(from: mid2))
                    Spacer()
                    Text(Self.dayShortFormatter.string(from: lastDay))
                }
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundColor(.secondary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.075), lineWidth: 0.75))
    }

    private func insightStyle(for kind: AIInsightSection.Kind) -> (symbol: String, tint: Color) {
        switch kind {
        case .overview: return ("chart.xyaxis.line", .accentColor)
        case .security: return ("checkmark.shield.fill", .green)
        case .tuning: return ("slider.horizontal.3", .purple)
        case .general: return ("sparkles", .accentColor)
        }
    }

    private func markdownInlineText(_ text: String) -> Text {
        if let attr = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attr)
        }
        return Text(text)
    }

    private func aiInsightsCard(snap: WeeklyReportSnapshot) -> some View {
        let sections = snap.aiSummary.map { AIInsightParser.parse($0) } ?? []

        return VStack(alignment: .leading, spacing: 11) {
            // Header
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(LinearGradient(colors: [Color.accentColor.opacity(0.30), Color.purple.opacity(0.18)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "sparkles")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                .frame(width: 24, height: 24)

                Text(t("ui_weekly_ai_section"))
                    .font(.system(size: 13, weight: .semibold))

                Spacer(minLength: 6)

                if let summary = snap.aiSummary, !summary.isEmpty {
                    Button(action: {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(summary, forType: .string)
                        copiedAIFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedAIFeedback = false
                        }
                    }) {
                        Image(systemName: copiedAIFeedback ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundColor(copiedAIFeedback ? .green : .secondary)
                            .frame(width: 24, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .help(t("ui_weekly_copy"))
                }

                if !store.weeklyReportConfig.ai.enabled {
                    Button(t("ui_weekly_ai_configure")) {
                        selectedTab = .aiConfig
                    }
                    .controlSize(.small)
                } else if snap.aiSummary != nil {
                    Button(t("ui_weekly_ai_regenerate")) {
                        triggerAIAnalysis()
                    }
                    .controlSize(.small)
                    .disabled(isAnalyzing)
                }
            }

            if isAnalyzing {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                    Text(String(format: t("ui_weekly_ai_calling"), store.weeklyReportConfig.ai.model))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.035)))
            } else if !sections.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sections) { sec in
                        let style = insightStyle(for: sec.kind)
                        HStack(alignment: .top, spacing: 0) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(style.tint.opacity(0.75))
                                .frame(width: 3)
                                .padding(.vertical, 2)

                            VStack(alignment: .leading, spacing: 6) {
                                if !sec.title.isEmpty {
                                    HStack(spacing: 6) {
                                        Image(systemName: style.symbol)
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundColor(style.tint)
                                            .frame(width: 18, height: 18)
                                            .background(
                                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                    .fill(style.tint.opacity(0.14))
                                            )
                                        Text(sec.title)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundColor(.primary)
                                    }
                                }

                                ForEach(Array(sec.paragraphs.enumerated()), id: \.offset) { _, para in
                                    markdownInlineText(para)
                                        .font(.system(size: 12))
                                        .lineSpacing(3.5)
                                        .foregroundColor(.primary.opacity(0.88))
                                        .fixedSize(horizontal: false, vertical: true)
                                        .textSelection(.enabled)
                                }

                                if !sec.bullets.isEmpty {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ForEach(Array(sec.bullets.enumerated()), id: \.offset) { _, item in
                                            HStack(alignment: .top, spacing: 7) {
                                                Circle()
                                                    .fill(style.tint.opacity(0.75))
                                                    .frame(width: 4.5, height: 4.5)
                                                    .padding(.top, 6.5)
                                                markdownInlineText(item)
                                                    .font(.system(size: 12))
                                                    .lineSpacing(3)
                                                    .foregroundColor(.primary.opacity(0.90))
                                                    .fixedSize(horizontal: false, vertical: true)
                                                    .textSelection(.enabled)
                                            }
                                        }
                                    }
                                    .padding(.top, 1)
                                }
                            }
                            .padding(.leading, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.primary.opacity(0.035))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.065), lineWidth: 0.65)
                        )
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Text(store.weeklyReportConfig.ai.enabled ? t("ui_weekly_ai_ready_hint") : t("ui_weekly_ai_disabled_hint"))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if store.weeklyReportConfig.ai.enabled {
                        Button(t("ui_weekly_ai_run")) {
                            triggerAIAnalysis()
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(LinearGradient(colors: [Color.accentColor.opacity(0.075), Color.purple.opacity(0.03), Color.primary.opacity(0.02)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 0.75)
        )
    }

    private func extraBreakdownCard(snap: WeeklyReportSnapshot, isZh: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 14) {
                if snap.longestAwaySeconds > 0 {
                    Label(
                        String(format: t("ui_weekly_longest_away"), WeeklyReportBuilder.formatDuration(snap.longestAwaySeconds, chinese: isZh)),
                        systemImage: "clock.fill"
                    )
                }
                if let delay = snap.averageLockDelaySeconds {
                    Label(
                        String(format: t("ui_weekly_avg_lock_delay"), delay),
                        systemImage: "lock.fill"
                    )
                }
                if snap.overnightSessionsCount > 0 {
                    Label(
                        String(format: t("ui_weekly_overnight_count"), snap.overnightSessionsCount),
                        systemImage: "moon.stars.fill"
                    )
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundColor(.secondary)

            if !snap.topDevices.isEmpty {
                HStack(spacing: 6) {
                    Text(t("ui_weekly_top_devices"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    ForEach(snap.topDevices.prefix(4)) { dev in
                        Text("\(dev.name) · \(dev.count)")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundColor(.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color.primary.opacity(0.065)))
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.7))
    }

    // MARK: - Tab 2: Schedule & Channels

    private var scheduleTab: some View {
        let cfg = store.weeklyReportConfig
        let halfHourSlots = Array(stride(from: 0, to: 24 * 60, by: 30))

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 0) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("ui_weekly_sched_enable"))
                                .font(.system(size: 12.5, weight: .medium))
                            Text(t("ui_weekly_sched_enable_caption"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { cfg.enabled },
                            set: { var copy = store.weeklyReportConfig; copy.enabled = $0; store.saveWeeklyReportConfig(copy) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)

                    SettingsRowDivider()

                    HStack(spacing: 10) {
                        Text(t("ui_weekly_sched_time"))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { cfg.weekday },
                            set: { var copy = store.weeklyReportConfig; copy.weekday = $0; store.saveWeeklyReportConfig(copy) }
                        )) {
                            ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { wd in
                                Text(weekdayLabel(wd)).tag(wd)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 96)

                        Picker("", selection: Binding(
                            get: { cfg.hour * 60 + (cfg.minute >= 30 ? 30 : 0) },
                            set: { mins in
                                var copy = store.weeklyReportConfig
                                copy.hour = mins / 60
                                copy.minute = mins % 60
                                store.saveWeeklyReportConfig(copy)
                            }
                        )) {
                            ForEach(halfHourSlots, id: \.self) { m in
                                Text(String(format: "%02d:%02d", m / 60, m % 60)).tag(m)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 86)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .disabled(!cfg.enabled)

                    SettingsRowDivider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("ui_weekly_sched_include_ai"))
                                .font(.system(size: 12))
                            Text(t("ui_weekly_sched_include_ai_caption"))
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { cfg.includeAIAnalysis },
                            set: { var copy = store.weeklyReportConfig; copy.includeAIAnalysis = $0; store.saveWeeklyReportConfig(copy) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    if let lastSent = cfg.lastSentAt {
                        SettingsRowDivider()
                        HStack {
                            Text(t("ui_weekly_last_sent"))
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(Self.sentTimeFormatter.string(from: lastSent))
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

                // Channel selector
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("ui_weekly_channels_title"))
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(t("ui_weekly_channels_hint"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(t("ui_weekly_manage_channels")) {
                            onOpenNotificationsManager()
                        }
                        .controlSize(.small)
                    }

                    if store.eventNotificationChannels.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "bell.slash")
                                .foregroundColor(.secondary)
                            Text(t("ui_weekly_no_channels_err"))
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(store.eventNotificationChannels.enumerated()), id: \.element.id) { idx, ch in
                                if idx > 0 { SettingsRowDivider() }
                                let isPicked = cfg.selectedChannelIDs.contains(ch.id)
                                HStack(spacing: 9) {
                                    Toggle("", isOn: Binding(
                                        get: { isPicked },
                                        set: { on in
                                            var copy = store.weeklyReportConfig
                                            if on {
                                                if !copy.selectedChannelIDs.contains(ch.id) {
                                                    copy.selectedChannelIDs.append(ch.id)
                                                }
                                            } else {
                                                copy.selectedChannelIDs.removeAll { $0 == ch.id }
                                            }
                                            store.saveWeeklyReportConfig(copy)
                                        }
                                    ))
                                    .toggleStyle(.checkbox)
                                    .labelsHidden()

                                    Image(systemName: ch.provider.symbolName)
                                        .font(.system(size: 12))
                                        .foregroundColor(ch.enabled ? .accentColor : .secondary)
                                        .frame(width: 18)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(ch.effectiveDisplayName)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(ch.enabled ? .primary : .secondary)
                                        if !ch.endpointURL.isEmpty {
                                            Text(ch.endpointURL)
                                                .font(.system(size: 10.5).monospaced())
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                    }

                                    Spacer()

                                    if !ch.enabled {
                                        Text(t("ui_off"))
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundColor(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                    }
                }

                // Test push action bar
                HStack(spacing: 10) {
                    if testingSchedulePush {
                        HStack(spacing: 7) {
                            ProgressView().controlSize(.small).scaleEffect(0.75)
                            Text(t("ui_weekly_sending"))
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                        }
                    } else if let res = scheduleTestResult {
                        HStack(spacing: 6) {
                            Image(systemName: res.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 11.5))
                                .foregroundColor(res.ok ? .green : .orange)
                            Text(res.message)
                                .font(.system(size: 11.5))
                                .foregroundColor(res.ok ? .primary : .orange)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                    }
                    Spacer(minLength: 8)
                    Button(action: triggerScheduleTestPush) {
                        Label(t("ui_notif_test_btn"), systemImage: "paperplane.fill")
                    }
                    .controlSize(.regular)
                    .buttonStyle(.borderedProminent)
                    .disabled(testingSchedulePush || store.eventNotificationChannels.isEmpty)
                }
                .padding(.top, 2)
            }
            .padding(.vertical, 2)
            .padding(.trailing, 14)
        }
    }

    // MARK: - Tab 3: AI API Configuration

    private var aiConfigTab: some View {
        let resolvedPreview = AIAnalysisClient.resolvedEndpointURL(
            format: aiDraft.format,
            raw: aiDraft.endpointURL.isEmpty ? aiDraft.format.defaultEndpointURL : aiDraft.endpointURL
        )?.absoluteString

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 0) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("ui_weekly_ai_enable"))
                                .font(.system(size: 12.5, weight: .medium))
                            Text(t("ui_weekly_ai_enable_caption"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $aiDraft.enabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)

                    SettingsRowDivider()

                    HStack(spacing: 10) {
                        Text(t("ui_weekly_ai_format"))
                            .font(.system(size: 12))
                            .frame(width: 96, alignment: .leading)
                        Picker("", selection: Binding(
                            get: { aiDraft.format },
                            set: { newFmt in
                                let oldDefaultURL = aiDraft.format.defaultEndpointURL
                                let oldDefaultModel = aiDraft.format.defaultModel
                                aiDraft.format = newFmt
                                if aiDraft.endpointURL.isEmpty || aiDraft.endpointURL == oldDefaultURL {
                                    aiDraft.endpointURL = newFmt.defaultEndpointURL
                                }
                                if aiDraft.model.isEmpty || aiDraft.model == oldDefaultModel {
                                    aiDraft.model = newFmt.defaultModel
                                }
                                aiTestResult = nil
                            }
                        )) {
                            Text(t("ui_weekly_ai_format_openai")).tag(AIProviderFormat.openAI)
                            Text(t("ui_weekly_ai_format_claude")).tag(AIProviderFormat.claude)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    SettingsRowDivider()

                    // Presets row
                    HStack(spacing: 5) {
                        Text(t("ui_notif_smtp_presets"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .frame(width: 96, alignment: .leading)
                        let presets: [(label: String, fmt: AIProviderFormat, url: String, model: String)] = [
                            ("OpenAI", .openAI, "https://api.openai.com/v1", "gpt-4o-mini"),
                            ("DeepSeek", .openAI, "https://api.deepseek.com/v1", "deepseek-chat"),
                            ("Claude", .claude, "https://api.anthropic.com/v1", "claude-sonnet-4-5"),
                            ("OpenRouter", .openAI, "https://openrouter.ai/api/v1", "openai/gpt-4o-mini"),
                            ("Ollama", .openAI, "http://127.0.0.1:11434/v1", "qwen2.5:7b")
                        ]
                        ForEach(presets, id: \.label) { p in
                            let matched = aiDraft.format == p.fmt && aiDraft.endpointURL.caseInsensitiveCompare(p.url) == .orderedSame
                            Button(action: {
                                aiDraft.format = p.fmt
                                aiDraft.endpointURL = p.url
                                aiDraft.model = p.model
                                aiTestResult = nil
                            }) {
                                Text(p.label)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(matched ? .accentColor : .secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(matched ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)

                    SettingsRowDivider()

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            Text(t("ui_weekly_ai_endpoint"))
                                .font(.system(size: 12))
                                .frame(width: 96, alignment: .leading)
                            TextField(aiDraft.format.defaultEndpointURL, text: $aiDraft.endpointURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12).monospaced())
                        }
                        if let resolved = resolvedPreview {
                            HStack(spacing: 10) {
                                Spacer().frame(width: 96)
                                Text("→ \(resolved)")
                                    .font(.system(size: 10).monospaced())
                                    .foregroundColor(Color.secondary.opacity(0.8))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    SettingsRowDivider()

                    HStack(spacing: 10) {
                        Text("API Key")
                            .font(.system(size: 12))
                            .frame(width: 96, alignment: .leading)
                        HStack(spacing: 6) {
                            Group {
                                if showAPIKey {
                                    TextField(t("ui_weekly_ai_apikey_ph"), text: $aiDraft.apiKey)
                                } else {
                                    SecureField(t("ui_weekly_ai_apikey_ph"), text: $aiDraft.apiKey)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12).monospaced())

                            Button(action: { showAPIKey.toggle() }) {
                                Image(systemName: showAPIKey ? "eye.slash" : "eye")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    SettingsRowDivider()

                    HStack(spacing: 10) {
                        Text(t("ui_weekly_ai_model"))
                            .font(.system(size: 12))
                            .frame(width: 96, alignment: .leading)
                        TextField(aiDraft.format.defaultModel, text: $aiDraft.model)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12).monospaced())
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    SettingsRowDivider()

                    HStack(spacing: 10) {
                        Text(t("ui_weekly_ai_prompt"))
                            .font(.system(size: 12))
                            .frame(width: 96, alignment: .leading)
                        TextField(t("ui_weekly_ai_prompt_ph"), text: $aiDraft.customPrompt)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    SettingsRowDivider()

                    HStack {
                        Text(t("ui_webdav_allow_insecure_ssl"))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        Spacer()
                        Toggle("", isOn: $aiDraft.allowInsecureSSL)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

                if testingAI {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).scaleEffect(0.75)
                        Text(t("ui_weekly_ai_testing"))
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                } else if let res = aiTestResult {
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
                    Button(t("ui_weekly_ai_test_btn")) {
                        testingAI = true
                        aiTestResult = nil
                        let probe = sanitizedAIDraft()
                        store.testAIAnalysisConfig(probe) { result in
                            testingAI = false
                            switch result {
                            case .success(let reply):
                                let clipped = reply.count > 80 ? String(reply.prefix(80)) + "…" : reply
                                aiTestResult = (true, String(format: t("ui_weekly_ai_test_ok"), clipped))
                            case .failure(let err):
                                aiTestResult = (false, err.localizedDescription)
                            }
                        }
                    }
                    .disabled(testingAI)

                    Spacer()

                    Button(t("save")) {
                        let cleaned = sanitizedAIDraft()
                        aiDraft = cleaned
                        var updated = store.weeklyReportConfig
                        updated.ai = cleaned
                        store.saveWeeklyReportConfig(updated)
                        aiTestResult = (true, t("ui_weekly_ai_saved"))
                    }
                    .buttonStyle(.borderedProminent)
                }

                HStack(spacing: 6) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Text(t("ui_weekly_ai_privacy"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
            }
            .padding(.vertical, 2)
            .padding(.trailing, 14)
        }
    }

    // MARK: - Actions

    private func sanitizedAIDraft() -> AIAnalysisConfig {
        var copy = aiDraft
        copy.endpointURL = copy.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.apiKey = copy.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.model = copy.model.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.customPrompt = copy.customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    private func loadSnapshot(for range: WeeklyReportRange) {
        var fresh = store.buildCurrentWeeklyReportSnapshot(periodDays: range.rawValue)
        if let cached = store.weeklyReportHistory.first(where: {
            $0.periodDays == range.rawValue &&
            Calendar.current.isDateInToday($0.generatedAt) &&
            $0.aiSummary != nil
        }) {
            fresh?.aiSummary = cached.aiSummary
            fresh?.aiModelUsed = cached.aiModelUsed
        }
        liveSnapshot = fresh
    }

    private func refreshLiveReport() {
        liveSnapshot = store.buildCurrentWeeklyReportSnapshot(periodDays: selectedRange.rawValue)
        statusBanner = nil
    }

    private func copyReportText() {
        let host = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let text = WeeklyReportBuilder.formatNotificationBody(snapshot: activeSnapshot, hostName: host)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedFeedback = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copiedFeedback = false
        }
    }

    private func triggerAIAnalysis() {
        guard store.weeklyReportConfig.ai.enabled else {
            selectedTab = .aiConfig
            return
        }
        isAnalyzing = true
        statusBanner = nil
        let target = activeSnapshot
        store.analyzeExistingWeeklyReport(target) { result in
            isAnalyzing = false
            switch result {
            case .success(let updated):
                liveSnapshot = updated
                statusBanner = (true, t("ui_weekly_ai_done"))
            case .failure(let err):
                statusBanner = (false, err.localizedDescription)
            }
        }
    }

    private func triggerPushNow() {
        isSending = true
        statusBanner = nil
        let snap = activeSnapshot
        store.sendWeeklyReport(snapshot: snap) { result in
            isSending = false
            switch result {
            case .success(let count):
                statusBanner = (true, String(format: t("ui_weekly_send_ok"), count))
            case .failure(let err):
                statusBanner = (false, err.localizedDescription)
            }
        }
    }

    private func triggerScheduleTestPush() {
        testingSchedulePush = true
        scheduleTestResult = nil
        let cfg = store.weeklyReportConfig
        let wantAI = cfg.includeAIAnalysis && cfg.ai.enabled

        func dispatch(_ snapshot: WeeklyReportSnapshot) {
            store.sendWeeklyReport(snapshot: snapshot) { result in
                testingSchedulePush = false
                switch result {
                case .success(let count):
                    scheduleTestResult = (true, String(format: t("ui_weekly_send_ok"), count))
                case .failure(let err):
                    scheduleTestResult = (false, err.localizedDescription)
                }
            }
        }

        if wantAI {
            if let existing = liveSnapshot, existing.periodDays == cfg.reportDays, existing.aiSummary != nil {
                dispatch(existing)
            } else {
                store.generateWeeklyReport(includeAI: true, periodDays: cfg.reportDays) { snap, _ in
                    liveSnapshot = snap
                    dispatch(snap)
                }
            }
        } else {
            let snap = store.buildCurrentWeeklyReportSnapshot(periodDays: cfg.reportDays) ?? activeSnapshot
            dispatch(snap)
        }
    }
}
