import Cocoa

extension AppDelegate {
    // MARK: - Enhanced Menu Bar Status Icon & Signal Visualization

    func menuBarDisplayStyle() -> MenuBarDisplayStyle {
        if let raw = prefs.string(forKey: menuBarDisplayStyleKey),
           let style = MenuBarDisplayStyle(rawValue: raw) {
            return style
        }
        if prefs.bool(forKey: showRSSIInMenuBarKey) {
            return .iconAndBars
        }
        return .iconOnly
    }

    func setMenuBarDisplayStyle(_ style: MenuBarDisplayStyle) {
        prefs.set(style.rawValue, forKey: menuBarDisplayStyleKey)
        prefs.set(style != .iconOnly, forKey: showRSSIInMenuBarKey)
        updateStatusBarAppearance()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    private func baseStatusBarIcon(missingPerm: Bool) -> NSImage? {
        if autoLockPaused {
            if let img = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: "BLEUnlock Paused") {
                img.isTemplate = true
                return img
            }
            return NSImage(named: "StatusBarDisconnected")
        }
        if missingPerm,
           let img = NSImage(systemSymbolName: "lock.trianglebadge.exclamationmark", accessibilityDescription: "BLEUnlock Missing Permission") {
            img.isTemplate = true
            return img
        }
        return NSImage(named: connected ? "StatusBarConnected" : "StatusBarDisconnected")
    }

    private func compositeIconWithSignalBars(baseIcon: NSImage, rssi: Int) -> NSImage {
        let activeBars: Int
        if rssi >= -55 { activeBars = 3 }
        else if rssi >= -72 { activeBars = 2 }
        else { activeBars = 1 }

        let iconSize = baseIcon.size.width > 0 ? baseIcon.size : NSSize(width: 16, height: 16)
        let gap: CGFloat = 3
        let barWidth: CGFloat = 2.2
        let barSpacing: CGFloat = 1.6
        let barsWidth = barWidth * 3 + barSpacing * 2
        let totalWidth = ceil(iconSize.width + gap + barsWidth)
        let totalHeight: CGFloat = max(18, iconSize.height)

        let image = NSImage(size: NSSize(width: totalWidth, height: totalHeight), flipped: false) { _ in
            let iconY = round((totalHeight - iconSize.height) / 2)
            baseIcon.draw(
                in: NSRect(x: 0, y: iconY, width: iconSize.width, height: iconSize.height),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
            let startX = iconSize.width + gap
            let baseY: CGFloat = 3.5
            let heights: [CGFloat] = [4.5, 7.5, 11.0]
            for i in 0..<3 {
                let x = startX + CGFloat(i) * (barWidth + barSpacing)
                let rect = NSRect(x: x, y: baseY, width: barWidth, height: heights[i])
                let path = NSBezierPath(roundedRect: rect, xRadius: 0.9, yRadius: 0.9)
                let alpha: CGFloat = (i < activeBars) ? 1.0 : 0.28
                NSColor.black.withAlphaComponent(alpha).setFill()
                path.fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func compositeIconWithStackedRSSI(baseIcon: NSImage, rssi: Int) -> NSImage {
        let iconSize = baseIcon.size.width > 0 ? baseIcon.size : NSSize(width: 16, height: 16)
        let topStr = "\(rssi)" as NSString
        let botStr = "dBm" as NSString
        let topAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        let botAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 6.5, weight: .medium),
            .foregroundColor: NSColor.black.withAlphaComponent(0.72)
        ]
        let topSize = topStr.size(withAttributes: topAttrs)
        let botSize = botStr.size(withAttributes: botAttrs)
        let textWidth = ceil(max(topSize.width, botSize.width))
        let gap: CGFloat = 2.5
        let totalWidth = ceil(iconSize.width + gap + textWidth)
        let totalHeight: CGFloat = 18

        let image = NSImage(size: NSSize(width: totalWidth, height: totalHeight), flipped: false) { _ in
            let iconY = round((totalHeight - iconSize.height) / 2)
            baseIcon.draw(
                in: NSRect(x: 0, y: iconY, width: iconSize.width, height: iconSize.height),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
            let textX = iconSize.width + gap
            topStr.draw(at: NSPoint(x: textX + (textWidth - topSize.width) / 2, y: 7.5), withAttributes: topAttrs)
            botStr.draw(at: NSPoint(x: textX + (textWidth - botSize.width) / 2, y: 1.0), withAttributes: botAttrs)
            return true
        }
        image.isTemplate = true
        return image
    }

    func updateStatusBarAppearance() {
        guard let button = statusItem.button else { return }
        let missingPerm = !ble.isBluetoothAuthorized || (requiresAccessibilityPermission() && !checkAccessibility(showPrompt: false))
        let baseIcon = baseStatusBarIcon(missingPerm: missingPerm)
        let style = menuBarDisplayStyle()

        button.alphaValue = autoLockPaused ? 0.72 : 1.0
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")

        if autoLockPaused {
            button.image = baseIcon
            if style != .iconOnly {
                button.imagePosition = .imageLeft
                button.attributedTitle = NSAttributedString(
                    string: " " + t("ui_menubar_paused"),
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                        .baselineOffset: 0.5
                    ]
                )
            }
            return
        }

        guard let r = lastRSSI, connected, let icon = baseIcon else {
            button.image = baseIcon
            return
        }

        switch style {
        case .iconOnly:
            button.image = icon
        case .iconAndBars:
            button.image = compositeIconWithSignalBars(baseIcon: icon, rssi: r)
        case .compactStacked:
            button.image = compositeIconWithStackedRSSI(baseIcon: icon, rssi: r)
        case .iconAndNumber:
            button.image = icon
            button.imagePosition = .imageLeft
            button.attributedTitle = NSAttributedString(
                string: " \(r) dBm",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
                    .baselineOffset: 0.5
                ]
            )
        }
    }

}
