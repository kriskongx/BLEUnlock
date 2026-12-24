import Cocoa

extension AppDelegate {
    func enabledMediaApps() -> Set<ManagedMediaApp> {
        if let cached = enabledMediaAppsCache { return cached }
        if let rawList = prefs.stringArray(forKey: enabledMediaAppsKey) {
            let parsed = Set(rawList.compactMap { ManagedMediaApp(rawValue: $0) })
            enabledMediaAppsCache = parsed
            return parsed
        }
        enabledMediaAppsCache = ManagedMediaApp.defaultEnabled
        return ManagedMediaApp.defaultEnabled
    }

    func setEnabledMediaApps(_ apps: Set<ManagedMediaApp>) {
        enabledMediaAppsCache = apps
        let rawList = ManagedMediaApp.allCases.filter { apps.contains($0) }.map(\.rawValue)
        prefs.set(rawList, forKey: enabledMediaAppsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setMediaAppEnabled(_ app: ManagedMediaApp, enabled: Bool) {
        var current = enabledMediaApps()
        if enabled {
            current.insert(app)
        } else {
            current.remove(app)
        }
        setEnabledMediaApps(current)
        if enabled && prefs.bool(forKey: "pauseItunes") && isRunning(app) && !hasAutomationPermission(for: app) {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                _ = self?.automationPermissionStatus(for: app, askUserIfNeeded: true)
            }
        }
    }

    func isMediaAppInstalled(_ app: ManagedMediaApp) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) != nil
    }

    func isRunning(_ app: ManagedMediaApp) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier).isEmpty
    }

    @discardableResult
    func runAppleScript(_ source: String, label: String) -> String? {
        guard let script = NSAppleScript(source: source) else {
            bleDebugLog("AppleScript compile failed for \(label)")
            return nil
        }

        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            bleDebugLog("AppleScript \(label) failed: \(error)")
            return nil
        }

        if let stringValue = result.stringValue {
            return stringValue
        }
        if result.descriptorType == typeSInt32 {
            return String(result.int32Value)
        }
        return nil
    }

    func automationPermissionStatus(for app: ManagedMediaApp, askUserIfNeeded: Bool) -> OSStatus {
        BLEUnlockDeterminePermissionToAutomateBundleID(app.bundleIdentifier as CFString, askUserIfNeeded)
    }

    func hasAutomationPermission(for app: ManagedMediaApp) -> Bool {
        let status = automationPermissionStatus(for: app, askUserIfNeeded: false)
        if status == noErr {
            return true
        }

        if status == OSStatus(procNotFound) {
            return false
        }

        let consentRequired = OSStatus(errAEEventWouldRequireUserConsent)
        let eventNotPermitted = OSStatus(errAEEventNotPermitted)
        let targetNotPermitted = OSStatus(errAETargetAddressNotPermitted)
        if status == consentRequired || status == eventNotPermitted || status == targetNotPermitted {
            return false
        }

        bleDebugLog("Automation permission check for \(app.displayName) returned \(status)")
        return false
    }

    func requestAutomationPermissionsIfNeeded() {
        guard prefs.bool(forKey: "pauseItunes") else { return }
        let enabled = enabledMediaApps()
        let appsToPrompt = ManagedMediaApp.allCases.filter { app in
            enabled.contains(app) && isRunning(app) && !automationPermissionPromptedApps.contains(app)
        }
        guard !appsToPrompt.isEmpty else { return }
        for app in appsToPrompt {
            automationPermissionPromptedApps.insert(app)
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            for app in appsToPrompt where !self.hasAutomationPermission(for: app) {
                let status = self.automationPermissionStatus(for: app, askUserIfNeeded: true)
                if status == noErr {
                    bleDebugLog("Automation permission granted for \(app.displayName)")
                } else {
                    bleDebugLog("Automation permission request for \(app.displayName) returned \(status)")
                }
            }
        }
    }

    private func browserPauseJavaScript() -> String {
        """
        (() => {
            let paused = 0;
            for (const media of document.querySelectorAll('video, audio')) {
                if (!media.paused) {
                    media.dataset.bleunlockPaused = '1';
                    media.pause();
                    paused += 1;
                }
            }
            return String(paused);
        })();
        """
    }

    private func browserResumeJavaScript() -> String {
        """
        (() => {
            let resumed = 0;
            for (const media of document.querySelectorAll('video, audio')) {
                if (media.dataset.bleunlockPaused === '1') {
                    delete media.dataset.bleunlockPaused;
                    media.play();
                    resumed += 1;
                }
            }
            return String(resumed);
        })();
        """
    }

    func pauseScript(for app: ManagedMediaApp) -> String {
        switch app {
        case .music, .tv, .spotify:
            let appName = app.appleScriptApplicationName
            return """
            tell application "\(appName)"
                if player state is playing then
                    pause
                    return "paused"
                end if
                return "noop"
            end tell
            """
        case .vlc:
            return """
            tell application "VLC"
                if playing then
                    pause
                    return "paused"
                end if
                return "noop"
            end tell
            """
        case .quickTimePlayer:
            return """
            tell application "QuickTime Player"
                set didPause to false
                repeat with aDocument in documents
                    try
                        if playing of aDocument then
                            pause aDocument
                            set didPause to true
                        end if
                    end try
                end repeat
                if didPause then
                    return "paused"
                end if
                return "noop"
            end tell
            """
        case .safari:
            return """
            tell application "Safari"
                set pausedCount to 0
                repeat with aWindow in windows
                    repeat with aTab in tabs of aWindow
                        try
                            set tabResult to do JavaScript "\(browserPauseJavaScript())" in aTab
                            set pausedCount to pausedCount + (tabResult as integer)
                        end try
                    end repeat
                end repeat
                return pausedCount as string
            end tell
            """
        case .chrome, .arc, .edge, .brave:
            let appName = app.appleScriptApplicationName
            return """
            tell application "\(appName)"
                set pausedCount to 0
                repeat with aWindow in windows
                    repeat with aTab in tabs of aWindow
                        try
                            set tabResult to execute aTab javascript "\(browserPauseJavaScript())"
                            set pausedCount to pausedCount + (tabResult as integer)
                        end try
                    end repeat
                end repeat
                return pausedCount as string
            end tell
            """
        }
    }

    func resumeScript(for app: ManagedMediaApp) -> String {
        switch app {
        case .music, .tv, .spotify:
            let appName = app.appleScriptApplicationName
            return """
            tell application "\(appName)"
                if player state is paused then
                    play
                    return "played"
                end if
                return "noop"
            end tell
            """
        case .vlc:
            return """
            tell application "VLC"
                if not playing then
                    play
                    return "played"
                end if
                return "noop"
            end tell
            """
        case .quickTimePlayer:
            return """
            tell application "QuickTime Player"
                set didPlay to false
                repeat with aDocument in documents
                    try
                        if not playing of aDocument then
                            play aDocument
                            set didPlay to true
                        end if
                    end try
                end repeat
                if didPlay then
                    return "played"
                end if
                return "noop"
            end tell
            """
        case .safari:
            return """
            tell application "Safari"
                set resumedCount to 0
                repeat with aWindow in windows
                    repeat with aTab in tabs of aWindow
                        try
                            set tabResult to do JavaScript "\(browserResumeJavaScript())" in aTab
                            set resumedCount to resumedCount + (tabResult as integer)
                        end try
                    end repeat
                end repeat
                return resumedCount as string
            end tell
            """
        case .chrome, .arc, .edge, .brave:
            let appName = app.appleScriptApplicationName
            return """
            tell application "\(appName)"
                set resumedCount to 0
                repeat with aWindow in windows
                    repeat with aTab in tabs of aWindow
                        try
                            set tabResult to execute aTab javascript "\(browserResumeJavaScript())"
                            set resumedCount to resumedCount + (tabResult as integer)
                        end try
                    end repeat
                end repeat
                return resumedCount as string
            end tell
            """
        }
    }

    func didPauseMediaApp(_ app: ManagedMediaApp, result: String?) -> Bool {
        guard let result else { return false }
        if app.requiresBrowserJavaScriptSetting {
            return (Int(result.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        }
        return result == "paused"
    }

    func didResumeMediaApp(_ app: ManagedMediaApp, result: String?) -> Bool {
        guard let result else { return false }
        if app.requiresBrowserJavaScriptSetting {
            return (Int(result.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        }
        return result == "played"
    }

    func cancelPendingMediaResume() {
        mediaResumeWorkItem?.cancel()
        mediaResumeWorkItem = nil
    }

    func pauseNowPlaying() {
        cancelPendingMediaResume()
        guard prefs.bool(forKey: "pauseItunes") else { return }
        let enabled = enabledMediaApps()
        guard !enabled.isEmpty else { return }
        let briefID = returnBriefs.active?.id

        mediaControlQueue.async {
            self.pausedMediaAppsLock.lock()
            self.pausedMediaApps.removeAll()
            self.pausedMediaAppsLock.unlock()
            for app in ManagedMediaApp.allCases where enabled.contains(app) {
                guard self.isRunning(app) else { continue }
                guard self.hasAutomationPermission(for: app) else { continue }
                let result = self.runAppleScript(self.pauseScript(for: app), label: "pause \(app.displayName)")
                if self.didPauseMediaApp(app, result: result) {
                    self.pausedMediaAppsLock.lock()
                    self.pausedMediaApps.insert(app)
                    self.pausedMediaAppsLock.unlock()
                    if let briefID {
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.returnBriefs.active?.id == briefID else { return }
                            self.recordBriefEvent(.mediaPaused)
                        }
                    }
                    bleDebugLog("Paused \(app.displayName)")
                }
            }
        }
    }

    func playNowPlaying() {
        cancelPendingMediaResume()
        guard prefs.bool(forKey: "pauseItunes") else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            // Never resume playback if the Mac re-locked during the 0.5s delay.
            guard !self.isScreenLocked() else { return }
            self.pausedMediaAppsLock.lock()
            let appsToResume = self.pausedMediaApps
            self.pausedMediaApps.removeAll()
            self.pausedMediaAppsLock.unlock()
            guard !appsToResume.isEmpty else { return }

            for app in ManagedMediaApp.allCases where appsToResume.contains(app) && self.isRunning(app) {
                guard !self.isScreenLocked() else { return }
                guard self.hasAutomationPermission(for: app) else { continue }
                let result = self.runAppleScript(self.resumeScript(for: app), label: "resume \(app.displayName)")
                if self.didResumeMediaApp(app, result: result) {
                    bleDebugLog("Resumed \(app.displayName)")
                }
            }
        }
        mediaResumeWorkItem = work
        mediaControlQueue.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}
