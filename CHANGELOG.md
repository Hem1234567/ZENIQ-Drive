# Changelog

All notable changes to ZENIQ Drive are listed in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and the project uses [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-28

First release.

### Added

- Windows app (Flutter, Windows 10/11):
  - HTTPS + WebSocket server with self-signed certificate and SHA-256
    fingerprint.
  - Shared folder picker and switch with folder safety checks.
  - Recursive folder watcher with debounce and periodic reconciliation.
  - QR pairing window with single-use secret and 6 digit code, approval and
    rejection of requests.
  - Connected devices page: rename, permissions, disconnect, revoke, restore,
    remove, remove all.
  - Dashboard, file transfers, activity logs, connection helper, settings and
    about pages.
  - mDNS advertisement for nearby discovery.
  - System tray, close to tray, minimize to tray, Start with Windows option.
  - Firewall rule helper for private networks.
  - SQLite storage for settings, paired devices, logs, transfer history and
    the file index cache.
  - Upload switch and upload size limit.
- Android app (Flutter, Android 10 or newer):
  - Welcome screen, QR scanner, nearby computer list and manual connection.
  - Certificate fingerprint pinning for every request and the event socket.
  - Automatic reconnect with exponential backoff.
  - Home dashboard with recent files, favourites, offline files and transfers.
  - File explorer with list and grid view, breadcrumb, search, filters, sort,
    multi-select, favourites, recent files and lazy loading.
  - Previews for images, PDF, text and code, video and audio. Office files and
    archives open in installed apps. HTML, SVG, APK and EXE are never run.
  - Download manager with pause, resume, cancel, retry, history and integrity
    check, plus offline copies.
  - Resumable uploads, folder creation, rename, move and delete with
    permission checks.
  - Per-device permissions are set on Windows. Read-only is the default.
  - Pure black and pure white Material 3 themes.
- Shared packages: shared core models and validation, authentication, file
  management, file transfer, network core, device discovery, local store,
  secure storage and shared UI.
- Tests: unit, integration, security and performance suites.
- CI: format, analyze, tests, Android APK and AAB, Windows release build,
  Inno Setup installer and release publishing with checksums.
- Documentation: README, SECURITY, API, architecture, build and release, test
  guide and the end-to-end acceptance scenario.

### Known limits

- Windows and Android only.
- Local network or private VPN only. No internet relay.
- Unsigned Windows builds and debug-key Android builds are development
  artifacts.
