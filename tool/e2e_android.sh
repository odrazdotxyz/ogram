#!/bin/sh
# End to end on the emulator against a throwaway Nextcloud:
#   cd ../archive-companion && eval "$(testenv/seed.sh nextcloud)" && cd -
#   tool/build_core_android.sh && tool/emulator.sh start && tool/e2e_android.sh
#   tool/e2e_android.sh screens   # a walk through the screens, screenshots into
#                                 # SCREENSHOTS_DIR (default build/screenshots)
# It puts two pictures on the server only (the test deletes one), two on the emulator's camera folder
# with a portrait photo (stored landscape, EXIF orientation 6) and a 3 s portrait
# video (stored landscape, rotation 90); it needs ImageMagick, Pillow and ffmpeg,
# grants the photo permission, runs integration_test/ and cleans up.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tool/env.sh"
: "${ODRAZ_TEST_NEXTCLOUD_URL:?eval \"\$(../archive-companion/testenv/seed.sh nextcloud)\" first}"
# It deletes /Photos and /.odraz on that server: only a throwaway one on this
# machine (archive-companion/testenv) is accepted.
case "$ODRAZ_TEST_NEXTCLOUD_URL" in
http://localhost:*|http://127.0.0.1:*) ;;
*) echo "refusing $ODRAZ_TEST_NEXTCLOUD_URL: only a test server on localhost" >&2; exit 2 ;;
esac
dev=emulator-5580
host_url=$ODRAZ_TEST_NEXTCLOUD_URL
# The emulator reaches this machine's port through adb reverse, as localhost:
# Nextcloud trusts that name, not 10.0.2.2.
port=$(echo "$host_url" | sed -E 's#.*:([0-9]+).*#\1#')
emu_url=$host_url
user=$ODRAZ_TEST_NEXTCLOUD_USER
dav="$host_url/remote.php/dav/files/$user"
work=$(mktemp -d)
cleanup() {
  adb -s $dev reverse --remove "tcp:$port" >/dev/null 2>&1 || true
  for d in Photos .odraz; do
    curl -s -o /dev/null -u "$user:$ODRAZ_TEST_NEXTCLOUD_PASSWORD" -X DELETE "$dav/$d" || true
  done
  adb -s $dev shell rm -f /sdcard/DCIM/Camera/ogram-e2e-phone-1.jpg /sdcard/DCIM/Camera/ogram-e2e-phone-2.jpg \
    /sdcard/DCIM/Camera/ogram-e2e-portrait.jpg /sdcard/DCIM/Camera/ogram-e2e-clip.mp4 || true
  adb -s $dev shell content call --method scan_volume --uri content://media --arg external_primary >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

for n in phone-1:tomato phone-2:steelblue server:seagreen server-2:orchid; do
  magick -size 640x480 "xc:${n#*:}" -gravity center -pointsize 48 -annotate 0 "${n%%:*}" "$work/ogram-e2e-${n%%:*}.jpg"
done
# 640 x 480 pixels as stored, shown 480 x 640: EXIF orientation 6 (right-top).
# (magick writes no EXIF for a new picture, so Pillow sets the tag.)
magick -size 640x480 xc:goldenrod -gravity center -pointsize 48 -annotate 0 portrait "$work/portrait.png"
python3 -I -c 'import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
exif = Image.Exif()
exif[0x0112] = 6
im.save(sys.argv[2], exif=exif)' "$work/portrait.png" "$work/ogram-e2e-portrait.jpg"
# A portrait recording as phones store one: 320 x 240 with a rotation of 90.
ffmpeg -loglevel error -f lavfi -i testsrc=size=320x240:rate=25 -t 3 -pix_fmt yuv420p \
  -c:v libx264 "$work/clip.mp4"
ffmpeg -loglevel error -display_rotation 90 -i "$work/clip.mp4" -c copy "$work/ogram-e2e-clip.mp4"

# The server, fresh: no manifest (so the app asks for the Photos folder), and
# /Photos/ogram holding one picture the phone does not have.
for d in Photos .odraz; do
  curl -s -o /dev/null -u "$user:$ODRAZ_TEST_NEXTCLOUD_PASSWORD" -X DELETE "$dav/$d" || true
done
for d in Photos Photos/ogram; do
  curl -s -o /dev/null -u "$user:$ODRAZ_TEST_NEXTCLOUD_PASSWORD" -X MKCOL "$dav/$d" || true
done
for f in ogram-e2e-server.jpg ogram-e2e-server-2.jpg; do
  curl -sf -o /dev/null -u "$user:$ODRAZ_TEST_NEXTCLOUD_PASSWORD" -T "$work/$f" "$dav/Photos/ogram/$f"
done

adb -s $dev reverse "tcp:$port" "tcp:$port" >/dev/null

# The phone: two pictures in the camera folder, and the permission to see them.
adb -s $dev shell mkdir -p /sdcard/DCIM/Camera
adb -s $dev push "$work/ogram-e2e-phone-1.jpg" "$work/ogram-e2e-phone-2.jpg" \
  "$work/ogram-e2e-portrait.jpg" "$work/ogram-e2e-clip.mp4" /sdcard/DCIM/Camera/ >/dev/null
adb -s $dev shell content call --method scan_volume --uri content://media --arg external_primary >/dev/null
cd "$root"
flutter build apk --debug >/dev/null
adb -s $dev install -r build/app/outputs/flutter-apk/app-debug.apk >/dev/null
adb -s $dev shell pm grant xyz.odraz.ogram android.permission.READ_MEDIA_IMAGES
adb -s $dev shell pm grant xyz.odraz.ogram android.permission.READ_MEDIA_VIDEO

adb -s $dev wait-for-device
# Flutter 3.41 sometimes starts its debugging service (DDS) before the app's VM
# service answers ("Failed to start Dart Development Service"): that start, and
# only that, is retried once. A failing test is never retried.
run() {
  if [ "${1:-}" = screens ]; then
    target=integration_test/screens_test.dart
  else
    target=integration_test/app_test.dart
  fi
  flutter test $target -d $dev ${E2E_FLAGS:-} \
    --dart-define=NEXTCLOUD_URL="$emu_url" \
    --dart-define=NEXTCLOUD_USER="$user" \
    --dart-define=NEXTCLOUD_PASSWORD="$ODRAZ_TEST_NEXTCLOUD_PASSWORD" 2>&1 | tee "$work/run.log"
  # A pass is said so; silence or a missing line is a failure.
  grep -q 'All tests passed' "$work/run.log" && ! grep -q 'Some tests failed\|No tests ran\|Failed to load' "$work/run.log"
}
mode=${1:-test}
if ! run "$mode"; then
  if grep -q 'Failed to start Dart Development Service' "$work/run.log"; then
    echo "retrying: the debugging service did not start" >&2
    run "$mode"
  else
    exit 1
  fi
fi

if [ "$mode" = test ]; then
  # The test deleted ogram-e2e-server-2.jpg from the Server view.
  code=$(curl -s -o /dev/null -w '%{http_code}' -u "$user:$ODRAZ_TEST_NEXTCLOUD_PASSWORD" \
    -X PROPFIND -H 'Depth: 0' "$dav/Photos/ogram/ogram-e2e-server-2.jpg")
  echo "deleted from the server: PROPFIND answers $code"
  [ "$code" = 404 ] || exit 1
fi

if [ "$mode" = screens ]; then
  out=${SCREENSHOTS_DIR:-$root/build/screenshots}
  mkdir -p "$out"
  grep -o 'OGRAMSHOT [^ ]* [0-9]*/[0-9]* [A-Za-z0-9+/=]*' "$work/run.log" |
    awk '{ split($3, n, "/"); print $2, n[1], $4 }' | sort -k1,1 -k2,2n |
    awk -v out="$out" '{ f = out "/" $1 ".b64"; printf "%s", $3 >> f }'
  for f in "$out"/*.b64; do base64 -d "$f" > "${f%.b64}.png" && rm "$f"; done
  echo "screenshots in $out"
fi
