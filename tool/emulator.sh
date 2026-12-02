#!/bin/sh
# Starts (or stops) the test emulator "ogram-api35", created once from the
# Android 35 image. It never touches other AVDs.
#   tool/emulator.sh start   # create if missing, boot headless, wait until ready
#   tool/emulator.sh stop
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tool/env.sh"
name=ogram-api35
image="system-images;android-35;google_apis_playstore;x86_64"
avdmanager="$ANDROID_HOME/cmdline-tools/latest/bin/avdmanager"
emulator="$ANDROID_HOME/emulator/emulator"
case "${1:-start}" in
start)
  if ! "$emulator" -list-avds | grep -qx "$name"; then
    echo no | "$avdmanager" create avd -n "$name" -k "$image" -d pixel_6 >/dev/null
  fi
  if ! adb devices | grep -q '^emulator-5580'; then
    nohup "$emulator" -avd "$name" -port 5580 -no-window -no-audio -no-snapshot -no-boot-anim \
      >"${TMPDIR:-/tmp}/ogram-emulator.log" 2>&1 &
  fi
  adb -s emulator-5580 wait-for-device
  until [ "$(adb -s emulator-5580 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do sleep 2; done
  echo "emulator-5580 ($name) is ready"
  ;;
stop)
  adb -s emulator-5580 emu kill >/dev/null 2>&1 || true
  ;;
esac
