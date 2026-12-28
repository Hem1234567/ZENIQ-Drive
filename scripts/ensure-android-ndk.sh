#!/usr/bin/env bash
set -euo pipefail

# Match flutter.ndkVersion in the pinned Flutter SDK.
version=28.2.13676358
ndk="$ANDROID_HOME/ndk/$version"
ready() {
  [[ -f "$ndk/source.properties" && -x "$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" ]] &&
    grep -Fxq "Pkg.Revision = $version" "$ndk/source.properties"
}

if ready; then exit 0; fi
for attempt in 1 2 3; do
  # Isolate the SDK download cache so retries cannot reuse a truncated ZIP.
  export ANDROID_USER_HOME="$(mktemp -d)"
  if "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" --sdk_root="$ANDROID_HOME" "ndk;$version" && ready; then
    exit 0
  fi
  echo "::warning::NDK installation attempt $attempt failed"
  if (( attempt < 3 )); then sleep $((attempt * 10)); fi
done
echo "::error::Android NDK $version is missing or incomplete"
exit 1
