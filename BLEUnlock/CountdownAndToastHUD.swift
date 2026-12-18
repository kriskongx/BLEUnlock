import Cocoa
import SwiftUI

private struct PreLockCountdownView: View {
    @ObservedObject var state: PreLockCountdownState
    var onCancel: () -> Void

    private var subtitleText: String {
        let s = state.snoozeSeconds
        if s <= 0 {
            return t("ui_prelock_countdown_subtitle_no_snooze")
        }
        if s >= 60 && s % 60 == 0 {
            let mins = s / 60
            return String(format: t("ui_prelock_countdown_subtitle_mins"), mins)
        }
        return String(format: t("ui_prelock_countdown_subtitle_secs"), s)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.circle.fill")
                .font(.system(size: 20))
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(String(format: t("ui_prelock_countdown_title"), state.remainingSeconds))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                Text(subtitleText)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button(t("cancel")) {
                onCancel()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 326)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.75)
                .allowsHitTesting(false)
        )
    }
}

private struct StatusToastView: View {
    let symbol: String
    let isGreen: Bool
    let title: String
    let subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundColor(isGreen ? .green : .accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let subtitle = subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(width: 280)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder((isGreen ? Color.green : Color.accentColor).opacity(0.32), lineWidth: 0.75)
                .allowsHitTesting(false)
        )
    }
}


extension ModernUIController {
    func showPreLockCountdown(seconds: Int, onCancel: @escaping () -> Void, onComplete: @escaping () -> Void) {
        dismissPreLockCountdown()
        countdownState.remainingSeconds = max(1, seconds)
        countdownState.snoozeSeconds = appDelegate?.preLockSnoozeSeconds() ?? 60
        countdownCancelHandler = onCancel
        countdownInitialMouse = NSEvent.mouseLocation
        countdownStartedAt = ProcessInfo.processInfo.systemUptime

        let cornerRadius: CGFloat = 14
        let panel = FloatingPopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: 310, height: 58),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let effectView = NSVisualEffectView()
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.maskImage = Self.roundedMaskImage(cornerRadius: cornerRadius)

        let hudView = PreLockCountdownView(state: countdownState) { [weak self] in
            self?.cancelPreLockCountdown()
        }
        let hostingController = NSHostingController(rootView: hudView)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: effectView.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
        ])
        panel.contentView = effectView

        hostingController.view.layoutSubtreeIfNeeded()
        let fit = hostingController.view.fittingSize
        let width: CGFloat = 326
        let height = max(54, ceil(fit.height))
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let vf = screen?.visibleFrame {
            let x = round(vf.midX - width / 2)
            let y = round(vf.midY - height / 2)
            panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        } else {
            panel.setContentSize(NSSize(width: width, height: height))
            panel.center()
        }
        panel.invalidateShadow()
        panel.orderFrontRegardless()
        self.countdownPanel = panel

        // Cancel immediately on any mouse movement (>8pt), scroll, click, or keypress —
        // covering both other apps (global monitor), BLEUnlock's own windows (local monitor),
        // and permission-free mouse/HID polling every 100ms.
        let handleInputEvent: (NSEvent) -> Void = { [weak self] event in
            guard let self = self else { return }
            if event.type == .mouseMoved {
                let loc = NSEvent.mouseLocation
                let dist = hypot(loc.x - self.countdownInitialMouse.x, loc.y - self.countdownInitialMouse.y)
                guard dist >= 8 else { return }
            }
            DispatchQueue.main.async {
                self.cancelPreLockCountdown()
            }
        }
        countdownInputMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown],
            handler: handleInputEvent
        )
        countdownLocalInputMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]
        ) { event in
            handleInputEvent(event)
            return event
        }

        let pollTimer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, self.countdownPanel != nil else { return }
            let loc = NSEvent.mouseLocation
            let dist = hypot(loc.x - self.countdownInitialMouse.x, loc.y - self.countdownInitialMouse.y)
            if dist >= 8 {
                self.cancelPreLockCountdown()
                return
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - self.countdownStartedAt
            if elapsed >= 0.15 {
                let anyInputType = CGEventType(rawValue: ~0) ?? .null
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInputType)
                if idle < elapsed - 0.05 {
                    self.cancelPreLockCountdown()
                }
            }
        }
        self.countdownActivityPollTimer = pollTimer
        RunLoop.main.add(pollTimer, forMode: .common)

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.countdownState.remainingSeconds <= 1 {
                self.dismissPreLockCountdown()
                onComplete()
            } else {
                self.countdownState.remainingSeconds -= 1
            }
        }
        self.countdownTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func cancelPreLockCountdown() {
        let handler = countdownCancelHandler
        dismissPreLockCountdown()
        handler?()
    }

    func dismissPreLockCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdownActivityPollTimer?.invalidate()
        countdownActivityPollTimer = nil
        if let monitor = countdownInputMonitor {
            NSEvent.removeMonitor(monitor)
            countdownInputMonitor = nil
        }
        if let localMonitor = countdownLocalInputMonitor {
            NSEvent.removeMonitor(localMonitor)
            countdownLocalInputMonitor = nil
        }
        countdownCancelHandler = nil
        if let panel = countdownPanel {
            panel.orderOut(nil)
            countdownPanel = nil
        }
    }

    func showStatusToast(symbol: String, isGreen: Bool, title: String, subtitle: String?, duration: TimeInterval = 1.8) {
        dismissStatusToast()

        let cornerRadius: CGFloat = 14
        let panel = FloatingPopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 56),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let effectView = NSVisualEffectView()
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.maskImage = Self.roundedMaskImage(cornerRadius: cornerRadius)

        let toastView = StatusToastView(symbol: symbol, isGreen: isGreen, title: title, subtitle: subtitle)
        let hostingController = NSHostingController(rootView: toastView)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: effectView.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
        ])
        panel.contentView = effectView

        hostingController.view.layoutSubtreeIfNeeded()
        let fit = hostingController.view.fittingSize
        let width: CGFloat = 280
        let height = max(54, ceil(fit.height))
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let vf = screen?.visibleFrame {
            let x = round(vf.midX - width / 2)
            let y = round(vf.midY - height / 2)
            panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        } else {
            panel.setContentSize(NSSize(width: width, height: height))
            panel.center()
        }

        panel.alphaValue = 0
        panel.invalidateShadow()
        panel.orderFrontRegardless()
        self.toastPanel = panel

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 1
        }

        let work = DispatchWorkItem { [weak self, weak panel] in
            guard let self = self, let panel = panel, self.toastPanel === panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self, weak panel] in
                guard let self = self, let panel = panel, self.toastPanel === panel else { return }
                panel.orderOut(nil)
                self.toastPanel = nil
            })
        }
        toastDismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func dismissStatusToast() {
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        if let panel = toastPanel {
            panel.orderOut(nil)
            toastPanel = nil
        }
    }

}
