# ogram

The Odraz photo gallery for iOS and Android: your phone's pictures and the pictures on your own OpenCloud, Nextcloud
or WebDAV server in one timeline, with backup to your server, archiving to your own S3 storage, favorites, folders
and a trash. Nothing goes through a service of ours.

**Status:** early. The Go core is written and tested: connections and sign-in, the timeline, backup and automatic
sync, the archive, server operations, the phone trash, and the bridge the app will call. The Flutter app is next.

- Design: `specs/2026-12-02-ogram-design.md` in the (private) planning repository.
- The Go core runs on the phone and builds on [odraz-go-sdk](https://github.com/odrazdotxyz/odraz-go-sdk) and
  [archive-companion](https://github.com/odrazdotxyz/archive-companion); the app is Flutter.

**Layout:** `core/` is the Go core (a Go module, pure Go, bound into the app with gomobile); the Flutter app is at
the root (`lib/`, `test/`, `android/`, `ios/`); `tool/` holds the build scripts (`tool/env.sh` names the toolchain:
Flutter 3.41.4, JDK 17, the Android SDK).

**Building the app** (Android): `tool/build_core_android.sh` binds the core into `android/app/libs/ogramcore.aar`
(not committed), then `flutter build apk --debug` (with `. tool/env.sh` first if Flutter is not on your PATH). CI
builds the same debug APK on every pull request (artifact `ogram-debug-apk`).

## Licence

[Mozilla Public License 2.0](LICENSE). The logos and brand assets (from the Odraz brand kit) are CC BY-ND 4.0 and are
not covered by it.
