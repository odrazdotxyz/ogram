# ogram

The Odraz photo gallery for iOS and Android: your phone's pictures and the pictures on your own OpenCloud, Nextcloud
or WebDAV server in one timeline, with backup to your server, archiving to your own S3 storage, favorites, folders
and a trash. Nothing goes through a service of ours.

**Status:** early. The Go core's library packages (index, timeline, server photos, backup) are written and tested;
the bridge to the app, sign-in, the archive and the app itself are next.

- Design: `specs/2026-12-02-ogram-design.md` in the (private) planning repository.
- The Go core runs on the phone and builds on [odraz-go-sdk](https://github.com/odrazdotxyz/odraz-go-sdk) and
  [archive-companion](https://github.com/odrazdotxyz/archive-companion); the app is Flutter.

**Layout:** `core/` is the Go core (a Go module, pure Go, bound into the app later with gomobile); the Flutter app
(`lib/`, `android/`, `ios/`) comes next.

## Licence

[Mozilla Public License 2.0](LICENSE). The logos and brand assets (from the Odraz brand kit) are CC BY-ND 4.0 and are
not covered by it.
