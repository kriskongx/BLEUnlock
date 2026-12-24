import Cocoa
import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

// MARK: - RSSI Expanded Live Chart Window (1m / 5m / 15m / 30m)

private let rssiChartTimeRangePrefKey = "rssiChartTimeRangeSeconds"

struct RSSIChartDeviceItem: Identifiable, Equatable {
    let id: UUID
    let name: String
    let model: String?
    let compactModel: String?
    let symbol: String
    let rssi: Int?
}

final class RSSIChartDetailStore: ObservableObject {
    weak var appDelegate: AppDelegate?
    @Published var selectedUUID: UUID
    @Published var devices: [RSSIChartDeviceItem] = []
    @Published var samples: [RSSISamplePoint] = []
    @Published var allDeviceSamples: [UUID: [RSSISamplePoint]] = [:]
    @Published var eventMarkers: [RSSIChartEventMarker] = []
    @Published var unlockRSSI: Int? = nil
    @Published var lockRSSI: Int? = nil
    @Published var currentRSSI: Int? = nil
    @Published var nowUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    @Published var timeRange: RSSIChartTimeRange
    @Published var isPaused: Bool = false
    private var timer: Timer?

    init(appDelegate: AppDelegate?, initialUUID: UUID) {
        self.appDelegate = appDelegate
        self.selectedUUID = initialUUID
        let stored = UserDefaults.standard.integer(forKey: rssiChartTimeRangePrefKey)
        self.timeRange = RSSIChartTimeRange(rawValue: stored) ?? RSSIChartTimeRange.defaultRange
        refresh()
    }

    func setTimeRange(_ range: RSSIChartTimeRange) {
        guard timeRange != range else { return }
        timeRange = range
        UserDefaults.standard.set(range.rawValue, forKey: rssiChartTimeRangePrefKey)
        refresh(preserveFrozenTimestamp: isPaused)
    }

    func togglePaused() {
        isPaused.toggle()
        if !isPaused {
            refresh()
        }
    }

    func startLiveUpdates() {
        if !isPaused {
            refresh()
        }
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, !self.isPaused else { return }
            self.refresh()
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    deinit {
        stopLiveUpdates()
    }

    func stopLiveUpdates() {
        timer?.invalidate()
        timer = nil
    }

    func selectDevice(_ uuid: UUID) {
        selectedUUID = uuid
        refresh(preserveFrozenTimestamp: isPaused)
    }

    func exportCSV(overlayAll: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "BLEUnlock-rssi-\(timeRange.csvTag).csv"
        panel.title = t("ui_chart_export_csv")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let targetDevices = overlayAll ? devices : devices.filter { $0.id == selectedUUID }
        var lines = ["device_name,model,seconds_ago,rssi_dbm"]
        let now = nowUptime
        for dev in targetDevices {
            let pts = allDeviceSamples[dev.id] ?? []
            let safeName = dev.name.replacingOccurrences(of: "\"", with: "\"\"")
            let safeModel = (dev.model ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            for pt in pts {
                let ago = max(0, now - pt.uptime)
                lines.append("\"\(safeName)\",\"\(safeModel)\",\(String(format: "%.1f", ago)),\(pt.rssi)")
            }
        }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    func refresh(preserveFrozenTimestamp: Bool = false) {
        guard let app = appDelegate else { return }
        let ble = app.ble
        let now = preserveFrozenTimestamp ? nowUptime : ProcessInfo.processInfo.systemUptime
        nowUptime = now

        let monitoredList: [RSSIChartDeviceItem] = ble.monitoredUUIDs.map { uuid in
            let dev = ble.devices[uuid]
            let title = app.effectiveDisplayTitle(for: uuid)
            let rawModel = dev?.displayModelSubtitle()
            let compact = DeviceModelFormatter.compactModelLabel(model: rawModel, deviceName: title)
            let sym = BLEUnlockUIStore.symbolName(for: dev, fallbackTitle: title)
            return RSSIChartDeviceItem(
                id: uuid,
                name: title,
                model: rawModel,
                compactModel: compact,
                symbol: sym,
                rssi: app.displayedRSSI(for: uuid)
            )
        }.sorted { a, b in
            if a.name.count != b.name.count { return a.name.count < b.name.count }
            let nameCmp = a.name.localizedStandardCompare(b.name)
            if nameCmp != .orderedSame { return nameCmp == .orderedAscending }
            let ma = a.model ?? ""
            let mb = b.model ?? ""
            if ma != mb { return ma.localizedStandardCompare(mb) == .orderedAscending }
            return a.id.uuidString < b.id.uuidString
        }
        devices = monitoredList
        if !monitoredList.isEmpty && !monitoredList.contains(where: { $0.id == selectedUUID }) {
            selectedUUID = monitoredList[0].id
        }

        var map: [UUID: [RSSISamplePoint]] = [:]
        let window = timeRange.duration
        for dev in monitoredList {
            let pts = app.rssiHistory.samples(for: dev.id, now: now, windowSeconds: window)
            map[dev.id] = preserveFrozenTimestamp ? pts.filter { $0.uptime <= now } : pts
        }
        allDeviceSamples = map
        let fallback = app.rssiHistory.samples(for: selectedUUID, now: now, windowSeconds: window)
        samples = map[selectedUUID] ?? (preserveFrozenTimestamp ? fallback.filter { $0.uptime <= now } : fallback)
        eventMarkers = RSSIChartEventMarker.markers(
            from: app.activityHistory,
            nowDate: Date(),
            nowUptime: now,
            windowSeconds: window
        )
        currentRSSI = app.displayedRSSI(for: selectedUUID)
        unlockRSSI = ble.unlockRSSI != ble.UNLOCK_DISABLED ? ble.unlockRSSI : nil
        lockRSSI = ble.lockRSSI != ble.LOCK_DISABLED ? ble.lockRSSI : nil
    }
}

private struct HoverScrubModifier: ViewModifier {
    var onMove: (CGPoint?) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 13.0, *) {
            content.onContinuousHover { phase in
                switch phase {
                case .active(let loc):
                    onMove(loc)
                case .ended:
                    onMove(nil)
                }
            }
        } else {
            content
        }
    }
}

private final class HorizontalScrollController: ObservableObject {
    @Published var canScrollLeft: Bool = false
    @Published var canScrollRight: Bool = false
    weak var scrollView: NSScrollView?

    func updateCapabilities() {
        guard let sv = scrollView, let doc = sv.documentView else {
            if canScrollLeft { canScrollLeft = false }
            if canScrollRight { canScrollRight = false }
            return
        }
        let visibleWidth = sv.contentView.bounds.width
        let contentWidth = doc.frame.width
        let maxOffset = max(0, contentWidth - visibleWidth)
        let currentX = sv.contentView.bounds.origin.x
        let left = maxOffset > 1 && currentX > 1
        let right = maxOffset > 1 && currentX < maxOffset - 1
        if canScrollLeft != left { canScrollLeft = left }
        if canScrollRight != right { canScrollRight = right }
    }

    func scrollBy(_ deltaX: CGFloat, animated: Bool = true) {
        guard let sv = scrollView, let doc = sv.documentView else { return }
        let clip = sv.contentView
        let maxOffset = max(0, doc.frame.width - clip.bounds.width)
        guard maxOffset > 0 else { return }
        let targetX = max(0, min(maxOffset, clip.bounds.origin.x + deltaX))
        let targetPoint = NSPoint(x: targetX, y: clip.bounds.origin.y)
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2
                ctx.allowsImplicitAnimation = true
                clip.animator().setBoundsOrigin(targetPoint)
            }, completionHandler: { [weak self] in
                sv.reflectScrolledClipView(clip)
                DispatchQueue.main.async { self?.updateCapabilities() }
            })
        } else {
            clip.setBoundsOrigin(targetPoint)
            sv.reflectScrolledClipView(clip)
            updateCapabilities()
        }
    }
}

private struct HorizontalScrollHelper: NSViewRepresentable {
    let controller: HorizontalScrollController

    final class ProbeView: NSView {
        weak var controller: HorizontalScrollController?
        private weak var observedScrollView: NSScrollView?
        private var wheelMonitor: Any?
        private var observers: [NSObjectProtocol] = []

        deinit {
            teardown()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            scheduleAttach()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                teardown()
            } else {
                scheduleAttach()
            }
        }

        func scheduleAttach() {
            DispatchQueue.main.async { [weak self] in
                self?.attachIfNeeded()
            }
        }

        private func teardown() {
            if let monitor = wheelMonitor {
                NSEvent.removeMonitor(monitor)
                wheelMonitor = nil
            }
            let nc = NotificationCenter.default
            for token in observers {
                nc.removeObserver(token)
            }
            observers.removeAll()
            observedScrollView = nil
        }

        private func attachIfNeeded() {
            guard let win = window, win.isVisible, let sv = enclosingScrollView else {
                teardown()
                return
            }
            if observedScrollView === sv {
                controller?.updateCapabilities()
                return
            }
            teardown()
            observedScrollView = sv
            controller?.scrollView = sv

            sv.contentView.postsBoundsChangedNotifications = true
            sv.contentView.postsFrameChangedNotifications = true
            sv.documentView?.postsFrameChangedNotifications = true

            let nc = NotificationCenter.default
            let update: (Notification) -> Void = { [weak self] _ in
                DispatchQueue.main.async {
                    self?.controller?.updateCapabilities()
                }
            }
            observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: sv.contentView, queue: .main, using: update))
            observers.append(nc.addObserver(forName: NSView.frameDidChangeNotification, object: sv.contentView, queue: .main, using: update))
            if let doc = sv.documentView {
                observers.append(nc.addObserver(forName: NSView.frameDidChangeNotification, object: doc, queue: .main, using: update))
            }
            observers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { [weak self] _ in
                self?.teardown()
            })

            wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self, weak sv] event in
                guard let self = self, let sv = sv,
                      let win = sv.window, event.window === win else {
                    return event
                }
                let pt = sv.convert(event.locationInWindow, from: nil)
                guard sv.bounds.contains(pt) else { return event }

                // Convert vertical wheel (or vertical trackpad scroll) over the horizontal pill bar into horizontal scroll.
                if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) && event.scrollingDeltaY != 0 {
                    let delta = event.hasPreciseScrollingDeltas ? -event.scrollingDeltaY : -event.scrollingDeltaY * 3.0
                    self.controller?.scrollBy(delta, animated: false)
                    return nil
                }
                return event
            }

            controller?.updateCapabilities()
        }
    }

    func makeNSView(context: Context) -> ProbeView {
        let v = ProbeView()
        v.controller = controller
        return v
    }

    func updateNSView(_ nsView: ProbeView, context: Context) {
        nsView.controller = controller
        nsView.scheduleAttach()
    }
}

struct RSSIChartDetailView: View {
    @ObservedObject var chartStore: RSSIChartDetailStore
    @StateObject private var pillScrollController = HorizontalScrollController()
    @State private var hoverLocation: CGPoint? = nil
    @State private var overlayAllDevices: Bool = false
    @State private var tuningPreview: TuningPreview?

    private let minRSSI: Double = -95
    private let maxRSSI: Double = -30
    private let yTicks: [Int] = [-30, -45, -60, -75, -90]
    private let overlayPalette: [Color] = [.accentColor, .purple, .pink, .teal, .indigo, .mint]

    private func seriesColor(for index: Int) -> Color {
        overlayPalette[index % overlayPalette.count]
    }

    private var selectedDeviceInfo: RSSIChartDeviceItem? {
        chartStore.devices.first(where: { $0.id == chartStore.selectedUUID })
    }

    private var stats: (min: Int, avg: Int, max: Int)? {
        guard !chartStore.samples.isEmpty else { return nil }
        let values = chartStore.samples.map(\.rssi)
        guard let lo = values.min(), let hi = values.max() else { return nil }
        let avg = Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
        return (lo, avg, hi)
    }

    private func yPos(for rssi: Int, height: CGFloat, topPad: CGFloat, bottomPad: CGFloat) -> CGFloat {
        let clamped = min(maxRSSI, max(minRSSI, Double(rssi)))
        let norm = (clamped - minRSSI) / (maxRSSI - minRSSI)
        let usable = max(1, height - topPad - bottomPad)
        return height - bottomPad - CGFloat(norm) * usable
    }

    private func xPos(for uptime: TimeInterval, width: CGFloat, leftPad: CGFloat, rightPad: CGFloat) -> CGFloat {
        let span = chartStore.timeRange.duration
        let start = chartStore.nowUptime - span
        let frac = max(0, min(1, (uptime - start) / span))
        return leftPad + CGFloat(frac) * max(1, width - leftPad - rightPad)
    }

    private func rangeLabel(_ range: RSSIChartTimeRange) -> String {
        switch range {
        case .oneMinute: return t("ui_chart_range_1m")
        case .fiveMinutes: return t("ui_chart_range_5m")
        case .fifteenMinutes: return t("ui_chart_range_15m")
        case .thirtyMinutes: return t("ui_chart_range_30m")
        }
    }

    private var timeRangeSelector: some View {
        HStack(spacing: 2) {
            ForEach(RSSIChartTimeRange.allCases) { range in
                let isSelected = chartStore.timeRange == range
                Button(action: {
                    chartStore.setTimeRange(range)
                }) {
                    Text(rangeLabel(range))
                        .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular).monospacedDigit())
                        .foregroundColor(isSelected ? .white : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule().fill(isSelected ? Color.accentColor : Color.clear)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            Capsule().fill(Color.primary.opacity(0.07))
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header with device title & live RSSI + stats
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: selectedDeviceInfo?.symbol ?? "wave.3.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(selectedDeviceInfo?.name ?? t("ui_sparkline_title"))
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        if let model = selectedDeviceInfo?.model,
                           !model.isEmpty,
                           !(selectedDeviceInfo?.name.lowercased().contains(model.lowercased()) ?? false) {
                            Text(model)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule().fill(Color.primary.opacity(0.08))
                                )
                                .lineLimit(1)
                        }
                    }
                    if let s = stats {
                        Text(String(format: t("ui_chart_stats_summary"), s.max, s.avg, s.min, chartStore.samples.count))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundColor(.secondary)
                    } else {
                        Text(t("ui_sparkline_waiting"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Button(action: {
                    chartStore.togglePaused()
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: chartStore.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 9.5))
                        Text(chartStore.isPaused ? t("ui_chart_paused_btn") : t("ui_chart_pause_btn"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(chartStore.isPaused ? .white : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(chartStore.isPaused ? Color.orange : Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                if chartStore.devices.count > 1 {
                    Button(action: {
                        overlayAllDevices.toggle()
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: overlayAllDevices ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                                .font(.system(size: 10.5))
                            Text(t("ui_chart_overlay_btn"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(overlayAllDevices ? .white : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(overlayAllDevices ? Color.accentColor : Color.primary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
                Button(action: {
                    chartStore.exportCSV(overlayAll: overlayAllDevices)
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 10.5))
                        Text(t("ui_chart_export_csv"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                if let live = chartStore.currentRSSI {
                    Text("\(live) dBm")
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(Color.accentColor.opacity(0.13))
                        )
                } else {
                    Text(t("not_detected"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                }
            }

            HStack(spacing: 8) {
                if chartStore.devices.count > 1 {
                    HStack(spacing: 4) {
                        if pillScrollController.canScrollLeft {
                            Button(action: {
                                pillScrollController.scrollBy(-160)
                            }) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.secondary)
                                    .frame(width: 20, height: 22)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(Color.primary.opacity(0.07))
                                    )
                            }
                            .buttonStyle(.plain)
                        }

                        ScrollViewReader { proxy in
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(chartStore.devices, id: \.id) { dev in
                                        let selected = dev.id == chartStore.selectedUUID
                                        Button(action: {
                                            chartStore.selectDevice(dev.id)
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                proxy.scrollTo(dev.id, anchor: .center)
                                            }
                                        }) {
                                            HStack(spacing: 5) {
                                                Image(systemName: dev.symbol)
                                                    .font(.system(size: 10.5))
                                                Text(dev.name)
                                                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                                    .lineLimit(1)
                                                if let compact = dev.compactModel {
                                                    Text(compact)
                                                        .font(.system(size: 10, weight: .medium))
                                                        .foregroundColor(selected ? .white.opacity(0.88) : .secondary)
                                                        .padding(.horizontal, 5)
                                                        .padding(.vertical, 1)
                                                        .background(
                                                            Capsule().fill(selected ? Color.white.opacity(0.18) : Color.primary.opacity(0.08))
                                                        )
                                                        .lineLimit(1)
                                                }
                                                if let r = dev.rssi {
                                                    Text("\(r)")
                                                        .font(.system(size: 10.5).monospacedDigit())
                                                        .foregroundColor(selected ? .white.opacity(0.85) : .secondary)
                                                }
                                            }
                                            .foregroundColor(selected ? .white : .primary.opacity(0.85))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4)
                                            .background(
                                                Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(0.07))
                                            )
                                            .contentShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                        .id(dev.id)
                                    }
                                }
                                .background(HorizontalScrollHelper(controller: pillScrollController))
                            }
                            .onAppear {
                                DispatchQueue.main.async {
                                    proxy.scrollTo(chartStore.selectedUUID, anchor: .center)
                                    pillScrollController.updateCapabilities()
                                }
                            }
                            .onChange(of: chartStore.selectedUUID) { newID in
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    proxy.scrollTo(newID, anchor: .center)
                                }
                            }
                        }

                        if pillScrollController.canScrollRight {
                            Button(action: {
                                pillScrollController.scrollBy(160)
                            }) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.secondary)
                                    .frame(width: 20, height: 22)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(Color.primary.opacity(0.07))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    Text(t("ui_chart_range_title"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer(minLength: 8)
                }

                Button {
                    tuningPreview = chartStore.makeTuningPreview()
                } label: {
                    Label(t("ui_tune_open"), systemImage: "slider.horizontal.3")
                }
                .controlSize(.small)
                .disabled(selectedDeviceInfo == nil)
                timeRangeSelector
                    .fixedSize()
            }

            // Expanded interactive chart
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let leftPad: CGFloat = 44
                let rightPad: CGFloat = 14
                let topPad: CGFloat = 14
                let bottomPad: CGFloat = 24
                let plotW = max(1, w - leftPad - rightPad)

                let hoveredSample: RSSISamplePoint? = {
                    guard let loc = hoverLocation, !chartStore.samples.isEmpty else { return nil }
                    let clampedX = max(leftPad, min(w - rightPad, loc.x))
                    let targetFrac = Double((clampedX - leftPad) / plotW)
                    let span = chartStore.timeRange.duration
                    let targetUptime = (chartStore.nowUptime - span) + targetFrac * span
                    return chartStore.samples.min(by: { abs($0.uptime - targetUptime) < abs($1.uptime - targetUptime) })
                }()

                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )

                    // Horizontal gridlines & Y-axis dBm ticks
                    ForEach(yTicks, id: \.self) { tick in
                        let y = yPos(for: tick, height: h, topPad: topPad, bottomPad: bottomPad)
                        Path { p in
                            p.move(to: CGPoint(x: leftPad, y: y))
                            p.addLine(to: CGPoint(x: w - rightPad, y: y))
                        }
                        .stroke(Color.primary.opacity(0.07), lineWidth: 0.5)

                        Text("\(tick)")
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundColor(.secondary.opacity(0.8))
                            .frame(width: leftPad - 8, alignment: .trailing)
                            .position(x: (leftPad - 8) / 2 + 2, y: y)
                    }

                    // X-axis time ticks
                    let xTicks: [(Double, String)] = chartStore.timeRange.xAxisTicks + [(1.0, t("ui_chart_now"))]
                    ForEach(xTicks, id: \.0) { frac, label in
                        let x = leftPad + CGFloat(frac) * plotW
                        Text(label)
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundColor(.secondary.opacity(0.8))
                            .position(x: min(w - 18, max(leftPad + 10, x)), y: h - 10)
                    }

                    // Unlock threshold dashed line
                    if let u = chartStore.unlockRSSI {
                        let y = yPos(for: u, height: h, topPad: topPad, bottomPad: bottomPad)
                        Path { p in
                            p.move(to: CGPoint(x: leftPad, y: y))
                            p.addLine(to: CGPoint(x: w - rightPad, y: y))
                        }
                        .stroke(Color.green.opacity(0.65), style: StrokeStyle(lineWidth: 1.1, dash: [4, 3]))

                        Text("\(t("ui_sparkline_unlock")) \(u)")
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(.green)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Color(NSColor.windowBackgroundColor).opacity(0.85)))
                            .position(x: leftPad + 36, y: max(topPad + 6, y - 9))
                    }

                    // Lock threshold dashed line
                    if let l = chartStore.lockRSSI {
                        let y = yPos(for: l, height: h, topPad: topPad, bottomPad: bottomPad)
                        Path { p in
                            p.move(to: CGPoint(x: leftPad, y: y))
                            p.addLine(to: CGPoint(x: w - rightPad, y: y))
                        }
                        .stroke(Color.orange.opacity(0.65), style: StrokeStyle(lineWidth: 1.1, dash: [4, 3]))

                        Text("\(t("ui_sparkline_lock")) \(l)")
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(.orange)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Color(NSColor.windowBackgroundColor).opacity(0.85)))
                            .position(x: w - rightPad - 36, y: min(h - bottomPad - 8, y + 9))
                    }

                    // Activity event vertical markers (unlock / lock / cancel / intruded)
                    ForEach(chartStore.eventMarkers) { marker in
                        let mx = xPos(for: marker.uptime, width: w, leftPad: leftPad, rightPad: rightPad)
                        let markerStyle: (color: Color, symbol: String, label: String) = {
                            switch marker.kind {
                            case .unlocked, .woke:
                                return (.green, "lock.open.fill", t("ui_event_unlocked"))
                            case .lockedAway:
                                return (.orange, "lock.fill", t("ui_event_locked_away"))
                            case .lockedSignalLost:
                                return (.orange, "wifi.slash", t("ui_event_locked_lost"))
                            case .lockCanceled:
                                return (.blue, "arrow.uturn.backward.circle.fill", t("ui_event_lock_canceled"))
                            case .intruded:
                                return (.red, "exclamationmark.shield.fill", t("ui_trigger_intruded"))
                            default:
                                return (.secondary, "circle.fill", "")
                            }
                        }()
                        let ageText = RSSIChartTimeRange.formatAge(max(0, chartStore.nowUptime - marker.uptime))
                        let devPart = marker.deviceName.map { " · \($0)" } ?? ""
                        let rssiPart = marker.rssi.map { " (\($0) dBm)" } ?? ""

                        Path { p in
                            p.move(to: CGPoint(x: mx, y: topPad + 8))
                            p.addLine(to: CGPoint(x: mx, y: h - bottomPad))
                        }
                        .stroke(markerStyle.color.opacity(0.45), style: StrokeStyle(lineWidth: 1.0, dash: [2, 3]))

                        Image(systemName: markerStyle.symbol)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(markerStyle.color)
                            .padding(3)
                            .background(Circle().fill(Color(NSColor.windowBackgroundColor).opacity(0.92)))
                            .overlay(Circle().strokeBorder(markerStyle.color.opacity(0.5), lineWidth: 0.75))
                            .position(x: min(w - rightPad - 8, max(leftPad + 8, mx)), y: topPad + 6)
                            .help("\(markerStyle.label)\(devPart)\(rssiPart) · \(ageText)")
                    }

                    // Gradient area fill & live curve(s)
                    if overlayAllDevices && chartStore.devices.count > 1 {
                        ForEach(Array(chartStore.devices.enumerated()), id: \.element.id) { idx, dev in
                            let pts = chartStore.allDeviceSamples[dev.id] ?? []
                            let col = seriesColor(for: idx)
                            if pts.count >= 2 {
                                Path { p in
                                    for (sIdx, sample) in pts.enumerated() {
                                        let x = xPos(for: sample.uptime, width: w, leftPad: leftPad, rightPad: rightPad)
                                        let y = yPos(for: sample.rssi, height: h, topPad: topPad, bottomPad: bottomPad)
                                        if sIdx == 0 {
                                            p.move(to: CGPoint(x: x, y: y))
                                        } else {
                                            p.addLine(to: CGPoint(x: x, y: y))
                                        }
                                    }
                                }
                                .stroke(col, style: StrokeStyle(lineWidth: dev.id == chartStore.selectedUUID ? 2.2 : 1.5, lineCap: .round, lineJoin: .round))
                            }
                            if let last = pts.last {
                                let lx = xPos(for: last.uptime, width: w, leftPad: leftPad, rightPad: rightPad)
                                let ly = yPos(for: last.rssi, height: h, topPad: topPad, bottomPad: bottomPad)
                                Circle()
                                    .fill(col)
                                    .frame(width: 5.5, height: 5.5)
                                    .position(x: lx, y: ly)
                            }
                        }
                    } else if chartStore.samples.count >= 2 {
                        Path { p in
                            let first = chartStore.samples[0]
                            let firstX = xPos(for: first.uptime, width: w, leftPad: leftPad, rightPad: rightPad)
                            p.move(to: CGPoint(x: firstX, y: h - bottomPad))
                            for sample in chartStore.samples {
                                let x = xPos(for: sample.uptime, width: w, leftPad: leftPad, rightPad: rightPad)
                                let y = yPos(for: sample.rssi, height: h, topPad: topPad, bottomPad: bottomPad)
                                p.addLine(to: CGPoint(x: x, y: y))
                            }
                            if let last = chartStore.samples.last {
                                let lastX = xPos(for: last.uptime, width: w, leftPad: leftPad, rightPad: rightPad)
                                p.addLine(to: CGPoint(x: lastX, y: h - bottomPad))
                            }
                            p.closeSubpath()
                        }
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.24), Color.accentColor.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        Path { p in
                            for (idx, sample) in chartStore.samples.enumerated() {
                                let x = xPos(for: sample.uptime, width: w, leftPad: leftPad, rightPad: rightPad)
                                let y = yPos(for: sample.rssi, height: h, topPad: topPad, bottomPad: bottomPad)
                                if idx == 0 {
                                    p.move(to: CGPoint(x: x, y: y))
                                } else {
                                    p.addLine(to: CGPoint(x: x, y: y))
                                }
                            }
                        }
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                    }

                    // Latest sample glowing dot (single-device mode)
                    if !overlayAllDevices, let last = chartStore.samples.last {
                        let lx = xPos(for: last.uptime, width: w, leftPad: leftPad, rightPad: rightPad)
                        let ly = yPos(for: last.rssi, height: h, topPad: topPad, bottomPad: bottomPad)
                        Circle()
                            .fill(Color.accentColor.opacity(0.28))
                            .frame(width: 12, height: 12)
                            .position(x: lx, y: ly)
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                            .position(x: lx, y: ly)
                    }

                    // Hover crosshair & readout
                    if let hs = hoveredSample {
                        let hx = xPos(for: hs.uptime, width: w, leftPad: leftPad, rightPad: rightPad)
                        let hy = yPos(for: hs.rssi, height: h, topPad: topPad, bottomPad: bottomPad)
                        let age = max(0, chartStore.nowUptime - hs.uptime)

                        Path { p in
                            p.move(to: CGPoint(x: hx, y: topPad))
                            p.addLine(to: CGPoint(x: hx, y: h - bottomPad))
                        }
                        .stroke(Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))

                        Circle()
                            .fill(Color.white)
                            .frame(width: 7, height: 7)
                            .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                            .position(x: hx, y: hy)

                        Text("\(RSSIChartTimeRange.formatAge(age)) · \(hs.rssi) dBm")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule().fill(Color(NSColor.controlBackgroundColor))
                                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                            )
                            .position(x: min(w - 62, max(leftPad + 54, hx)), y: max(topPad + 10, hy - 18))
                    }
                }
                .modifier(HoverScrubModifier { loc in
                    hoverLocation = loc
                })
            }
            .frame(minHeight: 190)

            if overlayAllDevices && chartStore.devices.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(chartStore.devices.enumerated()), id: \.element.id) { idx, dev in
                            HStack(spacing: 4) {
                                Circle().fill(seriesColor(for: idx)).frame(width: 7, height: 7)
                                Text(dev.compactModel.map { "\(dev.name) (\($0))" } ?? dev.name)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }

            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                    Text(t("ui_chart_legend_rssi")).font(.system(size: 11)).foregroundColor(.secondary)
                }
                if let u = chartStore.unlockRSSI {
                    HStack(spacing: 4) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text("\(t("ui_sparkline_unlock")) \(u) dBm").font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary)
                    }
                }
                if let l = chartStore.lockRSSI {
                    HStack(spacing: 4) {
                        Circle().fill(Color.orange).frame(width: 6, height: 6)
                        Text("\(t("ui_sparkline_lock")) \(l) dBm").font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary)
                    }
                }
                Spacer()
                Text(t("ui_chart_hover_hint"))
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary.opacity(0.8))
            }
        }
        .padding(16)
        .frame(minWidth: 560, minHeight: 320)
        .sheet(item: $tuningPreview) { preview in
            SignalTuningSheet(preview: preview, commit: { proposed, expected, undo in
                guard let app = chartStore.appDelegate else { return false }
                return app.applyTuning(proposed, replacing: expected, context: preview.replay.context, undo: undo)
            }, toggleLearning: { enabled in
                chartStore.appDelegate?.signalLearning.setEnabled(enabled)
            }, resetLearning: {
                chartStore.appDelegate?.signalLearning.reset(preview.scope)
            })
        }
    }
}

// MARK: - Interactive Distance Calibration Wizard

struct DistanceCalibrationWizardView: View {
    private enum WizardPhase {
        case nearIdle
        case nearSampling
        case farIdle
        case farPrep
        case farSampling
        case result
    }

    @ObservedObject var store: BLEUnlockUIStore
    var onDismiss: () -> Void

    @State private var selectedDeviceID: UUID? = nil
    @State private var phase: WizardPhase = .nearIdle
    @State private var countdownRemaining: Double = 0
    @State private var nearSamples: [Int] = []
    @State private var farSamples: [Int] = []
    @State private var recommendation: DistanceCalibrationRecommendation? = nil
    @State private var selectedProfileID: UUID? = nil
    @State private var appliedSuccess: Bool = false
    @State private var appliedOffsetSuccess: Bool = false
    @State private var sampleTimer: Timer? = nil
    @State private var calibrationScope: LearningScope?
    @State private var calibrationStart: TimeInterval = 0
    @State private var learningGeneration: UUID?
    @State private var extendedSampling = false

    private var activeDevice: UIDeviceRow? {
        if let id = selectedDeviceID, let dev = store.monitoredDevices.first(where: { $0.id == id }) {
            return dev
        }
        return store.monitoredDevices.first(where: { $0.rssi != nil }) ?? store.monitoredDevices.first
    }

    private var currentStepIndex: Int {
        switch phase {
        case .nearIdle, .nearSampling: return 1
        case .farIdle, .farPrep, .farSampling: return 2
        case .result: return 3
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
                    Image(systemName: "wave.3.right.circle.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ui_calib_wizard_title"))
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(t("ui_calib_wizard_subtitle"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            // Stepper bar
            HStack(spacing: 8) {
                stepBadge(step: 1, title: t("ui_calib_step_near"))
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.6))
                stepBadge(step: 2, title: t("ui_calib_step_far"))
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.6))
                stepBadge(step: 3, title: t("ui_calib_step_result"))
                Spacer()
            }

            // Device selector bar
            HStack(spacing: 10) {
                Text(t("ui_calib_device_label"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                if store.monitoredDevices.isEmpty {
                    Text(t("ui_calib_no_device"))
                        .font(.system(size: 12))
                        .foregroundColor(.orange)
                } else {
                    Picker("", selection: Binding(
                        get: { activeDevice?.id ?? UUID() },
                        set: { id in
                            if id != selectedDeviceID { resetWizard() }
                            selectedDeviceID = id
                        }
                    )) {
                        ForEach(store.monitoredDevices) { dev in
                            let suffix = dev.rssi.map { " (\($0) dBm)" } ?? ""
                            Text("\(dev.title)\(suffix)").tag(dev.id)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: AppPickerWidth.standard)
                    .disabled(phase == .nearSampling || phase == .farPrep || phase == .farSampling)
                }
                Spacer()
                if let rssi = activeDevice?.rssi {
                    HStack(spacing: 4) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text("\(rssi) dBm")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.green.opacity(0.12)))
                } else if !store.monitoredDevices.isEmpty {
                    Text(t("ui_calib_waiting_signal"))
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.045)))

            // Main step content card
            VStack(alignment: .leading, spacing: 12) {
                switch phase {
                case .nearIdle, .nearSampling:
                    nearStepView
                case .farIdle, .farPrep, .farSampling:
                    farStepView
                case .result:
                    resultStepView
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))

            // Footer buttons
            HStack(spacing: 8) {
                if phase == .result || phase == .farIdle {
                    Button(t("ui_calib_restart")) {
                        resetWizard()
                    }
                    .controlSize(.regular)
                }
                Spacer()
                Button(t("ui_close")) {
                    stopTimer()
                    onDismiss()
                }
                .controlSize(.regular)
            }
        }
        .padding(18)
        .frame(width: 500, height: 470)
        .onAppear {
            if selectedDeviceID == nil {
                selectedDeviceID = activeDevice?.id
            }
        }
        .onDisappear {
            stopTimer()
        }
    }

    private func stepBadge(step: Int, title: String) -> some View {
        let isCurrent = currentStepIndex == step
        let isDone = currentStepIndex > step
        return HStack(spacing: 5) {
            ZStack {
                Circle()
                    .fill(isDone ? Color.green : (isCurrent ? Color.accentColor : Color.primary.opacity(0.12)))
                    .frame(width: 18, height: 18)
                if isDone {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white)
                } else {
                    Text("\(step)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundColor(isCurrent ? .white : .secondary)
                }
            }
            Text(title)
                .font(.system(size: 11.5, weight: isCurrent ? .semibold : .regular))
                .foregroundColor(isCurrent ? .primary : .secondary)
        }
    }

    private var nearStepView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(t("ui_calib_near_heading"), systemImage: "laptopcomputer")
                .font(.system(size: 13.5, weight: .semibold))
            Text(t("ui_calib_near_desc"))
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if phase == .nearSampling {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: samplingProgress)
                    if extendedSampling { Text(t("ui_calib_extend")).font(.caption).foregroundColor(.secondary) }
                    HStack {
                        Text(String(format: t("ui_calib_sampling_progress"), Int(ceil(countdownRemaining)), nearSamples.count))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundColor(.secondary)
                        Spacer()
                        if let med = DistanceCalibrationCalculator.median(of: nearSamples) {
                            Text("\(t("ui_calib_median_label")): \(med) dBm")
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundColor(.accentColor)
                        }
                    }
                }
                .padding(.top, 4)
            } else {
                Spacer(minLength: 4)
                Button(action: { startNearSampling() }) {
                    Label(t("ui_calib_start_near"), systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(activeDevice == nil)
            }
        }
    }

    private var farStepView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let nearMed = DistanceCalibrationCalculator.median(of: nearSamples) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text(String(format: t("ui_calib_near_done_badge"), nearMed, nearSamples.count))
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundColor(.secondary)
                }
            }

            Label(t("ui_calib_far_heading"), systemImage: "figure.walk")
                .font(.system(size: 13.5, weight: .semibold))
            Text(t("ui_calib_far_desc"))
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if phase == .farPrep {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: max(0, min(1, (3.0 - countdownRemaining) / 3.0)))
                        .tint(.orange)
                    Text(String(format: t("ui_calib_far_prep_countdown"), Int(ceil(countdownRemaining))))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundColor(.orange)
                }
                .padding(.top, 4)
            } else if phase == .farSampling {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: samplingProgress)
                    if extendedSampling { Text(t("ui_calib_extend")).font(.caption).foregroundColor(.secondary) }
                    HStack {
                        Text(String(format: t("ui_calib_sampling_progress"), Int(ceil(countdownRemaining)), farSamples.count))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundColor(.secondary)
                        Spacer()
                        if let med = DistanceCalibrationCalculator.median(of: farSamples) {
                            Text("\(t("ui_calib_median_label")): \(med) dBm")
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundColor(.orange)
                        }
                    }
                }
                .padding(.top, 4)
            } else {
                Spacer(minLength: 4)
                Button(action: { startFarPrepAndSampling() }) {
                    Label(t("ui_calib_start_far"), systemImage: "figure.walk")
                }
                .buttonStyle(.borderedProminent)
                .disabled(activeDevice == nil)
            }
        }
    }

    private var resultStepView: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let rec = recommendation {
                // Quality banner
                let qualityInfo: (symbol: String, color: Color, text: String) = {
                    switch rec.quality {
                    case .good:
                        return ("checkmark.seal.fill", .green, t("ui_calib_quality_good"))
                    case .noisy:
                        return ("exclamationmark.triangle.fill", .orange, t("ui_calib_quality_noisy"))
                    case .smallGap:
                        return ("exclamationmark.circle.fill", .orange, t("ui_calib_quality_small_gap"))
                    }
                }()
                HStack(spacing: 7) {
                    Image(systemName: qualityInfo.symbol)
                        .foregroundColor(qualityInfo.color)
                    Text(qualityInfo.text)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(qualityInfo.color.opacity(0.11)))

                // Measured vs Recommended metrics
                HStack(spacing: 8) {
                    metricTile(title: t("ui_calib_near_median"), value: "\(rec.nearMedian) dBm", sub: "±\(rec.nearJitter)", color: .green)
                    metricTile(title: t("ui_calib_far_median"), value: "\(rec.farMedian) dBm", sub: "±\(rec.farJitter)", color: .orange)
                }

                HStack(spacing: 8) {
                    metricTile(title: t("unlock_rssi"), value: "\(rec.recommendedUnlockRSSI) dBm", sub: t("ui_calib_recommended"), color: .accentColor)
                    metricTile(title: t("lock_rssi"), value: "\(rec.recommendedLockRSSI) dBm", sub: t("ui_calib_recommended"), color: .accentColor)
                    metricTile(title: t("lock_delay"), value: "\(rec.recommendedAwayDelay)s", sub: t("ui_calib_recommended"), color: .accentColor)
                }

                // Apply target selector (Global or Wi-Fi Profile)
                HStack(spacing: 8) {
                    Text(t("ui_calib_apply_target"))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                    Picker("", selection: $selectedProfileID) {
                        Text(t("ui_calib_target_global")).tag(UUID?.none)
                        ForEach(store.wifiProfiles) { profile in
                            Text("\(t("ui_profiles_row_title")): \(profile.name)").tag(Optional(profile.id))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: AppPickerWidth.standard)
                    Spacer()
                    Button(appliedSuccess ? t("ui_calib_applied_ok") : t("ui_calib_apply_btn")) {
                        store.applyDistanceCalibration(rec, targetProfileID: selectedProfileID)
                        appliedSuccess = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                }
                .padding(.top, 2)

                if store.monitoredDevices.count > 1,
                   let dev = activeDevice,
                   store.unlockRSSI < 0,
                   store.lockRSSI < 0 {
                    let recOffset = DistanceCalibrationCalculator.recommendedDeviceOffset(
                        nearMedian: rec.nearMedian,
                        farMedian: rec.farMedian,
                        currentOffset: dev.rssiOffset,
                        globalUnlockRSSI: store.unlockRSSI,
                        globalLockRSSI: store.lockRSSI
                    )
                    let offsetText = recOffset >= 0 ? "+\(recOffset)" : "\(recOffset)"
                    HStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Text(String(format: t("ui_calib_device_offset_hint"), dev.title, offsetText))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 6)
                        Button(appliedOffsetSuccess ? t("ui_calib_applied_ok") : t("ui_calib_apply_offset_btn")) {
                            store.setDeviceRSSIOffset(recOffset, for: dev.id)
                            appliedOffsetSuccess = true
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.045)))
                }
            } else {
                Text(t("ui_calib_insufficient_samples"))
                    .font(.system(size: 12))
                    .foregroundColor(.orange)
            }
        }
    }

    private func metricTile(title: String, value: String, sub: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .bold).monospacedDigit())
                .foregroundColor(color)
            Text(sub)
                .font(.system(size: 10).monospacedDigit())
                .foregroundColor(.secondary.opacity(0.85))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.045)))
    }

    private var samplingProgress: Double {
        let duration = extendedSampling ? 20.0 : 5.0
        return max(0, min(1, (duration - countdownRemaining) / duration))
    }

    private func startNearSampling() {
        guard let app = store.appDelegate, let id = activeDevice?.id else { return }
        resetWizard()
        selectedDeviceID = id
        calibrationScope = app.learningScope(for: id)
        calibrationStart = app.replayStart
        learningGeneration = app.signalLearning.generation
        beginSampling(near: true)
    }

    private func startFarPrepAndSampling() {
        stopTimer()
        farSamples = []
        appliedSuccess = false
        phase = .farPrep
        countdownRemaining = 3.0
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in
            countdownRemaining = max(0, countdownRemaining - 0.5)
            if countdownRemaining <= 0.01 {
                stopTimer()
                NSSound.beep()
                beginSampling(near: false)
            }
        }
        sampleTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func beginSampling(near: Bool) {
        stopTimer()
        guard let scope = calibrationScope else { return }
        phase = near ? .nearSampling : .farSampling
        extendedSampling = false
        countdownRemaining = 5
        let start = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in
            guard let app = store.appDelegate, app.ble.isMonitoring(uuid: scope.device),
                  app.replayStart == calibrationStart, app.learningScope(for: scope.device) == scope else {
                resetWizard()
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            // Re-read the actual observations since this step began. A timer tick
            // never turns the previous BLE advertisement into another sample.
            let points = app.rssiHistory.samples(for: scope.device, now: now, windowSeconds: 21)
            let readings = CalibrationWindow.readings(from: points, start: start, now: now)
            if near { nearSamples = readings } else { farSamples = readings }
            let elapsed = now - start
            if elapsed >= 5 && readings.count < CalibrationWindow.minimumSamples { extendedSampling = true }
            countdownRemaining = max(0, (extendedSampling ? 20 : 5) - elapsed)
            guard elapsed >= 5 && (readings.count >= CalibrationWindow.minimumSamples || elapsed >= 20) else { return }
            stopTimer()
            NSSound.beep()
            guard readings.count >= CalibrationWindow.minimumSamples else {
                recommendation = nil
                phase = .result
                return
            }
            if near {
                phase = .farIdle
                return
            }
            recommendation = DistanceCalibrationCalculator.compute(nearSamples: nearSamples, farSamples: farSamples)
            if let desk = DistanceCalibrationCalculator.median(of: nearSamples),
               let away = DistanceCalibrationCalculator.median(of: farSamples),
               desk - away >= 8, learningGeneration == app.signalLearning.generation {
                app.signalLearning.record(.active, readings: nearSamples, for: scope)
                app.signalLearning.record(.away, readings: farSamples, for: scope)
            }
            phase = .result
        }
        sampleTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func resetWizard() {
        stopTimer()
        nearSamples = []
        farSamples = []
        recommendation = nil
        appliedSuccess = false
        appliedOffsetSuccess = false
        calibrationScope = nil
        extendedSampling = false
        phase = .nearIdle
    }

    private func stopTimer() {
        sampleTimer?.invalidate()
        sampleTimer = nil
    }
}


