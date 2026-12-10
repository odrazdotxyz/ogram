#!/bin/sh
# The Kotlin tests on the test emulator. Each permission state needs a fresh
# install (permissions only grow within one run), so each class runs alone.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tool/env.sh"
cd "$root/android"
export ANDROID_SERIAL=${ANDROID_SERIAL:-emulator-5580}
for class in KeystoreSecretsTest MediaDeniedTest MediaLimitedTest MediaBridgeTest MediaTrashTest LauncherIconTest; do
  echo "== $class"
  ./gradlew -q connectedDebugAndroidTest \
    -Pandroid.testInstrumentationRunnerArguments.class="xyz.odraz.ogram.$class"
done
echo "all Kotlin tests passed"
