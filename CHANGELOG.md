# Changelog

## [1.18.0] - 2026-12-17

### Added

- **In-App DMG Update Installer & Redesigned About Dialog**: Streamlined translucent About window with a clickable version pill for inline update checks, paired with a native SwiftUI updater that downloads release DMGs, verifies SHA-256 checksums, detects `codesign` identity changes (warning when Accessibility or Keychain re-authorization may be needed), installs, and relaunches automatically.
- **Native macOS 13+ AppIntents & Shortcuts Integration**: Expose BLEUnlock actions (lock now, pause/resume auto-lock, toggle passive mode, switch context profile) natively to Apple Shortcuts and Spotlight with bundled `Metadata.appintents`.
- **First-Launch Onboarding Wizard & Popover Status Explainer**: Add a 3-step onboarding wizard (permissions, device selection, unlock mode & calibration) plus a live top status banner in the menu bar popover showing password circuit-breaker recovery, active lock-guard blockers, or recent unlock/lock activity.
- **Adaptive Unlock Fast-Path, Password Circuit Breaker & Clamshell Guard**: Skip waiting for Apple Watch when no monitored Watch is nearby, pause repeated failed password unlock attempts with a one-click manual reset, and skip automatic unlock when the MacBook lid is closed with no external display connected.
- **Expanded Context Profiles, Local/iCloud Folder Sync & Restore Safety**: Trigger context profiles by external display names and AC/battery power state (switching immediately on display or power changes), support automatic backup/restore to iCloud Drive or any local synced folder, and add a **Keep local Bluetooth devices** option in the pre-restore diff preview.
- **RSSI Chart Event Markers, Per-Device Offset Calibration & Redacted Diagnostic Bundles**: Display vertical unlock/lock/cancel/external-unlock event markers on the live RSSI chart, allow applying calibration results directly as a per-device RSSI offset, and export redacted `.zip` diagnostic bundles asynchronously.

### Fixed

- **BLE UUID Rotation & All-Away Signal-Loss Locking**: Synchronize `MonitoredDeviceState.uuid` when a peripheral rotates its Bluetooth UUID, and ensure multi-device "All devices" signal-loss polling reliably locks once every monitored device drops out.
- **UI Copy & Localization Completeness**: Clarify Passive Mode descriptions, fix mismatched localization keys in the onboarding wizard, RSSI chart markers, and popover status banner, and remove internal disk storage paths (`runtime.log`, `IntruderSnapshots`) from user-facing captions.

### Changed

- **macOS 12.0+ Modernization & Full Dead-Code Cleanup**: Raised `MACOSX_DEPLOYMENT_TARGET` to `12.0`, removed all `< macOS 12` compatibility code (`@available(macOS 12.0, *)`, `AboutBox.xib`, `NSUserNotification`, unused `MediaRemote.framework`, legacy `NSMenu` code, and 6 incomplete locales), unified 19 SwiftUI dialog builders through `ModernUIController.presentHostedWindow(...)`, replaced hand-rolled MD5 with `CryptoKit.Insecure.MD5`, and eliminated all unused helper methods.
- **Modularized Architecture**: Extracted 17 focused service and view files (`AppLogger`, `AppShortcutsIntents`, `BLEAdvertisementParser`, `BLEDevice`, `BLEUnlockUIStore`, `BackupCrypto`, `CountdownAndToastHUD`, `DevicePreferencesStore`, `DiagnosticLogView`, `EventNotificationClient`, `LockGuardService`, `MediaPlaybackService`, `MenuBarIconRenderer`, `OnboardingWizardView`, `SystemHardwareDetectors`, `URLSchemeRouter`, `WebDAVClient`).
- **Build, CI & Test Automation**: Publish `.dmg.sha256` alongside GitHub releases, clean `build/` automatically after `./build.sh -i`, run `./build.sh --test` in CI, and expand verification to 284 unit tests plus strict localization auditing (710 English & Simplified Chinese keys: 0 missing, 0 undefined, 0 unreferenced) with zero compiler warnings.

## [1.17.0] - 2026-12-10

### Added

- **Adaptive Proximity Unlock (`Watch → Password`)**: Try macOS Apple Watch Auto Unlock first on approach and automatically fall back to typing the saved Keychain password if still locked after a configurable wait window (`3–8s`), with full backup, Wi-Fi Profile, and Keychain-missing inline guidance support.
- **Drag-and-Drop Reordering Everywhere**: Custom drag-and-drop sorting across all multi-item lists and chip collections, including Custom Scripts, Push Notification Channels, Wi-Fi Profiles, App Lock-Guard Rules, Assertion Process Whitelist, and Trusted/Profile Wi-Fi SSIDs.
- **Multi-Range Live Signal Chart & Freeze Toggle**: Expand RSSI history retention up to 30 minutes (`1m / 5m / 15m / 30m`, default `5m`) with dynamic time-axis ticks, minute/second hover tooltips, per-range CSV export, and a Pause/Freeze button to inspect historical dips without scrolling.
- **Persistent Rolling Runtime Logs**: Asynchronously persist diagnostic logs to `~/Library/Application Support/BLEUnlock/runtime.log` (1 MB rolling rotation, 400-line reload on launch) with a one-click **Reveal Log File** button in the Diagnostics window.
- **Keychain Silent Access Health & Assertion App Picker**: Monitor silent Keychain readability directly in the Permissions card (with desktop one-click authorization and non-blocking lock-screen reads), add active display-assertion / running-app / `.app` picker menu to the Assertion Process Whitelist, display an active Wi-Fi Profile sync banner in Proximity settings, and export `unlockMode` plus permission/Keychain health flags in `status.json`.

### Fixed

- **Proximity Lock Attribution & Passive-Mode Unlock Responsiveness**: Pinpoint the exact away/lost device via `AutomaticLockSafety.decision`, clarify multi-device "All devices" lock notifications/history, switch median filtering to 3 samples with a 12-second passive sample gap and periodic locked-screen close retries so passive mode unlocks in ~3–4s instead of stalling, and treat fresh desk/hysteresis-zone readings as nearby to prevent false intruder alerts on manual unlock.
- **macOS 14/15 Lock-Screen Wake & True-Unlock Confirmation**: Replace `Escape` wake input with non-cancelling `Right Arrow`, pace password keystrokes per character with mid-sequence unlock checks, and defer `unlocked` activity/scripts/notifications until macOS confirms `com.apple.screenIsUnlocked`.
- **Active Wi-Fi Profile Sync & Keychain Prompt Reduction**: Auto-sync threshold/delay edits from the main Settings UI into the active Wi-Fi Profile, cache WebDAV and backup passphrases per session, and prioritize official Apple signing certificates (`Developer ID Application` / `Apple Development`) in `build.sh` so Accessibility and Keychain ACLs persist across local rebuilds.

### Changed

- Extracted `UnlockAndKeychainService.swift` from `AppDelegate.swift` and `SettingsDialogsUI.swift` from `SettingsUI.swift` for cleaner modularization.
- Removed the duplicate Check for Updates button from General settings (consolidated in the About dialog), synchronized 100% English / Simplified Chinese localizations (659 keys), and expanded unit tests to 233 checks with zero warnings.

## [1.16.0] - 2026-12-08

### Added

- **Interactive Distance Calibration Wizard**: Guided 2-step near and away RSSI sampling that computes optimal unlock/lock thresholds (with hysteresis) and recommended away delay, applying globally or to a Wi-Fi Profile.
- **Wi-Fi Context Profiles**: Auto-switch unlock/lock RSSI thresholds, away delay, unlock mode, pause policy, and smart intruder guards by Wi-Fi SSID, with manual override and base-profile restoration.
- **App Lock-Guard Whitelist & Active Call Guard**: Defer automatic locking while chosen apps are frontmost or running, or while microphone/camera calls are active, alongside presentation/fullscreen assertion whitelisting and active schedules.
- **Anti-Tamper & Security Alerts**: Optional silent webcam snapshot on non-Bluetooth unlocks (with local retention and direct photo delivery to Telegram, WeCom, and ntfy) plus away power-unplug alerts when AC power is disconnected while locked and away.
- **Multi-Script Automation & 8-Channel Event Push**: Manage multiple scripts with login-shell support, timeout/force-stop/rerun, cooldowns, custom environment variables, failure notifications, and persisted logs; push events to Bark, Telegram, Feishu, DingTalk (HMAC-SHA256 signing), WeCom, PushDeer, ntfy, and custom Webhooks with 30-minute quiet hours, custom templates, and delivery history/retry.
- **WebDAV Cloud Backup & Encryption**: Support auto-backup (20s debounce), remote version snapshots, PBKDF2 + AES-256-CBC + HMAC-SHA256 passphrase encryption, pre-restore diff preview, and OpenList/AList HTTP 500 cache recovery, plus JSON export/import and factory reset.
- **Live 60s RSSI Chart & Activity Insights**: Multi-device 60-second RSSI trend chart with CSV export, standalone Activity History window with search/filters and a 7-day usage insights dashboard.
- **External Ecosystem Integration**: Expanded `bleunlock://` URL scheme actions with an in-app command guide, plus live read-only `status.json` (v2) export for Raycast, SketchyBar, and Shortcuts.

### Changed

- Modularized `AppDelegate` and `ModernUI` into dedicated service and SwiftUI view files for maintainability and lower idle UI refresh overhead.
- Replaced string equality update checks with semantic version comparison (`SemVerComparator`) and main-thread callbacks.
- Unified Wi-Fi SSID selectors, aligned Unlock/Lock Logic segmented controls (`Any` / `All`), refined General & Proximity settings cards, and achieved 100% English / Simplified Chinese localization parity (639 keys).
- Added Hardened Runtime camera entitlement and expanded automated test coverage to 201 checks with zero compiler warnings.

## [1.15.0] - 2026-12-06

Based on the upstream [Skyearn/BLEUnlock v1.14.6 release].

### Added

- SwiftUI menu bar popover, settings window, activity log, and diagnostics.
- Global shortcuts to open the device list or settings, or to pause automatic locking.
- Per-device aliases and Bluetooth signal strength (RSSI) calibration.
- Automatic lock controls for temporary pauses, trusted Wi-Fi networks, presentations, and full-screen video. A pending lock can be cancelled during the countdown.
- Settings for configuring custom scripts to run when the Mac locks or unlocks.
- Local `build.sh` script for building, signing, installing, and packaging the app as a DMG, plus feature tests for device names, shortcuts, and signal calibration.

### Changed

- Improved Bluetooth device name resolution and Apple model recognition, with fewer mismatches between devices that share a name.
- In-app update checks and release links now point to `kriskongx/BLEUnlock`.
- Local version detection ignores Git tags that do not represent versions.

[1.18.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.18.0
[1.17.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.17.0
[1.16.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.16.0
[1.15.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.15.0
[Skyearn/BLEUnlock v1.14.6 release]: https://github.com/Skyearn/BLEUnlock/releases/tag/v1.14.6
