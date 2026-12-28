# ZENIQ Drive

**Your Computer. Your Files. Your Connection.**

ZENIQ Drive is a private file server for your own devices. The Windows app shares
one folder from your computer. The Android app connects to that computer, lists
the files, previews them, downloads them for offline use, and uploads files when
you allow it.

There is no cloud account and no relay server. Files move directly between your
computer and your phone over your local network (or a private VPN such as
Tailscale).

- Windows app: `apps/windows` (Flutter, Windows 10/11)
- Android app: `apps/android` (Flutter, Android 10 or newer)
- Shared packages: `packages/`
- Tests: `tests/` (unit, integration, security, performance)

## Features

### Windows app

- Dashboard with real data: sharing state, addresses, certificate fingerprint,
  folder statistics, online devices, active transfers and recent activity.
- Shared folder picker and folder switch. Pairings are kept. Android devices
  refresh automatically.
- Folder watcher with debounce and periodic reconciliation, so Android sees
  file changes quickly even after sleep or network changes.
- Connected devices: rename, change permissions, disconnect, revoke access,
  restore access, remove, remove all.
- QR pairing: short-lived single-use secret, 6 digit manual code, explicit
  approve or reject on the computer.
- Nearby discovery with mDNS (DNS-SD) so Android can find the computer.
- System tray: open or quit from the tray. Optional close to tray, minimize to
  tray, Start with Windows and Start sharing on launch.
- Uploads from Android are off by default. Size limit is configurable.
- Activity log. Secrets, pairing codes and tokens are never logged.

### Android app

- Welcome screen, QR scanner, nearby computer list and manual connection
  (address, port and pairing code). Every path verifies the certificate
  fingerprint before any data is sent.
- Home dashboard: recent files, favourites, offline files and current transfers.
- File explorer: grid and list view, breadcrumb, search, filters, sorting,
  multi-select, favourites, recent files, folders, lazy loading and pull to
  refresh.
- Previews: images, PDF, text and code, video and audio. Office files, archives
  and other types open in an installed app. HTML, SVG, APK and EXE are never
  run or shown as active content.
- Download manager: pause, resume, cancel, retry, history and integrity checks.
  Offline copies stay readable without the computer.
- Upload when the computer and the device permissions allow it. Resumable
  chunked upload. Folder creation, rename, move and delete follow the granted
  permissions.
- Automatic reconnect with exponential backoff. A different certificate at a
  saved address is rejected and reported.
- Dark (pure black) and light (pure white) themes in Material 3.

## Security in one minute

- HTTPS with a self-signed certificate created on first start. Android accepts
  only the SHA-256 fingerprint from the pairing QR code. There is no global
  certificate validation bypass.
- Pairing secret and 6 digit code are single use and expire after 5 minutes.
  A device gets access only after the owner approves it on the computer.
- New devices are read-only by default. Every action checks a permission.
- Device tokens are stored as SHA-256 hashes. Revoking a device closes its open
  sessions at once.
- Every path is validated. Traversal, absolute paths, drive letters, alternate
  data streams, reserved Windows names, symlinks, junctions and reparse points
  that leave the shared folder are rejected.
- Rate limits and lockouts slow brute force attacks on pairing and tokens.
- No ads, no analytics, no telemetry.

Read [SECURITY.md](SECURITY.md) and [docs/API.md](docs/API.md) for details.

## Quick start

### 1. Build or install the apps

Release builds from CI are attached to GitHub releases:

| File | What it is |
| --- | --- |
| `ZENIQ-Drive-Windows-Setup.exe` | Windows installer (Inno Setup) |
| `ZENIQ-Drive-Windows-Portable.zip` | Windows portable app |
| `ZENIQ-Drive-Android.apk` | Android app |
| `ZENIQ-Drive-Android.aab` | Android App Bundle for the Play Console |
| `ZENIQ-Drive-Source.zip` | Source code of the tag |
| `SHA256SUMS.txt` | Checksums of all files |

Unsigned Windows builds and Android builds signed with the debug key are
**development artifacts**. They work for testing. Do not publish them as
official releases. See [docs/BUILD_AND_RELEASE.md](docs/BUILD_AND_RELEASE.md).

### 2. Start sharing on Windows

1. Open ZENIQ Drive. Sharing starts with the default folder
   `Documents\ZENIQ Drive`, or the folder you chose before.
2. On **Dashboard**, check that sharing is on and note the address.
3. To share another folder, open **Shared Folder**, choose **Change folder**,
   confirm the safety notice, and select the folder.
4. If Windows Firewall blocks the connection, open **Connection** and choose
   **Add rule**. Windows asks for approval.

### 3. Pair the Android app

1. On Windows, open **Connection** and choose **Show QR code**.
2. On Android, open ZENIQ Drive and choose **Scan QR code**.
3. Scan the code. Windows shows a pairing request. Choose **Approve**.
4. Android receives a device token with read-only access.

Other connection paths:

- **Nearby computers**: both devices on the same Wi-Fi. Android finds the
  computer with mDNS.
- **Manual connection**: enter the address, port and the 6 digit code shown
  next to the QR code.

To let Android upload or change files, open **Connected Devices** on Windows,
choose **Permissions** for the device, and enable the needed permissions. Turn
on **Allow uploads from Android** in **Settings** first.

### 4. Connect from another network

Use a private VPN. Install Tailscale on the computer and the phone and sign in
to the same tailnet. ZENIQ Drive detects the Tailscale address (100.64.0.0/10)
and shows it on **Connection**. Do not forward the port on your router and do
not expose the app to the public internet.

## Repository layout

```
apps/
  windows/              Windows app (Flutter desktop)
  android/              Android app (Flutter)
packages/
  shared_core/          Models, protocol constants, path validation, errors
  authentication/       Pairing, tokens, permissions, rate limits
  file_management/      Path guard, folder index, watcher, file operations
  file_transfer/        Downloads with Range, resumable uploads, transfers
  network_core/         HTTPS + WebSocket server and pinned client
  device_discovery/     mDNS advertiser, discovery, address helpers
  local_store/          SQLite database for the Windows app
  secure_storage/       Secure token storage for Android
  shared_ui/            Theme, logo and shared widgets
tests/
  unit/                 Path, pairing, permissions, ranges, mDNS, store
  integration/          Full server stack over real HTTPS and WebSocket
  security/             Pinning, auth, rate limits, traversal, junctions
  performance/          Large index, search and SQLite timings
  support/              Shared test stack
assets/                 Branding, icons, logos
installers/windows/     Inno Setup script
scripts/                Local build and check scripts
docs/                   Architecture, API, build, testing, acceptance scenario
.github/workflows/      CI and release workflows
```

## Development

Requirements:

- Flutter 3.47.9 (Dart 3.13.7) with Windows desktop support
- Visual Studio 2022 Build Tools with **Desktop development with C++**
  (MSVC, Windows 10/11 SDK, CMake) for the Windows app
- Android SDK with platform 36 and build-tools 36.0.0, JDK 17 or newer
- Inno Setup 6 for the Windows installer

Commands (from the repository root):

```bash
# All checks: format, analyze, unit, integration, security, performance
bash scripts/run_checks.sh

# Tests only
cd tests && dart pub get && dart test unit integration security performance

# Android build
bash scripts/build_android.sh

# Windows build (PowerShell)
powershell -ExecutionPolicy Bypass -File scripts\build_windows.ps1

# Checksums for dist/
bash scripts/make_checksums.sh
```

## Limits

- Windows and Android only. There is no iOS, macOS or web app.
- The connection works on the local network or a private VPN. There is no
  internet relay.
- The app does not request root, accessibility or device administrator rights
  and does not ask you to disable Play Protect.
- Release files are unsigned unless signing secrets are configured. Unsigned
  files are development artifacts.

## License

MIT. See [LICENSE](LICENSE).
