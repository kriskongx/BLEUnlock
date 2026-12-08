# Changelog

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

[1.16.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.16.0
[1.15.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.15.0
[Skyearn/BLEUnlock v1.14.6 release]: https://github.com/Skyearn/BLEUnlock/releases/tag/v1.14.6
