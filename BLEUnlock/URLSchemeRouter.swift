import Cocoa

extension AppDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleExternalURL(url)
        }
    }

    func handleExternalURL(_ url: URL) {
        guard let action = BLEUnlockURLAction.parse(url) else {
            AppLogger.shared.log(.system, "忽略未知 URL 指令：\(url.absoluteString)")
            return
        }
        AppLogger.shared.log(.system, "收到外部 URL 指令：\(url.absoluteString)")
        switch action {
        case .lock:
            lockNow()
        case .pause(let minutes):
            if let mins = minutes {
                pauseAutoLock(duration: mins > 0 ? TimeInterval(mins * 60) : nil)
                let subtitle = mins > 0
                    ? String(format: t("ui_pause_remaining_mins"), mins)
                    : t("ui_pause_indefinite_short")
                modernUI?.showStatusToast(
                    symbol: "pause.circle.fill",
                    isGreen: false,
                    title: t("ui_pause_banner_title"),
                    subtitle: subtitle
                )
            } else {
                let preset = defaultPausePreset()
                pauseAutoLock(duration: preset.durationSeconds)
            }
        case .resume:
            if autoLockPaused {
                resumeAutoLock()
                modernUI?.showStatusToast(
                    symbol: "play.circle.fill",
                    isGreen: true,
                    title: t("ui_toast_autolock_resumed_title"),
                    subtitle: t("ui_toast_autolock_resumed_subtitle")
                )
            }
        case .togglePause:
            togglePauseAutoLock(showHUD: true)
        case .openLogs:
            modernUI?.openDiagnosticLogs()
        case .openSettings:
            modernUI?.openSettings(tab: .proximity)
        case .togglePopover:
            modernUI?.togglePopover(relativeTo: statusItem.button, triggeredByHotKey: true)
        case .runScript(let name):
            let matched = customScripts().first {
                $0.displayName.caseInsensitiveCompare(name) == .orderedSame
                    || $0.path.caseInsensitiveCompare(name) == .orderedSame
            }
            if let item = matched {
                _ = testCustomScript(at: item.path, id: item.id)
                modernUI?.showStatusToast(
                    symbol: "terminal.fill",
                    isGreen: true,
                    title: t("ui_url_script_triggered"),
                    subtitle: item.displayName
                )
            } else {
                AppLogger.shared.log(.system, "URL 指令未找到匹配脚本：\(name)")
            }
        case .passive(let enabled):
            let target = enabled ?? !prefs.bool(forKey: "passiveMode")
            setPassiveModeValue(target)
            modernUI?.showStatusToast(
                symbol: target ? "eye.fill" : "lock.shield.fill",
                isGreen: !target,
                title: target ? t("ui_toast_passive_on_title") : t("ui_toast_passive_off_title"),
                subtitle: target ? t("ui_toast_passive_on_subtitle") : t("ui_toast_passive_off_subtitle")
            )
        case .webdavBackup:
            let cfg = webDAVConfig()
            guard !cfg.serverURL.isEmpty else { return }
            uploadBackupToWebDAV(config: cfg, passwordInput: "", passphraseInput: "") { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success:
                    self.modernUI?.showStatusToast(
                        symbol: "icloud.and.arrow.up.fill",
                        isGreen: true,
                        title: t("ui_webdav_upload_ok"),
                        subtitle: cfg.normalizedFileName
                    )
                case .failure(let err):
                    self.modernUI?.showStatusToast(
                        symbol: "exclamationmark.icloud.fill",
                        isGreen: false,
                        title: t("ui_webdav_upload_failed"),
                        subtitle: err.localizedDescription
                    )
                }
            }
        case .profile(let name):
            activateManualWiFiProfile(name: name)
        case .openScripts:
            modernUI?.openCustomScriptsDialog()
        case .openNotifications:
            modernUI?.openEventNotificationsDialog()
        case .openActivityHistory:
            modernUI?.openActivityHistoryDialog()
        case .openCalibration:
            modernUI?.openCalibrationWizardDialog()
        case .exportStatus:
            exportExternalStatusIfNeeded(force: true)
            if let url = externalStatusFileURL(),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            modernUI?.showStatusToast(
                symbol: "doc.text.fill",
                isGreen: true,
                title: t("ui_status_exported_toast"),
                subtitle: "status.json"
            )
        }
    }
}
