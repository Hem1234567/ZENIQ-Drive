# ZENIQ Drive 1.0.0 completion report

Date: 2026-12-28

## What is in the repository

| Area | State |
| --- | --- |
| `packages/` (9 packages) | Written. Analyzer clean with `--fatal-infos`. |
| `apps/windows` | Written: controller, services, tray, window, 8 pages, mDNS, SQLite, firewall helper, Start with Windows. Analyzer clean. Local build blocked by missing C++ tools (see below). |
| `apps/android` | Written. Analyzer clean. APK and AAB built. |
| `tests/` | Unit, integration, security and performance suites. 61 tests, all pass. |
| `.github/workflows` | `ci.yml` and `release.yml` for format, analyze, tests, Android, Windows, installer and release with checksums. Not run on GitHub yet. |
| `installers/windows` | Inno Setup script. Not compiled locally. |
| `scripts/` | `run_checks.sh`, `build_android.sh`, `build_windows.ps1`, `make_checksums.sh`. |
| `docs/` | Architecture, API, build and release, testing, acceptance scenario, this report. |
| Root files | README, SECURITY, CHANGELOG, LICENSE, .gitignore. |

## Checks that ran on this computer

| Check | Result |
| --- | --- |
| `dart format --output=none --set-exit-if-changed packages tests apps/windows/lib apps/android/lib` | Pass, 0 files need changes. |
| `flutter analyze --fatal-infos` in each of the 9 packages | Pass, no issues. |
| `flutter analyze --fatal-infos` in `apps/android` | Pass, no issues. |
| `flutter analyze --fatal-infos` in `apps/windows` | Pass, no issues. |
| `dart analyze --fatal-infos` in `tests` | Pass, no issues. |
| `dart test unit integration security performance` | Pass, 61 tests. |
| Android APK release build | Built: `dist/android/ZENIQ-Drive-Android.apk` (120,491,776 bytes). |
| Android App Bundle release build | Built: `dist/android/ZENIQ-Drive-Android.aab` (84,483,044 bytes). |
| APK package check (`aapt dump badging`) | `com.zeniqdrive.drive`, version 1.0.0 (1), minSdk 29, targetSdk 36, label "ZENIQ Drive". |
| `SHA256SUMS.txt` check | Matches. |

The Android builds are **development artifacts**: they are signed with the
debug key because no release key was configured.

### Android build notes

- `apps/android/android/gradle.properties` was changed to use 3 GB for Gradle
  (the template value was 8 GB, which is too much for an 8 GB machine) and
  `kotlin.incremental=false`. Kotlin incremental caches failed on Windows when
  the project (drive D:) and the pub cache (drive C:) are on different drives.
- With those settings, `gradlew assembleRelease` and `gradlew bundleRelease`
  both finished with `BUILD SUCCESSFUL`.

## Not verified on this computer

| Item | Why | How it is covered |
| --- | --- | --- |
| Windows desktop build (`flutter build windows --release`) | The installed Visual Studio Build Tools 2019 has no MSVC C++ workload, Windows SDK or CMake. | `ci.yml` job `windows` builds on `windows-latest` and runs `flutter analyze --fatal-infos` first. |
| Windows installer (`ZENIQ-Drive-Windows-Setup.exe`) | Needs the Windows release build and Inno Setup. | `ci.yml` builds it with ISCC. Script checked by reading only. |
| CI workflows | No GitHub run was done from this computer. | YAML files are in `.github/workflows/`. |
| Release signing | No key store is in the repository (on purpose). | Secrets-driven steps in `ci.yml` and `release.yml`. |
| Android app on a real phone or emulator | No device was connected for this work. | Build is a compile check. Manual steps are in `ACCEPTANCE_TEST.md`. |
| Windows app at runtime | The app could not be built locally. | Same as above. |
| End-to-end acceptance scenario (25 steps) | Needs the Windows app and an Android device. | Checklist with boxes in `ACCEPTANCE_TEST.md`. |

## Local outputs

`dist/android/`:

- `ZENIQ-Drive-Android.apk`
- `ZENIQ-Drive-Android.aab`
- `SIGNING.txt` (states "DEVELOPMENT ARTIFACT: signed with the debug key.")
- `SHA256SUMS.txt`

Windows outputs are produced by CI or by
`powershell -ExecutionPolicy Bypass -File scripts\build_windows.ps1` on a
machine with the C++ workload and Inno Setup.
