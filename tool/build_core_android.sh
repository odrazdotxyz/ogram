#!/bin/sh
# Binds the Go core (core/mobile) into android/app/libs/ogramcore.aar, which the
# app's Gradle build includes. Needs Go, a JDK and the Android SDK with an NDK.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tool/env.sh"
if [ -z "${ANDROID_NDK_HOME:-}" ]; then
  ANDROID_NDK_HOME=$(ls -d "$ANDROID_HOME"/ndk/* 2>/dev/null | sort -V | tail -1)
  export ANDROID_NDK_HOME
fi
[ -d "${ANDROID_NDK_HOME:-}" ] || { echo "no Android NDK found (set ANDROID_NDK_HOME)" >&2; exit 1; }
cd "$root/core"
GOBIN="$root/build/go-bin" go install golang.org/x/mobile/cmd/gomobile golang.org/x/mobile/cmd/gobind
PATH="$root/build/go-bin:$PATH"
mkdir -p "$root/android/app/libs"
gomobile bind -target=android -androidapi 30 -javapkg xyz.odraz.ogram.core \
  -o "$root/android/app/libs/ogramcore.aar" ./mobile
echo "built android/app/libs/ogramcore.aar"
