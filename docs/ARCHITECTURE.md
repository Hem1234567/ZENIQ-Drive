# Architecture

## Overview

```
Android app (apps/android)                Windows app (apps/windows)
  screens + Riverpod controllers            screens + AppController (ChangeNotifier)
  DownloadManager, UploadManager            SQLite (zeniq_local_store)
  TrustedStore + FlutterSecretStore         Tray, window manager, firewall helper
        |                                          |
        |   packages/network_core (client)         |   packages/network_core (ApiServer)
        +-------------- HTTPS + WebSocket ---------+
                         TLS, fingerprint pinning
```

Both apps use Flutter and the same shared packages. The Windows app is the
server. The Android app is the client. There is no server component in the
Android app and no client file explorer in the Windows app.

## Packages

| Package | Responsibility |
| --- | --- |
| `shared_core` | Models (`FileEntry`, `PairedDevice`, `PairingPayload`, `PermissionSet`, `TransferSnapshot`, `ServerInfo`), protocol constants, error codes and recovery hints, relative path validation, formatting helpers. |
| `authentication` | Pairing sessions and requests, token issue and verification, device store interface, rate limiter, secure random helpers. |
| `file_management` | `PathGuard` (safe path resolution), `FolderSafetyAssessor`, `FolderIndex` (in-memory index, listing, search, reconcile), `FolderWatcher`, `FileManagementService` (folder, operations, events), Windows reparse point check. |
| `file_transfer` | `DownloadService` (streams, Range, ETag, preview rules), `UploadService` (resumable staging and atomic move), `TransferManager` (active transfers, speed, history), byte range parsing. |
| `network_core` | `TlsIdentity`, `createPinnedHttpClient`, `ApiServer` (shelf router, auth, admin API, WebSocket hub, event fan-out), `ZeniqClient`, `ZeniqEventConnection`. |
| `device_discovery` | mDNS DNS wire codec, advertiser, discovery, address classification (LAN, Tailscale, link-local). |
| `local_store` | `ZeniqDatabase`: SQLite implementation of `DeviceStore` plus settings, logs, transfer history and file index cache. |
| `secure_storage` | `SecretStore` interface and Android Keystore backed implementation. Used by Android for device tokens. |
| `shared_ui` | Colours, dark and light Material 3 themes, logo painter and common widgets. |

## Windows app

`AppController` owns every service. `main()` starts the window, the tray and
the controller. The controller:

1. Opens `zeniq.db` in the app support folder.
2. Loads settings. The default shared folder is `Documents\ZENIQ Drive`.
3. Loads or creates the TLS identity.
4. Creates the file service, transfer services, token service, pairing service
   and the API server.
5. Starts sharing when the setting is on.
6. Starts the mDNS advertiser.

The UI uses Riverpod for dependency injection and page selection. Pages rebuild
with `ListenableBuilder` on the controller.

Events:

- The filesystem watcher and reconciliation emit `FileChangeEvent` and
  `FolderChangeNotice` through `FileManagementService`.
- The API server batches file events (80 ms) and sends them to connected
  WebSocket clients (`file_changes`, `folder_changed`).
- `TransferManager` sends transfer snapshots. The app stores them in SQLite.
- Device connect and disconnect events refresh the device list.

## Android app

`AppServices` is created in `main()` and provides preferences, secure storage,
downloads, uploads and favourite helpers. `ConnectionController` manages the
connection state machine:

- idle, connecting, connected, reconnecting, error.
- On connect: verify the pinned certificate, call `/info`, open the event
  WebSocket.
- On WebSocket events: bump the live revision so screens refresh, handle
  folder changes and revocation.
- Reconnect uses exponential backoff (1 s to 30 s). A different certificate is
  reported as an error and is not retried with trust.

`DownloadManager` and `UploadManager` are `ChangeNotifier` objects. Downloads
stream to a temporary file, support pause and resume with Range, check the
SHA-256 of the result when the server provides one, and can keep an offline
copy. Uploads send chunks with offset checks and can resume after a break.

## Data flow for a download

1. Android asks for `/api/v1/files/list?path=...` with its bearer token.
2. The server authenticates the token, checks `browse`, validates the path and
   answers from the folder index.
3. Android opens `/api/v1/files/download?path=...` with a `Range` header when
   resuming. The server checks `download`, streams the file and records the
   transfer. Transfer updates go to the Windows dashboard and to WebSocket
   clients.

## Data flow for an upload

1. Android calls `POST /api/v1/uploads/init` with path, size and overwrite.
2. The server checks `upload`, the uploads switch, the size limit and the path.
3. Android sends `PUT /api/v1/uploads/<id>?offset=<n>` chunks.
4. `POST /api/v1/uploads/<id>/complete` verifies the size, moves the part file
   into place and marks the index changed.

## Why SQLite on Windows

Pairings, settings, logs and the file index must survive restarts. SQLite in
WAL mode keeps the data in one file and needs no server process. `sqlite3`
works through Dart build hooks and is bundled by Flutter.
