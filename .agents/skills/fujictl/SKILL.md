---
name: fujictl
description: Use Fuji Kit's built-in CLI (`fujictl`) for macOS Bluetooth (BLE) camera discovery, pairing, lens/firmware inspection, Wi-Fi AP handoff, PTP/IP property probing, file transfer, and local camera simulation. Always use `fujictl` instead of writing ad-hoc CoreBluetooth or PTP/IP scripts.
---

# `fujictl` — Fuji Kit CLI Skill

Use `fujictl` (source in `Sources/fujictl/`, pre-built binary at `.build/debug/fujictl`) whenever you need to interact with a physical Fujifilm camera or the local simulator from macOS or Linux.

## Build Once (So Offline Wi-Fi Runs Don't Need Internet)
```sh
swift build
```
After building, invoke `.build/debug/fujictl` directly when switching to a camera's offline Wi-Fi network.

## 1. Bluetooth Commands (macOS CoreBluetooth — No Wi-Fi Switch Needed)
Implementation: `Sources/fujictl/MacBluetoothCLI.swift` (reuses `FujiKit.FujiBLEDriver`).

| Command | What It Does |
| :--- | :--- |
| `fujictl ble scan [--timeout N]` | Scans for nearby Fujifilm BLE advertisements and prints name, UUID, RSSI, and pairing kind (`basic` / `secure`). |
| `fujictl ble info [--name Client] [--timeout N] [--trace]` | Connects over BLE, pairs, and prints camera name, serial, firmware, attached lens name/firmware, and whether native BLE backup characteristics are present. |
| `fujictl ble handoff [--gallery\|--remote] [--name Client] [--hold N] [--timeout N] [--trace]` | Pairs over BLE, triggers the camera's Wi-Fi AP (`--gallery` = `03 00` default, `--remote` = `04 00`), retries transient `02 00` camera-busy states, prints SSID + Password, and holds the BLE link open for `N` seconds (default `180`) so the AP stays up. |

### Notes for BLE Commands
- The camera must be awake on the **live shooting display** (not in a menu or playback screen).
- Match `--name` with the PTP client name (`FujiKit` by default).
- BLE is for pairing, Wi-Fi handoff, body/lens info, shutter trigger, and small settings blobs — **not** photo transfers (use Wi-Fi PTP/IP for photos).

## 2. Wi-Fi / PTP/IP Commands (Join Camera AP at `192.168.0.1`)
Implementation: `Sources/fujictl/FujiCLI.swift`.

| Command | What It Does |
| :--- | :--- |
| `fujictl probe [--host IP] [--port N]` | Probes TCP reachability for a Fujifilm PTP/IP camera. |
| `fujictl info [--host IP] [--xapp\|--remote] [--trace]` | Prints model, firmware, serial, battery level, and storage info. |
| `fujictl list [--host IP] [--xapp]` | Lists object handles, filenames, and byte sizes on the camera. |
| `fujictl get <handle> [--host IP] [--output path] [--xapp]` | Streams a JPEG or RAF object from the camera to disk. |
| `fujictl props [--host IP] [--remote\|--xapp] [--trace]` | Lists supported PTP/Fuji properties with read/write flags, formatted values, and option counts. |
| `fujictl set-prop <hex-code> <int-value> [--host IP] [--remote]` | Writes a typed property value (e.g. `fujictl set-prop 0x500f 800 --host 192.168.0.1 --remote`). |
| `fujictl probe-caps [--host IP] [--remote\|--xapp] [--output file.json] [--trace]` | Dumps `DeviceInfo` + all readable `DevicePropertyDescription` payloads to JSON for hardware verification. |

## 3. Local Camera Simulator (No Hardware Needed)
```sh
swift run fujictl simulate [--port 55740] [--objects ~/Pictures/FujiDemo] [--xapp]
```
Serves gallery objects + a full mutable PTP property store (exposure, WB, film simulation, Auto ISO `AUTO1`–`AUTO3` banks) on `127.0.0.1:55740` for testing `fujictl` and the iOS Simulator app.
