# API reference (v1)

Base path: `/api/v1`. Transport: HTTPS on the sharing port (default 47821).
All JSON responses use `application/json; charset=utf-8`.

Errors have this shape:

```json
{
  "error": {
    "code": "path_rejected",
    "message": "The requested path is not allowed: ..."
  }
}
```

Messages are safe to show to a user. Technical details stay in server logs.

## Authentication

- Public endpoints: `/info`, `/health`, `/pair/request`, `/pair/status/<id>`.
- All file and upload endpoints need `Authorization: Bearer <token>`.
- The WebSocket `/ws` needs the same header during the upgrade.
- Admin endpoints need the header `x-zeniq-admin: <secret>` and work only from
  loopback addresses.

Error codes: `unauthorized`, `forbidden`, `not_found`, `conflict`,
`invalid_request`, `payload_too_large`, `range_not_satisfiable`,
`rate_limited`, `pairing_expired`, `pairing_invalid`, `pairing_rejected`,
`device_revoked`, `unsupported_media`, `not_shared_folder`, `path_rejected`,
`file_locked`, `internal_error`, `network_error`, `server_unavailable`,
`certificate_mismatch`, `timeout`, `cancelled`.

## Public endpoints

| Method | Path | Description |
| --- | --- | --- |
| GET | `/info` | Server identity. `serverId`, `name`, `platform`, `fingerprint`, `apiVersion`, `serverVersion`, `sharedFolderName`, `uploadsEnabled`, `revision`. With a valid bearer token it also returns `pairedDeviceId` and `permissions`. |
| GET | `/health` | `{ "ok": true }`. |

### Pairing

| Method | Path | Body / Query | Description |
| --- | --- | --- | --- |
| POST | `/pair/request` | `{ "secret": "...", "code": "123456", "deviceName": "...", "deviceType": "phone", "platform": "android" }` | Starts a pairing request. Send the secret or the 6 digit code. Returns `requestId`, `pollKey`, `expiresAt`. Rate limited. |
| GET | `/pair/status/<requestId>?pollKey=...` | | Returns `state` (`pending`, `approved`, `rejected`, `expired`), and `grant` when approved. |

The grant contains `deviceId`, `token`, `serverId`, `serverName`,
`fingerprint`, `sharedFolderName` and `permissions`.

### Account

| Method | Path | Description |
| --- | --- | --- |
| GET | `/auth/verify` | Checks the token. Returns `ServerInfo` with `pairedDeviceId` and `permissions`. |

## Folder and files

| Method | Path | Permission | Description |
| --- | --- | --- | --- |
| GET | `/folder` | browse | Current folder: `name`, `available`, `fileCount`, `folderCount`, `totalSize`, `revision`. |
| GET | `/files/list?path=&offset=&limit=&sort=&descending=&kind=` | browse | One page of a folder. `sort`: `name`, `modified`, `size`, `kind`. `limit`: 1 to 500. Returns `ListPage`. |
| GET | `/files/search?q=&kind=&offset=&limit=` | browse | Searches names across the folder. `limit`: 1 to 200. Returns `ListPage`. |
| GET | `/files/meta?path=` | browse | One entry. Returns `FileEntry`. |
| GET | `/files/recent?limit=` | browse | Recently modified files. `limit`: 1 to 100. Returns `entries` and `revision`. |
| GET | `/files/thumbnail?path=` | preview | Small preview image for supported raster images up to 25 MiB. |
| GET | `/files/preview?path=` | preview | Inline preview. Safe types only. HTML, SVG and scripts are sent as `text/plain`. Other active types return `415 unsupported_media`. Supports `Range`. |
| GET | `/files/download?path=` | download | File stream. Supports `Range`, `If-None-Match` and ETag. Returns `200`, `206`, `304` or `416`. |
| POST | `/files/folder` | create_folder | Body `{ "path": "parent", "name": "New folder" }`. Returns the new `FileEntry`. |
| POST | `/files/rename` | rename | Body `{ "path": "a/b.txt", "newName": "c.txt" }`. Returns the `FileEntry`. |
| POST | `/files/move` | move | Body `{ "path": "a/b.txt", "destinationDir": "x" }`. Returns the `FileEntry`. |
| DELETE | `/files?path=&recursive=true` | delete | Deletes a file or folder. |

`FileEntry` fields: `path`, `name`, `isDirectory`, `size`, `modified`,
`mimeType`, `extension`, `kind`.

`path` values are POSIX style relative paths from the shared folder root.
Empty means the root.

## Uploads

Requires the `upload` permission and the uploads switch on the computer.

| Method | Path | Description |
| --- | --- | --- |
| POST | `/uploads/init` | Body `{ "path": "docs/file.pdf", "size": 12345, "overwrite": false }`. Returns `uploadId`, `offset` (resume point) and `totalSize`. |
| PUT | `/uploads/<id>?offset=<n>` | Sends bytes at offset `n`. `Content-Length` is required. Returns `received` and `totalSize`. |
| GET | `/uploads/<id>` | Upload status: `received`, `totalSize`, `completed`. |
| POST | `/uploads/<id>/complete` | Verifies the size and moves the file into place. Returns the `FileEntry`. |
| DELETE | `/uploads/<id>` | Cancels the upload and removes the partial file. |

Files larger than the upload limit are refused with `413 payload_too_large`.

## WebSocket

`GET /api/v1/ws` with `Authorization: Bearer <token>`.

Server messages (JSON text):

| Type | Payload |
| --- | --- |
| `hello` | `deviceId`, `serverId`, `revision`, server time. |
| `file_changes` | `events`: list of `{ "type": "created|modified|deleted|renamed|moved|folder_created|folder_deleted|folder_renamed|folder_moved|resync", "path": "...", "oldPath": "...", "isDirectory": bool, "time": "..." }`, and `revision`. |
| `folder_changed` | `notice`: `{ "reason": "switched|removed|...", "folderName": "...", "available": bool, "revision": n }`. |
| `presence` | `connectedDevices`, `revision`. |
| `transfer` | `transfer`: `TransferSnapshot`. |
| `revoked` | `message`. The socket closes with code 4001. |
| `ping` | Keepalive. Client answers `{"type":"pong"}`. |

## Admin endpoints (loopback only)

Header: `x-zeniq-admin: <secret>`. From a non-loopback address the server
answers `404`. Without the correct secret it answers `403`.

| Method | Path | Description |
| --- | --- | --- |
| GET | `/admin/devices` | List paired devices. |
| DELETE | `/admin/devices` | Remove all paired devices and close their sessions. |
| GET | `/admin/devices/<id>` | One device. |
| PATCH | `/admin/devices/<id>` | Body `{ "name": "...", "permissions": [...] }`. |
| DELETE | `/admin/devices/<id>` | Remove a device. |
| POST | `/admin/devices/<id>/revoke` | Revoke access. Body `{ "remove": false }` to also delete the record. |
| GET | `/admin/pairing/pending` | Pending pairing requests. |
| POST | `/admin/pairing/<id>/approve` | Approve. Body `{ "permissions": [...] }` (optional). |
| POST | `/admin/pairing/<id>/reject` | Reject. |
