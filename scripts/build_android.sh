#!/usr/bin/env bash
# Builds the Android APK and App Bundle.
# Without apps/android/android/key.properties the build uses the debug key and
# is a DEVELOPMENT ARTIFACT. Do not upload it to a store.
set -euo pipefail

export PATH="${FLUTTER_BIN:-/d/flutter/bin}:$PATH"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/apps/android"

flutter pub get
flutter analyze --fatal-infos
flutter build apk --release
flutter build appbundle --release

OUT="$ROOT/dist/android"
mkdir -p "$OUT"
cp build/app/outputs/flutter-apk/app-release.apk "$OUT/ZENIQ-Drive-Android.apk"
cp build/app/outputs/bundle/release/app-release.aab "$OUT/ZENIQ-Drive-Android.aab"
if [ -f android/key.properties ]; then
  echo "Signed with the release key." > "$OUT/SIGNING.txt"
else
  echo "DEVELOPMENT ARTIFACT: signed with the debug key." > "$OUT/SIGNING.txt"
fi

ls -lh "$OUT"
