# ogram

The Odraz photo gallery for iOS and Android: your phone's pictures and the pictures on your own OpenCloud, Nextcloud
or WebDAV server in one timeline, with backup to your server, archiving to your own S3 storage, favorites, folders
and deleting to the phone's own trash. Nothing goes through a service of ours.

**Status:** early. The Go core is written and tested (connections and sign-in, the timeline, backup and automatic
sync, the archive, server operations, and the bridge). The Android app runs: the Photos timeline of
the phone and the server together (with badges and the All / Phone / Server filter), the Library, connecting
OpenCloud, Nextcloud or WebDAV and choosing the Photos folder, the Light, Dark and OLED themes, and the viewer for
pictures and videos on the phone (swipe, zoom, video playback, Info, Share; read from the phone, never copied). Not
yet: opening pictures that are only on the server, favorites and moving from the viewer, selection, delete and the
trash, the Archive tab, Settings' Sync, background sync, and iOS builds.

- Needs Android 11 or later (deleted pictures go to Android's own trash, which came with 11).
- Design: `specs/2026-12-02-ogram-design.md` in the (private) planning repository.
- The Go core runs on the phone and builds on [odraz-go-sdk](https://github.com/odrazdotxyz/odraz-go-sdk) and
  [archive-companion](https://github.com/odrazdotxyz/archive-companion); the app is Flutter.

**Layout:** `core/` is the Go core (a Go module, pure Go, bound into the app with gomobile); the Flutter app is at
the root (`lib/`, `test/`, `android/`, `ios/`); `tool/` holds the build scripts (`tool/env.sh` names the toolchain:
Flutter 3.41.4, JDK 17, the Android SDK).

**Building the app** (Android): `tool/build_core_android.sh` binds the core into `android/app/libs/ogramcore.aar`
(not committed), then `flutter build apk --debug` (with `. tool/env.sh` first if Flutter is not on your PATH). CI
builds the same debug APK on every pull request (artifact `ogram-debug-apk`).

**Testing the app:** `flutter test` (unit and widget tests, no device). On the emulator, against a throwaway Nextcloud
(`cd ../archive-companion && eval "$(testenv/seed.sh nextcloud)"` first, and `docker compose -f
testenv/docker-compose.yml down -v` after): `tool/emulator.sh start`, then `tool/e2e_android.sh` (the end-to-end test)
or `tool/e2e_android.sh screens` (a walk through the screens with screenshots; both need ImageMagick, ffmpeg and
Python's Pillow to make the test pictures), and the Kotlin tests with
`tool/android_tests.sh` (each class on its own install, as the permission states need). `tool/emulator.sh stop` ends it.

## Licence

[Mozilla Public License 2.0](LICENSE). The logos and brand assets (from the Odraz brand kit) are CC BY-ND 4.0 and are
not covered by it: `assets/brand/` (with their licence) and the two marks of the launcher icon,
`android/app/src/main/res/drawable-nodpi/ogram_mark.png` and `ogram_mark_mono.png`, copied unmodified.
