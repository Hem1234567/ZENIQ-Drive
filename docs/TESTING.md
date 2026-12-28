# Testing

## How to run

```bash
cd tests
dart pub get
dart test unit integration security performance
```

The `dart test` command needs explicit folders because this package keeps its
suites in `unit/`, `integration/`, `security/` and `performance/` instead of
the default `test/` folder.

CI runs the same four suites on Ubuntu and fails on any failed test.

## Suites

### Unit (`tests/unit/core_test.dart`)

| Area | Checks |
| --- | --- |
| Relative paths | Safe paths normalize. Traversal, absolute paths, drive letters, UNC paths, ADS colons, reserved names, control characters, trailing dots and spaces, staging folder `.zeniq-tmp` are rejected. |
| Pairing payload | QR prefix, base64url JSON, full round trip, damaged data, wrong version, bad port, short fingerprint, bad secret and bad code. |
| Permissions | Read-only set, everything set, JSON round trip, unknown entries. |
| Byte ranges | Normal, open ended, suffix and clipped ranges. Missing, malformed and unsatisfiable ranges. ETag build and match, including weak and list forms. |
| File types | Kind detection, preview kind (MKV is not internal preview, HTML and SVG are code preview, APK and EXE are none), thumbnail support, MIME for preview, recovery hints. |
| mDNS codec | Query round trip, response with service details, DNS safe labels, address classification for LAN, Tailscale and link-local. |
| Transfer manager | Start, progress, speed sample, completion, events, fail all. |
| SQLite store | Settings, device store with hashed token and permissions, logs ordering and bounds, transfer history, index cache. |
| Authentication | Token hash check, bad token, null token, revoked device (unit level), pairing session single use and expiry. |

### Integration (`tests/integration/server_flow_test.dart`)

Runs the full server stack: real HTTPS server, real WebSocket, real filesystem
watcher, real SQLite in memory. Covers public info and health, the pairing
flow with approve and reject, listing, search, meta, pagination, download
streams with Range, preview rules, WebSocket hello, file changes and folder
switch, resumable uploads with permissions, mutations with permissions,
revocation closing the socket, and server restart with paired devices.

### Security (`tests/security/security_test.dart`)

| Area | Checks |
| --- | --- |
| Certificate pinning | Wrong fingerprint is rejected with `certificate_mismatch`. Correct fingerprint works. A plain `HttpClient` rejects the self-signed certificate (no global bypass). Invalid fingerprint format is an argument error. |
| Authentication | No token, forged token, revoked device, removed device. Read-only devices cannot create, rename, delete or upload. Admin endpoints need the secret. |
| Pairing abuse | 12 wrong secrets are rejected, the next request is rate limited. A consumed session cannot be used again. An expired session is rejected. |
| Path safety over HTTPS | Traversal, absolute paths, drive letters, UNC, ADS, reserved names and staging paths return `path_rejected` for meta, list, delete and upload init. Staging folder is not listed or searched. A Windows junction to an outside folder is ignored by the index and refused for list, meta, download and upload. HTML and SVG previews are `text/plain`. |
| Upload limits | Size over the limit returns `payload_too_large`. Uploads switch off returns `forbidden`. |
| Logs | Activity and server logs contain no pairing secret, pairing code, device token or admin secret. |

The junction test runs only on Windows. On other systems it returns early.

### Performance (`tests/performance/performance_test.dart`)

Thresholds for a normal development machine. CI runners can be slower; the
limits are generous on purpose.

| Check | Limit |
| --- | --- |
| Index 20,000 entries | under 2 s |
| Children of one folder in the 20,000 index | under 500 ms |
| Search in the 20,000 index | under 1 s |
| Recent 30 files in the 20,000 index | under 500 ms |
| Reconcile 5,000 entries with one change | under 1.5 s |
| SQLite index write of 5,000 entries | under 5 s |
| SQLite index read of 5,000 entries | under 3 s |
| Real folder scan of 300 files | under 5 s |

## What tests do not cover

- The Flutter user interfaces of both apps are not widget tested.
- No test runs on a real Android device or emulator. The Android APK build is a
  compile check. Device behavior must be checked by hand with the scenario in
  [ACCEPTANCE_TEST.md](ACCEPTANCE_TEST.md).
- The Windows desktop build and the installer are verified by CI, not by the
  tests in this folder.
- Real network interruptions, Wi-Fi changes and Tailscale behavior need a
  manual check with two devices.

## Manual check list for error messages

| Situation | Expected message or behavior |
| --- | --- |
| Wrong Wi-Fi or computer off | Connection error with a hint to check sharing and the same Wi-Fi. Retry button. |
| Computer certificate changed | Certificate mismatch error. Android does not connect. Hint to pair again only if the change is trusted. |
| Pairing QR expired | "Create a new pairing QR code on the computer and scan it again." |
| Pairing rejected | "The computer owner rejected the request." |
| Device revoked | Connection closes. Android shows that the computer removed access. |
| No permission | Action is blocked with a message to enable the permission on the computer. |
| File is open in another program | "Another program is using this file. Close it on the computer and try again." |
| Shared folder missing | Folder not available notice on both apps. |
| Disk full during upload | Upload fails with an error. Partial file is removed. |
| Download interrupted | Download can be resumed from the saved offset. |
| App closed during download | Task stays in history and can be resumed. |
| Shared folder switched | Android refreshes and shows the new folder. |
