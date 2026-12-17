import Cocoa

extension AppDelegate {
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

        for app in ManagedMediaApp.allCases where isRunning(app) && !hasAutomationPermission(for: app) {
            guard !automationPermissionPromptedApps.contains(app) else { continue }
            automationPermissionPromptedApps.insert(app)

            let status = automationPermissionStatus(for: app, askUserIfNeeded: true)
            if status == noErr {
                bleDebugLog("Automation permission granted for \(app.displayName)")
            } else {
                bleDebugLog("Automation permission request for \(app.displayName) returned \(status)")
            }
        }
    }

    func pauseScript(for app: ManagedMediaApp) -> String {
        switch app {
        case .music:
            return """
            tell application "Music"
                if player state is playing then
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
        case .spotify:
            return """
            tell application "Spotify"
                if player state is playing then
                    pause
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
                            set tabResult to do JavaScript "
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
                            " in aTab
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
        case .music:
            return """
            tell application "Music"
                if player state is paused then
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
        case .spotify:
            return """
            tell application "Spotify"
                if player state is paused then
                    play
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
                            set tabResult to do JavaScript "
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
                            " in aTab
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
        switch app {
        case .safari:
            return (Int(result.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        default:
            return result == "paused"
        }
    }

    func didResumeMediaApp(_ app: ManagedMediaApp, result: String?) -> Bool {
        guard let result else { return false }
        switch app {
        case .safari:
            return (Int(result.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        default:
            return result == "played"
        }
    }

    func pauseNowPlaying() {
        guard prefs.bool(forKey: "pauseItunes") else { return }

        mediaControlQueue.async {
            self.pausedMediaAppsLock.lock()
            self.pausedMediaApps.removeAll()
            self.pausedMediaAppsLock.unlock()
            for app in ManagedMediaApp.allCases {
                guard self.isRunning(app) else { continue }
                guard self.hasAutomationPermission(for: app) else { continue }
                let result = self.runAppleScript(self.pauseScript(for: app), label: "pause \(app.displayName)")
                if self.didPauseMediaApp(app, result: result) {
                    self.pausedMediaAppsLock.lock()
                    self.pausedMediaApps.insert(app)
                    self.pausedMediaAppsLock.unlock()
                    bleDebugLog("Paused \(app.displayName)")
                }
            }
        }
    }

    func playNowPlaying() {
        guard prefs.bool(forKey: "pauseItunes") else { return }
        mediaControlQueue.asyncAfter(deadline: .now() + 0.5) {
            self.pausedMediaAppsLock.lock()
            let appsToResume = self.pausedMediaApps
            self.pausedMediaApps.removeAll()
            self.pausedMediaAppsLock.unlock()
            guard !appsToResume.isEmpty else { return }

            for app in ManagedMediaApp.allCases where appsToResume.contains(app) && self.isRunning(app) {
                guard self.hasAutomationPermission(for: app) else { continue }
                let result = self.runAppleScript(self.resumeScript(for: app), label: "resume \(app.displayName)")
                if self.didResumeMediaApp(app, result: result) {
                    bleDebugLog("Resumed \(app.displayName)")
                }
            }
        }
    }
}
