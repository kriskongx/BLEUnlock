import SwiftUI

/// A sheet always compares two configurations against the very same frozen data.
struct TuningPreview: Identifiable {
    let id = UUID()
    let scope: LearningScope
    let name: String
    let target: String
    let replay: SignalReplay
    let original: ProximityTuning
    let undo: ProximityTuning?
    let learning: SignalLearning
    let enabled: Bool

    var trace: [RSSISamplePoint] { replay.samples[scope.device] ?? [] }
    var ready: Bool { trace.count >= 2 && (original.lock != nil || original.unlock != nil) }
}

extension RSSIChartDetailStore {
    func makeTuningPreview() -> TuningPreview? {
        guard let app = appDelegate, let selected = devices.first(where: { $0.id == selectedUUID }),
              app.ble.isMonitoring(uuid: selectedUUID) else { return nil }
        let context = app.replayContext
        let scope = app.learningScope(for: selectedUUID)
        let start = max(context.start, nowUptime - timeRange.duration)
        let samples = allDeviceSamples.mapValues { $0.filter { $0.uptime >= start && $0.uptime <= nowUptime } }
        let replay = SignalReplay(context: context, samples: samples, end: nowUptime,
                                  guards: app.replayGuards.filter { $0.uptime >= start - 6 && $0.uptime <= nowUptime })
        let undo = app.tuningUndo.flatMap { saved in
            saved.applied == app.currentTuning && saved.context == context ? saved.previous : nil
        }
        return TuningPreview(scope: scope, name: selected.name, target: app.activeWiFiProfileName ?? t("ui_calib_target_global"),
                             replay: replay, original: app.currentTuning, undo: undo,
                             learning: app.signalLearning.samples(for: scope), enabled: app.signalLearning.enabled)
    }
}

struct SignalTuningSheet: View {
    let preview: TuningPreview
    let commit: (ProximityTuning, ProximityTuning, Bool) -> Bool
    let toggleLearning: (Bool) -> Void
    let resetLearning: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProximityTuning
    @State private var current: ProximityTuning
    @State private var previous: ProximityTuning?
    @State private var baseline: SignalReplay.Result
    @State private var estimate: SignalReplay.Result
    @State private var samples: SignalLearning
    @State private var enabled: Bool
    @State private var prompt: Prompt?
    @State private var saved = false
    @State private var stale = false

    private enum Prompt: String, Identifiable {
        case apply, reset
        var id: String { rawValue }
    }

    init(preview: TuningPreview, commit: @escaping (ProximityTuning, ProximityTuning, Bool) -> Bool,
         toggleLearning: @escaping (Bool) -> Void, resetLearning: @escaping () -> Void) {
        self.preview = preview
        self.commit = commit
        self.toggleLearning = toggleLearning
        self.resetLearning = resetLearning
        let result = preview.replay.simulate(preview.original)
        _draft = State(initialValue: preview.original)
        _current = State(initialValue: preview.original)
        _previous = State(initialValue: preview.undo)
        _baseline = State(initialValue: result)
        _estimate = State(initialValue: result)
        _samples = State(initialValue: preview.learning)
        _enabled = State(initialValue: preview.enabled)
    }

    private var suggestion: ProximityTuning? {
        enabled ? samples.suggestion(for: current) : nil
    }

    private func apply(_ tuning: ProximityTuning, undo: Bool) {
        guard commit(tuning, current, undo) else {
            stale = true
            return
        }
        previous = undo ? nil : current
        current = tuning
        draft = tuning
        baseline = preview.replay.simulate(tuning)
        estimate = baseline
        saved = !undo
    }

    private func summary(_ settings: ProximityTuning) -> String {
        let unlock = settings.unlock.map { "\($0) dBm" } ?? t("ui_threshold_off")
        let lock = settings.lock.map { "\($0) dBm" } ?? t("ui_threshold_off")
        let delay = settings.lock == nil ? "" : "  ·  \(settings.delay)s"
        return "\(t("ui_sparkline_unlock")) \(unlock)  ·  \(t("ui_sparkline_lock")) \(lock)\(delay)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(t("ui_tune_title"), systemImage: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Text(preview.name).lineLimit(1).truncationMode(.middle)
                Text("·").foregroundColor(.secondary)
                Text(preview.target).lineLimit(1).foregroundColor(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    learningPanel
                    if preview.ready {
                        controls
                        comparison
                    } else {
                        Label(t("ui_tune_no_samples"), systemImage: "info.circle")
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.trailing, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack(spacing: 10) {
                if stale {
                    Text(t("ui_tune_stale")).foregroundColor(.orange)
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                } else {
                    if let previous {
                        Button(t("ui_tune_undo")) { apply(previous, undo: true) }
                            .help(summary(previous))
                    }
                    if saved && current == draft {
                        Label(t("ui_tune_saved"), systemImage: "checkmark.circle.fill").foregroundColor(.green)
                    }
                }
                Spacer()
                Button(t("ui_done")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("ui_tune_apply")) { prompt = .apply }
                    .buttonStyle(.borderedProminent)
                    .disabled(stale || !preview.ready || current == draft || !draft.canReplace(current))
            }
        }
        .padding(18)
        .frame(width: 580, height: preview.ready ? 535 : 285)
        .onChange(of: draft) { value in estimate = preview.replay.simulate(value) }
        .alert(item: $prompt) { action in
            switch action {
            case .apply:
                let target = String(format: t("ui_tune_scope"), preview.target)
                let detail = "\(target)\n\n\(summary(current))\n↓\n\(summary(draft))\n\n\(t("ui_tune_warning"))"
                return Alert(title: Text(t("ui_tune_confirm")), message: Text(detail),
                             primaryButton: .default(Text(t("ui_tune_apply"))) { apply(draft, undo: false) },
                             secondaryButton: .cancel())
            case .reset:
                return Alert(title: Text(t("ui_tune_clear")), message: Text(t("ui_tune_clear_body")),
                             primaryButton: .destructive(Text(t("ui_reset"))) {
                                 resetLearning()
                                 samples = SignalLearning()
                                 draft = current
                             }, secondaryButton: .cancel())
            }
        }
    }

    private var learningPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Toggle(t("ui_tune_learn"), isOn: Binding(get: { enabled }, set: {
                    enabled = $0
                    toggleLearning($0)
                }))
                .toggleStyle(.switch).controlSize(.small)
                Spacer()
                Text(String(format: t("ui_tune_counts"), samples.near.count, samples.away.count, samples.corrections.count))
                    .monospacedDigit().foregroundColor(.secondary)
                Button(t("ui_reset")) { prompt = .reset }
                    .controlSize(.small).disabled(samples == SignalLearning())
            }
            if let suggestion {
                HStack {
                    Label(summary(suggestion), systemImage: "lightbulb.fill")
                        .foregroundColor(.accentColor).font(.system(size: 11.5, weight: .medium))
                    Spacer()
                    Button(t("ui_tune_preview")) { draft = suggestion }
                        .controlSize(.small).disabled(!preview.ready || draft == suggestion)
                }
            } else {
                Text(learningHint).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12))
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.07)))
    }

    private var learningHint: String {
        if !enabled { return t("ui_tune_paused") }
        if samples.hasEnoughSamples { return t("ui_tune_overlap") }
        return String(format: t("ui_tune_learning"), SignalLearning.minimumNear, SignalLearning.minimumAway)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(t("ui_tune_draft")).font(.headline)
                Spacer()
                Text(String(format: t("ui_tune_window"), preview.trace.count,
                            RSSIChartTimeRange.formatAge(max(0, preview.replay.end - (preview.trace.first?.uptime ?? preview.replay.end)))))
                    .font(.caption).foregroundColor(.secondary)
            }
            SignalPreviewPlot(trace: preview.trace, end: preview.replay.end, tuning: draft, gap: preview.replay.context.maxGap)
                .frame(height: 102)
            if let unlock = draft.unlock {
                slider(t("ui_sparkline_unlock"), value: unlock, color: .green) { draft.unlock = max($0, draft.lock ?? -95) }
            }
            if let lock = draft.lock {
                slider(t("ui_sparkline_lock"), value: lock, color: .orange) { draft.lock = min($0, draft.unlock ?? -30) }
            }
            HStack {
                if draft.lock != nil {
                    Picker(t("lock_delay"), selection: $draft.delay) {
                        ForEach(Array(Set(ProximityTuning.delays + [current.delay])).sorted(), id: \.self) {
                            Text("\($0)s").tag($0)
                        }
                    }
                    .frame(width: 185).controlSize(.small)
                }
                Spacer()
                Button(t("ui_tune_revert")) { draft = current }.controlSize(.small).disabled(draft == current)
            }
        }
        .font(.system(size: 12))
    }

    private func slider(_ label: String, value: Int, color: Color, update: @escaping (Int) -> Void) -> some View {
        HStack {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(label)
            }
            .frame(width: 68, alignment: .leading)
            Slider(value: Binding(get: { Double(value) }, set: { update(Int($0.rounded())) }),
                   in: -95 ... -30).tint(color).controlSize(.small).accessibilityLabel(label)
            Text("\(value) dBm").monospacedDigit().frame(width: 68, alignment: .trailing)
        }
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(t("ui_tune_comparison")).font(.headline)
                Spacer()
                Text(summary(current)).font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            HStack(spacing: 2) {
                metric("ui_tune_away", baseline.away, estimate.away)
                metric("ui_tune_lost", baseline.lost, estimate.lost)
                metric("ui_tune_close", baseline.close, estimate.close)
                metric("ui_tune_dips", baseline.shortDips, estimate.shortDips)
                metric("ui_tune_deferred", baseline.deferred, estimate.deferred)
                metric("ui_tune_unknown", baseline.unknown, estimate.unknown)
            }
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.045)))
            Text(t("ui_tune_disclaimer"))
                .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func metric(_ key: String, _ old: Int, _ new: Int) -> some View {
        VStack(spacing: 4) {
            Text(t(key)).font(.system(size: 10.5)).foregroundColor(.secondary)
            HStack(spacing: 3) {
                Text("\(old)").foregroundColor(.secondary)
                Image(systemName: "arrow.right").font(.system(size: 9)).foregroundColor(.secondary)
                Text("\(new)").fontWeight(.semibold).foregroundColor(old == new ? .primary : .accentColor)
            }
            .font(.system(size: 13).monospacedDigit())
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity)
    }
}

private struct SignalPreviewPlot: View {
    let trace: [RSSISamplePoint]
    let end: TimeInterval
    let tuning: ProximityTuning
    let gap: TimeInterval

    var body: some View {
        Canvas { context, size in
            guard let first = trace.first else { return }
            func y(_ rssi: Int) -> CGFloat {
                4 + (size.height - 8) * (CGFloat(-30 - max(-95, min(-30, rssi))) / 65)
            }
            for tick in [-45, -60, -75, -90] {
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: y(tick)))
                grid.addLine(to: CGPoint(x: size.width, y: y(tick)))
                context.stroke(grid, with: .color(.primary.opacity(0.08)), lineWidth: 0.6)
            }
            var line = Path()
            var last: TimeInterval?
            for sample in trace {
                let x = size.width * (sample.uptime - first.uptime) / max(0.1, end - first.uptime)
                let point = CGPoint(x: x, y: y(sample.rssi))
                if let last, sample.uptime - last <= gap {
                    line.addLine(to: point)
                } else {
                    line.move(to: point)
                    line.addLine(to: CGPoint(x: x + 0.5, y: point.y))
                }
                last = sample.uptime
            }
            context.stroke(line, with: .color(.accentColor), lineWidth: 1.5)
            for (threshold, color) in [(tuning.lock, Color.orange), (tuning.unlock, Color.green)] {
                guard let threshold else { continue }
                var rule = Path()
                rule.move(to: CGPoint(x: 0, y: y(threshold)))
                rule.addLine(to: CGPoint(x: size.width, y: y(threshold)))
                context.stroke(rule, with: .color(color), style: StrokeStyle(lineWidth: 1.4, dash: [5, 3]))
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
        .accessibilityLabel(t("ui_chart_window_title"))
    }
}
