#!/usr/bin/env bash
# Runs the local checks that CI also runs: format, analyze and all tests.
# Usage: bash scripts/run_checks.sh
set -euo pipefail

export PATH="${FLUTTER_BIN:-/d/flutter/bin}:$PATH"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "== Format check =="
dart format --output=none --set-exit-if-changed packages tests apps/windows/lib apps/android/lib

echo "== Analyze packages =="
for pkg in shared_core authentication file_management file_transfer local_store device_discovery network_core secure_storage shared_ui; do
  echo "-- packages/$pkg"
  (cd "packages/$pkg" && flutter pub get >/dev/null && flutter analyze --fatal-infos)
done

echo "== Analyze apps =="
(cd apps/windows && flutter pub get >/dev/null && flutter analyze --fatal-infos)
(cd apps/android && flutter pub get >/dev/null && flutter analyze --fatal-infos)

echo "== Analyze and run tests =="
(cd tests && dart pub get >/dev/null && dart analyze --fatal-infos)
(cd tests && dart test unit integration security performance)

echo "All checks passed."
