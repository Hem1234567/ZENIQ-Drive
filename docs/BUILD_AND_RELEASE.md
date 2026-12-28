# Build and release

## Tools

| Tool | Version | Notes |
| --- | --- | --- |
| Flutter | 3.47.9 (stable) | Dart 3.13.7 comes with it. |
| Visual Studio | 2022 Build Tools | Workload **Desktop development with C++**: MSVC, Windows 10/11 SDK, CMake. |
| Android SDK | Platform 36, build-tools 36.0.0 | Set `ANDROID_HOME` or let Flutter find it. |
| JDK | 17 or newer | Used by Gradle. |
| Inno Setup | 6 | Only for the Windows installer. |

## Dependencies

All dependency versions are pinned in each `pubspec.yaml`. Lock files are
committed. Do not run `flutter pub upgrade` for a release without testing.

## Local builds

### Android

```bash
bash scripts/build_android.sh
```

Outputs go to `dist/android/`:

- `ZENIQ-Drive-Android.apk`
- `ZENIQ-Drive-Android.aab`
- `SIGNING.txt`

### Windows

From PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build_windows.ps1
```

Outputs go to `dist/windows/`:

- `ZENIQ-Drive-Windows-Portable.zip`
- `ZENIQ-Drive-Windows-Setup.exe` (when Inno Setup is installed)

The Inno Setup script is `installers/windows/zeniq_drive.iss`. It packages
`apps/windows/build/windows/x64/runner/Release`. The installer needs admin
rights because it writes to `Program Files`. It adds Start menu and optional
desktop shortcuts and an uninstall entry. It does not add a startup entry; the
app has a **Start with Windows** switch in its settings (per-user registry).

### Checksums

```bash
bash scripts/make_checksums.sh dist
```

Writes `dist/SHA256SUMS.txt`.

## Signing

No signing keys are in the repository. `.gitignore` excludes key stores,
`key.properties` and key files.

### Android release signing

Create a key store once (outside the repository):

```bash
keytool -genkey -v -keystore zeniq-release.jks -keyalg RSA -keysize 2048 \
  -validity 10000 -alias zeniq
```

Add these GitHub Secrets:

| Secret | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Base64 of `zeniq-release.jks` |
| `ANDROID_KEYSTORE_PASSWORD` | Key store password |
| `ANDROID_KEY_ALIAS` | `zeniq` |
| `ANDROID_KEY_PASSWORD` | Key password |

For a local signed build, create `apps/android/android/key.properties`:

```
storeFile=release-keystore.jks
storePassword=...
keyAlias=zeniq
keyPassword=...
```

and copy the key store to `apps/android/android/release-keystore.jks`. Both
files are ignored by git.

When `key.properties` is missing, the release build uses the debug key. It is
a **development artifact**. CI records this in `SIGNING.txt` and the release
notes warn about it.

### Windows signing

The Windows artifacts are not code signed by this project. Sign the setup and
the executable with your own certificate tool (for example `signtool`) after
the build if you distribute them publicly. Unsigned builds can show a
SmartScreen warning.

## CI workflows

### `.github/workflows/ci.yml`

Runs on pushes to `main`, pull requests to `main`, tags and manual runs.

1. **format**: `dart format --output=none --set-exit-if-changed` for packages,
   tests and both app `lib` folders.
2. **packages**: for each package, `flutter pub get` and
   `flutter analyze --fatal-infos`.
3. **tests**: `dart analyze --fatal-infos` in `tests/`, then all four test
   suites. Test output is uploaded as an artifact.
4. **android**: sets up JDK 17, optional signing from secrets, analyzes, builds
   the APK and the AAB, and uploads `ZENIQ-Drive-Android.apk` and
   `ZENIQ-Drive-Android.aab` with `SIGNING.txt`.
5. **windows**: builds the Windows release, zips the portable app, installs
   Inno Setup, builds the installer, and uploads
   `ZENIQ-Drive-Windows-Setup.exe`, `ZENIQ-Drive-Windows-Portable.zip` and
   `BUILD-INFO.txt`.

The workflow never uses `continue-on-error` and never disables a test.

### `.github/workflows/release.yml`

Runs on tags `v*` and manual runs. Builds Android and Windows, collects the
files, creates `ZENIQ-Drive-Source.zip` from the tag, writes `SHA256SUMS.txt`
and publishes a GitHub release with all files:

- `ZENIQ-Drive-Windows-Setup.exe`
- `ZENIQ-Drive-Windows-Portable.zip`
- `ZENIQ-Drive-Android.apk`
- `ZENIQ-Drive-Android.aab`
- `ZENIQ-Drive-Source.zip`
- `SHA256SUMS.txt`

To make a release:

```bash
git tag v1.0.0
git push origin v1.0.0
```

Check `SHA256SUMS.txt` after download:

```bash
sha256sum -c SHA256SUMS.txt
```

## Version numbers

- App version: `version:` in `apps/android/pubspec.yaml` and
  `apps/windows/pubspec.yaml`.
- Protocol version: `ZeniqProtocol.apiVersion` in
  `packages/shared_core/lib/src/protocol.dart`.
- Server version string: `ZeniqProtocol.serverVersion`.

Keep them in step and add an entry to `CHANGELOG.md`.
