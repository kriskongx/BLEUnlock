# Changelog

## [1.21.0] - 2026-12-30

### Added

- **Weekly Report & AI Insights Center**: Summarize 7-, 15-, or 30-day away time, unlock/lock activity, security/script health, and top devices with an adaptive daily trend chart; schedule automatic weekly push to selected notification channels (with 48-hour sleep/wake catch-up and one-click test push); and run optional privacy-safe AI insights via universal OpenAI-compatible or Claude (Anthropic) APIs (with provider presets and structured insight cards).
- **Native Email (SMTP) Notification Channel & Styled HTML Reports**: Add a native `URLSessionStreamTask` SMTP client supporting SSL/TLS, STARTTLS, plaintext, `AUTH PLAIN`/`AUTH LOGIN` fallback, one-click QQ / 163 / Gmail / iCloud / Outlook presets, multi-recipients, JPEG intruder photo attachments, and credential-safe backup redaction; send styled `multipart/alternative` HTML + plain-text emails with KPI cards, proportional device bars, trend charts, structured AI cards, and anti-trimming headers.
- **Extra Global Shortcuts & Sync Folder Backup Timestamp**: Add 6 toggleable global shortcut entries (Return Brief, Weekly Report & AI Insights, Live Signal Chart, Distance Calibration Wizard, Context Profiles, and Backup & Sync Center), and display the last backup timestamp on the iCloud Drive / local sync folder card with cached file-modification fallback.

### Changed

- **Timeline Return Brief & Native Provider Menu Icons**: Redesign the Return Brief sidebar into calendar-day groups along a continuous vertical timeline rail with state nodes, and render SF Symbol icons directly inside notification provider menus using native AppKit `NSPopUpButton`.
- **Build Pipeline Noise Filtering & Verification**: Pin `-destination "generic/platform=macOS"` and strip locked-iOS `DTDKRemoteDeviceConnection` stderr noise in `build.sh` while preserving exit codes and real compiler diagnostics, and expand verification to 472 automated tests (81 proximity + 391 feature checks) plus 973 synchronized English & Simplified Chinese localization keys with zero compiler warnings.

### Fixed

- **Weekly Cross-Day Counting, Scrollbar Layout & Email Footer Trimming**: Count overnight departures once on their departure day while splitting duration across local calendar days, add trailing scrollbar clearance in Weekly Report and Return Brief under macOS "Always show scroll bars", and replace collapsed email client `[•••]` footers with clean horizontal dividers and unique message headers.

## [1.20.0] - 2026-12-24

### Added

- **Return Brief & 7-Day Away Timeline**: Show a non-focus-stealing Return Brief card after confirmed unlocks (configurable `0–60 min` absence threshold, `3–30s` auto-dismiss countdown, alerts-only mode, and per-module content switches) paired with a 7-day timeline center featuring overnight day-change dividers, rounded durations, clear midnight-split daily totals, and privacy-first local storage (no device names, paths, or script contents persisted).
- **Local Signal Learning & Historical Replay Simulation**: Simulate candidate unlock/lock RSSI thresholds and lock delays against frozen live RSSI traces and recorded lock-guard states directly from the Signal Chart (with one-click apply and undo), backed by on-device per-device/profile/offset signal learning.
- **Confirmed Screen Lock Pipeline**: Verify macOS session lock confirmation across direct lock and screensaver modes before firing away scripts, notifications, media pause, or audio mute, retrying once after 2 seconds when conditions still hold and surfacing unconfirmed-lock alerts after timeout.
- **Same-Path Multi-Scenario Scripts & Success Push Toggle**: Allow adding or duplicating multiple entries for the same script path with different arguments, isolate per-script status badges by `scriptId`, display argument-aware labels across Shortcuts/URL Scheme/profiles/logs, and add an independent **Notify on success** push toggle alongside failure alerts.
- **Recent Devices List & Same-Name Apple Model Recognition**: Keep recently removed devices one click away in the popover and right-click menu, resolve hardware models and distinct MAC addresses accurately when multiple same-name Apple devices (e.g. two iPhones) are nearby, and persist resolved models across restarts.

### Fixed

- **Core Stability, Memory Safety & Startup Ordering**: Fix Login Item Launcher bundle path resolution, CoreFoundation Get-Rule over-releases (`IOPSGetProvidingPowerSourceType`, `kAXTrustedCheckOptionPrompt`), SQLite handle/NULL guards, thread-safe `AppLogger` I/O, non-blocking `DispatchSource` script pipe capture, serialized startup initialization, BLE preference restoration before monitoring starts, and `manualLock` state transitions.
- **BLE Engine, Unlock & Automation State Machines**: Eliminate `BLEDelegate` retain cycles and O(N) per-packet SQLite lookups, re-arm signal timers and evidence after wake/Bluetooth reset, add `keystrokeGeneration` cancellation and Unicode scalar handling to password typing, cancel pending media resume on re-lock, restore base unlock-mode snapshots and non-Wi-Fi profile suppression, enforce quiet hours on script/intruder pushes, and make Shortcuts backup/script/profile intents async-accurate and switch-aware.
- **Updater, WebDAV, Backup & Notification Security**: Restrict in-app update downloads to GitHub release hosts, verify downloaded bundles with `codesign --verify --deep --strict`, reject unsigned/ad-hoc updates without SHA-256 checksums, prevent updater subprocess pipe deadlocks, remove destructive WebDAV `DELETE` on HTTP 500, harden redirect handling, preserve local secrets on sanitized backup imports, prevent silent plaintext fallback on encrypted local backups, fix DingTalk HMAC query percent-encoding, detect provider 2xx JSON API errors across all push channels, and redact `.webhook`/`.ntfy` endpoints in sanitized backups.
- **UI Lifecycle Hygiene**: Stop idle Bluetooth scanning when windows close, tear down RSSI chart scroll monitors/timers and diagnostic log timers cleanly on window close/dealloc, replace unretained HUD `NSHostingController` wrappers with `NSHostingView`, and fix environment variable round-tripping and notification template live edits.

### Changed

- **Performance & Verification**: Use amortized ring-head compaction in `RSSIHistoryStore`, move ambient lock-blocker probing off the main thread during passive sampling, and expand verification to 437 automated tests (81 proximity + 356 feature/tuning/return-brief checks) plus 882 synchronized English & Simplified Chinese localization keys with zero compiler warnings.

## [1.19.0] - 2026-12-18

### Added

- **One-Click Toggleable Scenario Presets**: Add **Office**, **Home**, and **Lock Only** quick presets in Proximity settings with automatic pre-preset snapshot restore — click an active preset again to uncheck it and revert to your previous custom configuration.
- **One-Click Lock & Unlock Health Check**: Add a live diagnostic checklist banner in the Diagnostics window inspecting Bluetooth, Accessibility, Keychain silent access, stored password, password circuit breaker, pause state, and clamshell state, with inline one-click fix actions.
- **Configurable Input Idle Grace & False-Lock Self-Awareness**: Upgrade keyboard/mouse lock protection with configurable `15s / 30s / 60s / 120s` grace durations and countdown auto-abort on resumed input; automatically surface a dismissible suggestion banner in the popover with one-click `-5 dBm` threshold relaxation after repeated canceled countdowns or rapid manual unlocks.
- **Trusted Audio / Peripheral Lock Guard & 10-App Media Control**: Defer automatic locking while chosen CoreAudio output devices (e.g., AirPods, USB DAC, Display Audio) are connected; expand Pause "Now Playing" to 10 media players and browsers (Music, Apple TV, QuickTime, Spotify, VLC, Safari, Chrome, Arc, Edge, Brave) with a dedicated picker dialog.
- **In-App Intruder Snapshot Gallery & Active Anti-Tamper Response**: Browse, reveal, and delete captured intruder snapshots inside BLEUnlock (with asynchronous background thumbnail caching), plus optional audible alarm alerts and 2-second automatic re-lock on unauthorized away unlocks.
- **Richer Context Profiles & Native AppIntents**: Trigger context profiles by connected audio devices, time schedules, and automatic enter scripts; add dynamic Shortcuts dropdown entities for Context Profiles and Custom Scripts alongside **Toggle Passive Scan Mode**, **Run Custom Script**, and **Backup Configuration** intents.

### Fixed

- **Anti-Tamper Protection in High-Security / Lock-Only Mode**: Evaluate intruder alerts via `IntruderAlertPolicy` so away unlocks still trigger snapshots, alarm sounds, auto-relock, and notifications/scripts even when automatic BLE unlock is disabled or set to Wake Only, and guard against quick unlock/re-lock races.
- **Context Profile Auto-Monitoring & Editor Validation**: Run the context-profile monitor timer for profiles triggered solely by audio devices, external displays, power state, or time schedules (not only Wi-Fi SSIDs); default new profile schedules to all 7 days instead of weekdays-only; clamp profile sliders so `lockRSSI <= unlockRSSI`.
- **Non-Blocking Media Permissions, Toggle Memory & Restore Hygiene**: Run macOS Automation permission prompts off the main thread with localized setup guidance, remember the previously chosen duration when toggling Pre-Lock Snooze or Manual-Lock Grace off and back on, avoid stopping BLE scan while onboarding and calibration windows overlap, clear stale preset snapshots on backup restore, and include all new settings in the pre-restore diff preview.

### Changed

- **Cleaner Settings & Unified Control Alignment**: Consolidate local JSON export/import, iCloud/sync folder backup, and WebDAV cloud sync into a single 2-tab **Backup & Sync** center; move media players and trusted audio lists into modal dialogs; add independent toggles for Snooze, Manual-Lock Grace, and Trusted Audio Guard; standardize dropdown and action button widths (`118pt`) across all tabs; remove the redundant live status card from the URL Scheme guide.
- **Automated Release Notes & Updated Documentation**: Automatically extract `CHANGELOG.md` sections and append `**Full Changelog**` compare links in `.github/workflows/release.yml`, rewrite bilingual `README.md` / `README.cn.md` (removing outdated `README.ja.md`), and expand verification to 309 unit tests plus 761 synchronized English & Simplified Chinese localization keys with zero compiler warnings.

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

[1.21.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.21.0
[1.20.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.20.0
[1.19.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.19.0
[1.18.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.18.0
[1.17.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.17.0
[1.16.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.16.0
[1.15.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.15.0
[Skyearn/BLEUnlock v1.14.6 release]: https://github.com/Skyearn/BLEUnlock/releases/tag/v1.14.6
