# End-to-end acceptance scenario

Use one Windows 10 or 11 computer and one Android 10+ phone on the same Wi-Fi.
Both apps must be built from this project.

Status legend: **[ ]** not done yet, **[x]** done.

## Setup

- [ ] 1. Install the Windows app with `ZENIQ-Drive-Windows-Setup.exe`, or
  extract `ZENIQ-Drive-Windows-Portable.zip` and start
  `zeniq_drive_windows.exe`.
- [ ] 2. Windows shows the Dashboard. Sharing is on. The address, port and
  fingerprint are shown.
- [ ] 3. On **Shared Folder**, choose **Change folder** and select a test folder
  with a few subfolders, a photo, a PDF, a text file and a video file. Confirm
  the folder is shown and the counts match Explorer.
- [ ] 4. Install `ZENIQ-Drive-Android.apk` on the phone and open it. The
  welcome screen is shown. Android asks for camera permission only when you
  start the QR scanner.

## Pairing

- [ ] 5. On Windows, open **Connection** and choose **Show QR code**. A QR
  code, a 6 digit code and a countdown appear.
- [ ] 6. On Android, choose **Scan QR code** and scan the code. Android shows a
  "waiting for approval" state. Windows shows a pairing request with the phone
  name and IP.
- [ ] 7. Choose **Approve** on Windows. Android connects and shows the Home
  dashboard with recent files and favourites.
- [ ] 8. On Windows, **Connected Devices** lists the phone as Online with
  "Read only".
- [ ] 9. Try the QR code a second time with another scan or an old code.
  Android reports that the code is expired or not valid. No second device is
  paired.

## Browsing and previews

- [ ] 10. On Android, open **Files**. The shared folder appears as the root.
  Open subfolders with the breadcrumb. Switch between list and grid view.
  Sort by name, date, size and kind. Use the filter.
- [ ] 11. Search for part of a file name. Results appear. Open a result.
- [ ] 12. Select several files with the multi-select mode. The action bar
  shows download, favourite and delete (delete is disabled without
  permission).
- [ ] 13. Preview the photo (pinch to zoom), the PDF (scroll pages), the text
  file (text view) and the video (play, pause, seek). Audio plays if present.
- [ ] 14. Rename a `.html` file to be sure it is shown as text or not
  previewable, not as a web page. An APK or EXE shows "Open with another app"
  and is never run automatically.

## Transfers and offline use

- [ ] 15. Download one file and a folder of files. The transfer shows progress
  and speed on Android and on the Windows **File Transfers** page.
- [ ] 16. Pause a large download, then resume. The download continues from the
  saved position. Wait for "Completed".
- [ ] 17. Enable "Keep offline copy" (or open the file offline). Stop sharing
  on Windows. The offline copy still opens on Android.
- [ ] 18. Start sharing again. Android reconnects automatically within a few
  seconds and the live file list updates again.
- [ ] 19. Turn Wi-Fi off on the phone. Android shows a connection error with a
  hint. Turn Wi-Fi on. Android reconnects.

## Permissions and changes

- [ ] 20. On Windows, **Connected Devices > Permissions**, enable Upload,
  Create folders, Rename, Move and Delete. Turn on **Allow uploads from
  Android** in **Settings**. On Android, reconnect if needed.
- [ ] 21. Upload a file from Android. It appears in the shared folder on
  Windows, and the uploads count on the Dashboard changes. Create a folder,
  rename a file, move a file and delete a file from Android. Check each change
  in Explorer on Windows.
- [ ] 22. With the Android app open on a folder, create a file on Windows in
  Explorer. The Android list updates within a few seconds without a manual
  refresh.
- [ ] 23. Change permissions back to read-only. Android can no longer upload
  or change files; a clear message is shown.

## Security and recovery

- [ ] 24. On Windows, rename the phone and check that Android shows the new
  name on the next connect. Choose **Disconnect**; the phone reconnects.
  Choose **Revoke access**; the phone is disconnected at once and cannot
  reconnect. Choose **Restore access**; the phone reconnects.
- [ ] 25. Choose **Remove all** (or remove the device). Android shows that
  access was removed and needs a new QR pairing. Pair again to confirm.

## Optional checks

- [ ] Lock the phone during an upload and unlock it. The upload resumes or can
  be retried.
- [ ] Switch the shared folder on Windows while Android is browsing. Android
  shows the new folder.
- [ ] Install Tailscale on both devices, connect from mobile data, and use the
  100.x address from Windows **Connection**.
- [ ] Open Windows **Activity Logs** and confirm that no pairing code, token or
  secret text appears.
- [ ] Close the Windows window with **Close to tray** on. The app stays in the
  tray, sharing continues, and Android stays connected. Quit from the tray; the
  Android connection drops.
- [ ] Reboot Windows with **Start with Windows** on. ZENIQ Drive starts and
  shares automatically.
