# ZapShare

Offline, SHAREit-style file sharing for Android and Windows, built with Flutter (Material 3).

## Run it

```bash
flutter create --platforms=android,windows --project-name zapshare .   # generates native folders; keep lib/ and pubspec.yaml
flutter pub get
flutter run
```

### Android: `android/app/src/main/AndroidManifest.xml` (inside `<manifest>`)

```xml
<uses-permission android:name="android.permission.INTERNET"/>
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
<uses-permission android:name="android.permission.ACCESS_WIFI_STATE"/>
<uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE"/>
<uses-permission android:name="android.permission.CAMERA"/>
```
Set `minSdkVersion 23` (mobile_scanner) in `android/app/build.gradle`.

### Windows
First launch shows a firewall prompt - allow **Private networks**, otherwise other devices can't connect.

## How it works

| Piece | Implementation |
|---|---|
| Discovery | UDP broadcast every 2 s on port 45454 (`discovery_service.dart`) |
| Transfer | TCP port 45455, one connection per file, 3 in parallel (`transfer_service.dart`) |
| Memory | Files streamed in chunks (disk -> socket -> disk); never fully loaded |
| Integrity | SHA-256 computed while streaming; receiver compares and rejects corrupt files |
| Overwrite protection | `name (1).ext`, `name (2).ext`...; data goes to `.part` and is renamed only after verification |
| Pause / Resume / Cancel | Gate between chunks + TCP back-pressure; cancel destroys the socket |
| Permission | Receiver must accept each incoming offer (or auto-accept trusted devices) |
| Pairing | Auto-discovery, QR code (`zapshare://connect?ip=..`), or manual `IP[:port]` |

## Known limitations (be aware)

* **Hotspot fallback (implemented):** Receive creates a LocalOnlyHotspot when no Wi-Fi exists and shows a QR code (`zapshare://hotspot?ssid&pass&sec&ip&port&id&name`); the sender scans it, joins via `WifiNetworkSpecifier` (legacy `WifiConfiguration` on Android 8/9), connects to the hotspot gateway and starts the transfer automatically. Requires the updated `android_patch/MainActivity.kt`.
* **Wi-Fi Direct / programmatic hotspot creation** need Android native APIs (`WifiP2pManager`,
  `LocalOnlyHotspot`) that Flutter can't call directly. The app works on top of whatever IP network exists
  (router, hotspot, or a Wi-Fi Direct group) and opens the system hotspot/Wi-Fi settings. To add true
  Wi-Fi Direct, add a Kotlin MethodChannel (or a package such as `flutter_p2p_connection`) that forms the
  group, then use the group's IP with the existing transfer engine.
* **Resume after a dropped connection** restarts that file (retry button) rather than continuing at the
  byte offset. Adding an `offset` field to the `file` header + `RandomAccessFile` append on the receiver is the next step.
* Files are chosen via the system picker (no storage-wide permission needed); on Android the picker may
  copy a file to cache before sending.
* This code was written without a Flutter SDK available, so run `flutter analyze` first and fix any
  version-specific API nits.


## Wi-Fi Direct (offline pairing, no router / internet / mobile data / Bluetooth)

Receive on a device with no shared network tries **Wi-Fi Direct first**, then falls back to the regular hotspot:

| Device | Receiver (group owner) | Sender (joins via QR) |
|---|---|---|
| Android | `WifiP2pManager.createGroup` (named `DIRECT-zs-NNNN`, WPA2 passphrase) | `WifiP2pManager.connect` by name + passphrase (Android 10+); falls back to `WifiNetworkSpecifier` |
| Windows | WinRT `WiFiDirectAdvertisementPublisher` (autonomous group owner, legacy mode) via `windows_patch/` C++ plugin, channel `zapshare/wifidirect` | `netsh wlan` join (the group looks like a normal Wi-Fi network to it) |

QR payload: `zapshare://hotspot?v=1&ssid&pass&sec&mode=p2p|p2p-legacy|hotspot&ip&port&id&name`.
After joining, the sender connects straight to the group owner address (192.168.49.1 on Android, 192.168.137.1 on Windows)
and starts the normal transfer; UDP discovery, the TCP protocol and SHA-256 verification are unchanged.

Setup: copy `android_patch/MainActivity.kt` + manifest lines, and follow `windows_patch/README.txt` (3 small edits in `windows/runner`).
Graceful handling: missing permission / Location off (error + settings button), no Wi-Fi Direct hardware, busy adapter or missing
Windows plugin (automatic hotspot fallback with an explanatory note on the Receive screen), and a failed P2P join (falls back to
a normal Wi-Fi join).

## Design system

The UI uses a black / white / blue palette defined in one place: `lib/core/theme.dart`.

- `Brand` holds the tokens (blue `#2563EB`, ink `#0A0A0B`, success green, gradients, corner radii).
- `buildTheme()` styles every Material component (nav bar/rail, buttons, inputs, cards, dialogs, chips…) for light and dark.
- `lib/widgets/ui.dart` holds the reusable pieces: `BrandMark`, `IconBadge`, `ScreenHeader`, `SectionLabel`, `SoftCard`, `StatusPill`, `SelectMark`.
- `SmoothPageTransitions` gives every route a soft fade + slide (iOS keeps its native swipe-back).

To retune the look, change the colours in `Brand` / `_scheme()` — screens read from the theme rather than hard-coding colours.
