# BLEUnlock

[![CI](https://github.com/kriskongx/BLEUnlock/actions/workflows/test.yml/badge.svg)](https://github.com/kriskongx/BLEUnlock/actions/workflows/test.yml)
[![Release](https://img.shields.io/github/v/release/kriskongx/BLEUnlock)](https://github.com/kriskongx/BLEUnlock/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/kriskongx/BLEUnlock/total.svg)](https://github.com/kriskongx/BLEUnlock/releases)
[![macOS](https://img.shields.io/badge/macOS-12.0%2B%20Universal-blue)](#requirements)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**English** | [简体中文](README.cn.md)

**BLEUnlock** is a native macOS menu bar utility that automatically locks your Mac when you walk away and unlocks (or wakes) it when you return — using the Bluetooth Low Energy (BLE) proximity of your iPhone, Apple Watch, AirPods, or other BLE devices, with **no companion phone app required**.

> This repository is an actively maintained fork of [ts1/BLEUnlock](https://github.com/ts1/BLEUnlock) by Takeshi Sone (MIT License), modernized with a native SwiftUI Control Center UI, adaptive unlock, smart lock guards, context profiles, automation, and in-app updates.

---

## Highlights

### Proximity Unlock & Signal Precision
- **Adaptive Unlock (`Watch → Password`)**: Tries native macOS Apple Watch Auto Unlock first on approach and automatically falls back to your Keychain password if still locked after a configurable wait window (`3–8s`), skipping the wait immediately if no monitored Watch is nearby. Also supports Password-only, Apple Watch-only, and Wake-only modes.
- **Multi-Device Logic & Per-Device Calibration**: Monitor multiple BLE devices with flexible `Any` / `All` rules, per-device roles (`Unlock + Lock`, `Unlock Only`, `Lock Only`), custom aliases, RSSI offsets, and an interactive **2-step Distance Calibration Wizard**.
- **One-Click Scenario Presets**: Switch between **Office**, **Home**, and **Lock Only** presets in one click, or fine-tune thresholds visually with the **30-minute Live RSSI Chart** (event markers, freeze toggle, CSV export).
- **UUID Rotation & Clamshell Guards**: Tracks privacy-rotating Apple BLE UUIDs via resolved MAC addresses, skips auto-unlock when a MacBook lid is closed with no external display, and trips a password circuit breaker after repeated failures.

### Smart Anti-False-Lock & Context Profiles
- **Lock confirmation** checks the macOS session before running lock actions. If a direct lock is still unconfirmed after 2 seconds and its conditions still hold, BLEUnlock retries once. It alerts you and records an unconfirmed attempt after 4 seconds. Screen saver mode waits up to 10 seconds without forcing a lock.
- **Layered Lock Guards**: Defer locking during active keyboard/mouse use (configurable grace window + live countdown abort), presentations/fullscreen video (with process whitelist), active microphone/camera calls, trusted Wi-Fi networks, trusted Bluetooth headphones/USB audio devices, protected apps (`Frontmost` / `Running`), and custom active schedules.
- **Pre-Lock Countdown & False-Lock Advisor**: Cancel an imminent lock via mouse/keyboard or HUD button with optional snooze; if repeated false-lock signs occur, BLEUnlock surfaces a gentle one-click threshold relaxation tip.
- **Context Profiles**: Auto-switch thresholds, away delay, unlock mode, pause state, and on-enter scripts by Wi-Fi SSID, external display, connected audio device/dock, power state (AC/Battery), or time window.
- **Media & Anti-Tamper Protection**: Pause and resume up to 10 native players/browsers (Music, Apple TV, QuickTime, Spotify, VLC, Safari, Chrome, Arc, Edge, Brave), auto-mute on lock, capture silent webcam snapshots on away non-Bluetooth unlocks (with in-app gallery & Telegram/WeCom/ntfy/Email photo push), play alert chimes, optionally auto re-lock, and detect away AC power unplugs.

### Automation, Backup & Native Diagnostics
- **Multi-Script Runner & 9-Channel Push**: Run shell scripts with custom arguments/environment variables, timeouts, cooldowns, and logs; push alerts to Bark, Telegram, Feishu, DingTalk, WeCom, PushDeer, ntfy, Email (SMTP with styled HTML emails), and Webhooks with quiet hours and templates.
- **Weekly Report & AI Insights**: Review 7-, 15-, or 30-day away time, unlock/lock trends, and security/script health with scheduled weekly push and optional privacy-safe OpenAI-compatible or Claude API insights.
- **macOS Shortcuts (`AppIntents`) & URL Scheme**: Native Shortcuts actions on macOS 13+ (with dynamic Profile & Script dropdown pickers), `bleunlock://` URL commands, and live `status.json` output for Raycast and SketchyBar.
- **Unified Backup & Sync**: Local JSON export/import, automatic iCloud Drive / synced folder backup, and encrypted WebDAV cloud backup (AES-256-CBC + HMAC-SHA256 + pre-restore diff preview + Keep Local Devices option).
- **1-Click Health Check & In-App Updater**: Built-in diagnostics panel pinpoints exact permission, Keychain, or lock-guard blockers with one-click fixes, exports redacted `.zip` diagnostic bundles, and installs signed GitHub Releases in-app with SHA-256 verification.

---

## Requirements

- **macOS 12.0 (Monterey) or later** — Universal Binary (Apple Silicon & Intel)
- Native Shortcuts (`AppIntents`) require **macOS 13.0 (Ventura) or later**
- Any Mac with Bluetooth Low Energy support
- iPhone, Apple Watch, AirPods, or another BLE device that advertises periodically

---

## Installation

### Option 1: Download Release DMG (Recommended)
1. Download `BLEUnlock-vX.Y.Z.dmg` from [GitHub Releases](https://github.com/kriskongx/BLEUnlock/releases/latest).
2. Open the DMG and drag `BLEUnlock.app` into `/Applications`.
3. Launch BLEUnlock — subsequent releases can be installed directly via **About → Click Version** (in-app updater verifies `.dmg.sha256` automatically).

> **First-Launch Gatekeeper Note**: Releases are not notarized with a paid Apple Developer ID. If macOS blocks the first launch, clear the quarantine attribute after moving the app to `/Applications`:
> ```bash
> xattr -rd com.apple.quarantine /Applications/BLEUnlock.app
> ```
> Then open BLEUnlock again and grant permissions in **System Settings → Privacy & Security**.

### Option 2: Build & Sign Locally from Source
Requires Xcode Command Line Tools / Xcode:
```bash
git clone https://github.com/kriskongx/BLEUnlock.git
cd BLEUnlock

# Run unit tests & bilingual localization audit
./build.sh --test

# Build universal Release, sign with your local Apple certificate, install to /Applications & launch
./build.sh -i
```
`./build.sh -i` automatically prefers your Apple Development / Developer ID certificate (so Accessibility and Keychain permissions persist across rebuilds) and cleans up `build/` after installing.

---

## Quick Start & Permissions

On first launch, the **3-Step Onboarding Wizard** guides you through permissions, device selection, and unlock setup.

### Signal learning and simulation

1. After adding a monitored device, open **Settings → Proximity → Signal Chart**, choose a device and time range, and click **Simulate**.
2. Adjust thresholds or the lock delay to compare approach, departure, signal loss, and estimated deferrals on the same recorded signals. Replay never locks or unlocks the Mac or runs scripts.
3. Local learning is enabled by default. It keeps separate samples for each device, profile, and RSSI offset. Suggestions need at least 12 desk and 4 away samples with enough separation. You can pause all learning or reset the selected group. Configuration backups exclude these samples.
4. Previewing a suggestion changes only the draft. Confirming it updates the shared thresholds and delay for all monitored devices in the active profile or global settings. You can undo the last change while the configuration remains unchanged.

### Return Brief

Right-click the BLEUnlock menu bar icon and choose **Return Brief** for the past seven days of timelines. Open **Preferences → General → Activity, Logs & Integration → Return Brief → Manage** to preview a normal or alert card, change the minimum time away, or show alerts only.

- Briefs are enabled by default. Recording starts when monitored devices meet the departure or signal-loss rule. A brief appears only after macOS confirms an unlock. Waking the display alone has no effect. If the screen was already locked at departure, the timeline says so.
- By default, normal cards appear after at least 5 minutes away and close after 8 seconds. Shorter completed sessions remain in history. Unconfirmed locks, unusual unlocks, disconnected power and failed scripts or automatic backups bypass the time threshold and require acknowledgement.
- When a non-BLE unlock triggers an alert while devices are away, the card waits for a device to return. A failed lock with no subsequent unlock is recorded in history only.
- Choose whether to show security, power, backups, scripts, media and daily totals on the card. The timeline covers events observed by BLEUnlock. Time away is estimated from BLE readings and split at local midnight for daily totals.
- History stays on this Mac for up to 7 days, with limits of 512 sessions and 128 events per session. Briefs omit device names, script contents, output and file paths. Configuration backups include only the preferences. **Clear briefs** leaves Recent Activity intact.

### Permissions

| Permission | Required For | Notes |
| --- | --- | --- |
| **Bluetooth** | Scanning & proximity detection | Required for all core features. |
| **Accessibility** | Auto-unlock & Watch wake nudge | Required for Password, Apple Watch, and Adaptive unlock modes. |
| **Keychain** | Silent password unlock / WebDAV | Click **Always Allow** when prompted so unlock never stalls behind a locked screen. |
| **Location (Wi-Fi)** | Trusted Wi-Fi & Wi-Fi Profiles | Optional; macOS requires Location Services to read the current Wi-Fi SSID. |
| **Automation** | Pausing Music / Browsers on lock | Optional; only requested for media apps you explicitly enable. |
| **Camera** | Away intruder snapshots | Optional; only requested if Intruder Snapshot is turned on. |

---

## URL Scheme & Shortcuts

Use `bleunlock://` from Terminal, Raycast, Alfred, or Shortcuts (or use native **Shortcuts** actions directly on macOS 13+):

| Command | Action |
| --- | --- |
| `bleunlock://lock` | Lock Mac immediately |
| `bleunlock://pause?minutes=30` | Pause auto-lock (`0` = until manual resume) |
| `bleunlock://resume` | Resume auto-lock |
| `bleunlock://toggle-pause` | Toggle pause state |
| `bleunlock://passive?on=1` | Enable/disable Passive Scan Mode (`0`, `1`, or omit to toggle) |
| `bleunlock://profile?name=Office` | Switch context profile (`default` to restore base settings) |
| `bleunlock://run-script?name=sync.sh` | Run a configured custom script |
| `bleunlock://webdav-backup` | Trigger WebDAV backup now |
| `bleunlock://status` | Refresh `status.json` and copy JSON to clipboard |

---

## Security Notice

BLEUnlock identifies proximity from unencrypted public BLE advertisements (RSSI). A determined nearby attacker with specialized hardware could spoof a static BLE MAC address to trigger RSSI-based unlocking, and BLE broadcasts do not expose whether your phone itself is locked.

- **For high-security environments**, select the **Lock Only** preset (disables RSSI auto-unlock while keeping fast automatic away-locking) or use **Apple Watch** mode so macOS performs its own cryptographic Watch verification.

---

## Troubleshooting

1. **Not unlocking or not locking?** Open **Menu Bar → Diagnostics & Logs** — the top **1-Click Health Check** immediately highlights missing permissions, Keychain locks, active lock guards, or clamshell pauses with inline fix buttons.
2. **Bluetooth interference (mouse/hotspot stutter)**: Enable **Passive Mode** in **General → Bluetooth & Scanning**.
3. **Reset Bluetooth daemon** if scanning stalls after a macOS update:
   ```bash
   sudo pkill bluetoothd
   ```

---

## License

MIT License — see [LICENSE](LICENSE). Based on [ts1/BLEUnlock](https://github.com/ts1/BLEUnlock).
