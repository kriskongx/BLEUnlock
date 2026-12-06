# Changelog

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

[1.15.0]: https://github.com/kriskongx/BLEUnlock/releases/tag/v1.15.0
[Skyearn/BLEUnlock v1.14.6 release]: https://github.com/Skyearn/BLEUnlock/releases/tag/v1.14.6
