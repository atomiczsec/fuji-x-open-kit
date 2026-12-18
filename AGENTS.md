# Fuji Kit — Agent Guide

## Repository Map
- `Sources/FujiKit/`: Core Swift SDK (zero external dependencies, iOS 16+ / macOS 13+ / Linux) — PTP/IP transport, `CameraSession`, `FujiBLE` / `FujiBLEDriver`, typed `DeviceProperty`, `ModelCompatibility`, `AutoISO`, `ExposurePreset`, and `CameraBackup`.
- `Sources/FujiCameraSimulator/`: In-memory & TCP Fujifilm camera simulator (gallery + mutable PTP property store + dial-lock simulation + Auto ISO banks).
- `Sources/fujictl/`: Command-line tool for both **macOS Bluetooth (CoreBluetooth)** and **Wi-Fi PTP/IP** camera control, probing, and simulation.
- `App/FujiXOpen/`: SwiftUI iOS app (4 connected tabs: Photos, Settings, Presets, Backups). Uses `PBXFileSystemSynchronizedRootGroup`, so new `.swift` files under `App/FujiXOpen/` are automatically included in the app target.
- `Tests/FujiKitTests/` & `Tests/FujiCLITests/`: SwiftPM unit tests.

## Critical Project Rules
- **No Swift comments:** `Scripts/no-comments-lint.py` strictly bans every `//`, `///`, and `/* */` comment in all Swift files (except line 1 of `Package.swift`). Always run `python3 Scripts/no-comments-lint.py` after editing Swift files.
- **Verification commands:**
  - `swift test`
  - `python3 Scripts/no-comments-lint.py`
  - `xcodebuild -project App/FujiXOpen.xcodeproj -scheme FujiXOpen -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO`

## CLI & Hardware Workflow (`fujictl`)
See [.agents/skills/fujictl/SKILL.md](.agents/skills/fujictl/SKILL.md) for the complete `fujictl` reference, including macOS Bluetooth (`fujictl ble scan|info|handoff`) and Wi-Fi PTP/IP commands (`simulate`, `probe`, `info`, `list`, `get`, `props`, `set-prop`, `probe-caps`).

### Quick Reference (Pre-built binary: `.build/debug/fujictl`)
- **Scan / inspect camera over macOS Bluetooth (no Wi-Fi switch required):**
  - `swift run fujictl ble scan`
  - `swift run fujictl ble info --trace`
- **Start camera Wi-Fi over Bluetooth and print SSID + password:**
  - `swift run fujictl ble handoff --gallery --hold 180` (verified XApp gallery mode `03 00`)
  - `swift run fujictl ble handoff --remote --hold 180` (remote shooting mode `04 00`)
- **Query camera over Wi-Fi (once joined to camera AP at `192.168.0.1`):**
  - `.build/debug/fujictl info --host 192.168.0.1 --xapp --trace`
  - `.build/debug/fujictl probe-caps --host 192.168.0.1 --remote --trace --output caps.json`
  - `.build/debug/fujictl props --host 192.168.0.1 --remote`
  - `.build/debug/fujictl set-prop 0x500f 800 --host 192.168.0.1 --remote`
- **Run local simulator (no hardware required):**
  - `swift run fujictl simulate --objects ~/Pictures/FujiDemo`

## Verified Hardware Quirks (Fujifilm XApp Cameras)
- **Camera must be on the live shooting display** for BLE Wi-Fi handoff; menu/playback screens return AP error detail `02 00` (busy).
- **Hold the BLE link open** (`--hold 180`) while joining the camera Wi-Fi AP so the camera does not tear down the AP prematurely.
- **XApp Gallery mode (`03 00` / `--xapp`):** `GetDeviceInfo (0x1001)` may return 0 bytes (use `fallbackModel`), `getFilterProps (0x9050)` may transiently return `0x2019` (`deviceBusy` — retried automatically in `CameraSession`), and `GetDevicePropDesc (0x1014)` can silently hang the socket (guarded in `CameraSession.getPropertyDescription`).
- **BLE Backup characteristics:** `readBackup (F14E7A88)` and `uploadBackup (F1897EB9)` are Write-only; `filesInfo (C922AC69, 44B)`, `filesChunkSize (7F3400FE, 4B)`, and `filesChunk (AC0C799A, 248B)` are Read/Write (not Notify).
- *Note:* Behavior can vary across Fujifilm X/GFX bodies and firmware versions; always verify new property codes against `fujictl probe-caps`.
