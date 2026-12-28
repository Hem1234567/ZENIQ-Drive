# ZENIQ Drive Security

## Reporting a problem

Do not open a public issue for a security problem. Send a private report to the
repository owner with:

- the affected version,
- the steps to reproduce,
- what an attacker can do.

## Security model

### Network

- The Windows app runs an HTTPS server with a self-signed certificate on the
  port you choose (default 47821). It is meant for trusted local networks and
  private VPNs.
- Do not forward this port on a router and do not expose it to the internet.
- The server answers WebSocket upgrades on the same port. A WebSocket
  connection must send `Authorization: Bearer <device token>`.
- The admin API works only from loopback addresses and needs the random admin
  secret that the app creates at each start. It is disabled when the secret is
  missing.

### Identity and certificate pinning

- On first start the app creates an EC P-256 key and a self-signed certificate
  and keeps them in the app data folder (`identity/cert.pem` and `key.pem`).
- The fingerprint is the lower-case hex SHA-256 of the DER certificate.
- The pairing QR code carries this fingerprint. Android pins it with a
  certificate callback that is scoped to one `HttpClient` instance. The client
  rejects any other certificate, including valid public certificates.
- No code in the project sets a global certificate bypass.
- When a saved computer presents a different certificate at a known address,
  Android stops and shows a clear error. It does not trust the new certificate
  automatically.
- Manual connection first reads `/api/v1/info` without a token and compares the
  certificate fingerprint of that connection with the fingerprint inside
  `/info`. Later calls pin that fingerprint. `GET /info` never returns secrets
  or tokens.

### Pairing

- The owner starts a pairing window on the computer. It contains a random
  single-use secret (32 bytes) and a 6 digit code, both valid for 5 minutes.
- The first accepted request consumes the session. Other devices cannot use
  the same secret or code.
- A request waits at most 3 minutes for the owner. The owner must approve it
  explicitly. Rejected and expired requests get no token.
- Pairing attempts are limited to 12 per minute per address, with a 5 minute
  lockout. Token failures are limited to 30 per minute per address.
- New devices get read-only access: browse, preview and download.

### Tokens and devices

- Device tokens look like `zq.<deviceId>.<secret>` where the secret is 32
  random bytes.
- The database stores only SHA-256(secret). The token itself is shown once to
  the device during pairing.
- On Android the token is stored in secure storage (Android Keystore backed).
- Every authenticated request loads the device record, compares the token hash
  in constant time, and rejects revoked devices with `device_revoked`.
- Revoking a device closes its WebSocket at once with a final `revoked`
  message. Removing a device deletes the record and its token hash.
- The owner can change permissions for each device at any time. Changes apply
  to the next request or WebSocket action.

### File access

- Only the chosen shared folder is served. Every path from a client is
  validated before use:
  - no absolute paths, drive letters, UNC paths or colons (alternate data
    streams),
  - no `..`, empty segments, control characters, trailing dots or spaces,
  - no Windows reserved names (`CON`, `NUL`, `COM1`, `LPT1` and others),
  - the internal staging folder `.zeniq-tmp` cannot be addressed or listed.
- Symlinks are rejected. Junctions, mount points and other reparse points are
  detected on Windows, and a link that leaves the shared folder is refused.
- Downloads, previews and thumbnails re-check the folder generation. A folder
  switch stops streams from the old folder.
- Previews serve only safe types inline. HTML, SVG and scripts are sent as
  `text/plain`. APK, EXE and other active or unknown types are refused for
  preview. Android never executes or renders HTML, SVG, APK or EXE inline.
- Downloads support `Range`. Files are streamed; they are not loaded into
  memory.
- Uploads need the upload permission and the uploads switch on the computer.
  Bytes go to `.zeniq-tmp/uploads/<id>.part` inside the shared folder. A
  finished upload is moved into place with an atomic rename. The size limit is
  checked at init and while data arrives, and the staging folder is cleaned up.
- File operations check the matching permission: create folder, rename, move
  and delete. Delete follows the same path rules as every other call.

### Limits and abuse

- JSON bodies are limited to 64 KiB. Text previews are limited to 512 KiB.
  Thumbnails are limited to 25 MiB source images.
- Request rate limits exist for pairing, pairing polling and token failures.
- Uploads have a configurable maximum size (default 8 GiB in the protocol,
  2048 MB in the app setting).

### What is never logged

- Pairing secrets and codes, device tokens, admin secret, private keys and
  file contents are never written to the activity log.
- The server log records methods and paths, device ids and error codes.
- Android logs do not contain tokens or file contents.
- Android 13+ blocks screenshots of preview screens where the app sets the
  secure flag. Android 12+ limits clipboard access to the app in focus.

### Privacy

- No ads, no analytics, no crash reporting SDK, no telemetry, no cloud sync.
- The app makes no outbound connections except:
  - Android: the connection to the paired computer, and mDNS queries on the
    local network.
  - Windows: mDNS announcements on the local network.

## Hardening tips

- Keep **Allow uploads from Android** off unless you need it.
- Give a device write permissions only when it needs them.
- Revoke or remove a device as soon as you stop using it.
- Use a private VPN such as Tailscale for connections outside your home Wi-Fi.
- Do not share a whole drive, the Windows folder or your whole user profile. The
  app blocks or warns about these folders.
- The uninstaller does not delete the app data folder (settings, device
  records, activity logs, certificate). Delete `%APPDATA%\com.zeniqdrive\zeniq_drive_windows`
  manually if you want a clean start. Pairings on Android devices must then be
  removed in the app.
