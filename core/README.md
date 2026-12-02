# ogram core

The Go core of ogram: the phone app's logic, built on [odraz-go-sdk](https://github.com/odrazdotxyz/odraz-go-sdk)
and [archive-companion](https://github.com/odrazdotxyz/archive-companion). It is pure Go (no cgo), so that gomobile
can bind it into the app (package `mobile`).

**Nothing here reads the phone's media library.** The app reads it and passes lists of pictures and local file paths in.

- `photo` holds the plain types the packages share: `Asset` (a picture on the phone), `File` (a picture on the
  server) and `Archived` (an item of the archive). It does nothing by itself.
- `index` is the phone's record of which phone picture was uploaded as which server file (a bbolt file). It is a
  cache: a damaged file (every page is checked on open), or one from another schema, is set aside and replaced by an
  empty one, and a file another
  process holds gives an error after two seconds instead of a hang. It never talks to a server.
- `timeline` merges phone and server pictures into one list, newest first, each on the phone, the server or both:
  known pairs from the index first (dropped when the server file changed), then name and size, one to one, closest
  time first. It is a pure function: no I/O, and the same result whatever the order of its input.
- `library` reads the server side: the Photos folder from the drive manifest (`/.odraz/manifest.json`, shared with
  the web UI), the pictures and videos in it, and thumbnails (the server's preview, else the file shrunk to 512 px).
  Thumbnails made from the file run at most two at a time. It never writes over a manifest it cannot read, never lists the reserved `/.odraz` folder, and caps what it reads.
  A subfolder that cannot be listed is skipped and reported (`ErrPartial`) with the rest of the list.
- `backup` uploads a phone file to `<base>/YYYY/MM` (default `/Photos/ogram`). It never overwrites: a name taken by
  other content gets `name (2).ext`, the same content is skipped, and the upload is read back (size, and the stored
  hash where the server keeps one) before it counts. A file that changes while it is read leaves nothing behind (its
  last bytes are held back until the content is checked). It never deletes a server file.

- `names` makes file names safe and numbers taken ones (`name (2).ext`), for `backup` and `serverops`.
- `connect` keeps the connections: one server and one S3 storage. What is not secret goes to `connections.json` in
  the data folder; secrets only to the app's SecretStore (Keychain, Keystore). It signs in by form (WebDAV password,
  Nextcloud app password, OpenCloud app token) and by browser (OpenCloud OIDC, Nextcloud Login Flow v2); a login in
  progress is kept in the SecretStore, so it survives the app being stopped while the user is in the browser.
- `vault` is the archive: archive-companion on the server's drive, named by the same drive key as in the web UI,
  so both show the same archive. It never deletes what the user did not ask to delete.
- `serverops`: new folder, move (never overwrites; the star follows the picture), delete (only the version the user
  saw; automatic sync then leaves that phone picture alone), save to the phone (checked), star and unstar (the SDK's
  `scaffold/favorites` markers), and confirming a pair by hash.
- `thumbs` keeps server thumbnails on the phone, by path, ETag and size, trimmed to its size.
- `autosync` backs up new phone pictures in one run: newest first, within a time budget, stopping when offline or
  signed out, waiting longer after each failure of a picture (1 min up to 24 h). It never reads the media library:
  the app hands it an `AssetSource`.
- `trash` is the app's own trash for phone pictures: a picture is copied and checked before the app may remove the
  original; items are purged after the retention days (30 by default).
- `errcode` names what went wrong with one short code for the app.
- `app` holds the core's state (data folder, cache folder, SecretStore) and composes the packages above.
- `mobile` is what gomobile binds for the app: plain types and JSON (`testdata/*.json` is the contract), every
  error a JSON `{"code","message"}` with known secrets replaced by `[secret]`, operations that can be cancelled by
  name (Close waits for them), one open core per data folder in a process, and no panic that crosses to the app.
  See [BUILD.md](BUILD.md) for binding and the rules for calling it.

Checks, in this folder: `gofmt -l .`, `go vet ./...`, `go test -race -count=1 ./...`, `CGO_ENABLED=0 go build ./...`,
`GOOS=android GOARCH=arm64 CGO_ENABLED=0 go build ./...` (CI also builds android/arm, 386, amd64 and ios/arm64,
amd64, runs the tests as 32-bit, and binds the Android library). The unit tests need no servers; the end-to-end test
does: `eval "$(../../archive-companion/testenv/seed.sh)"` (throwaway OpenCloud, Nextcloud and MinIO), then
`go test -tags integration -count=1 -run TestEndToEnd ./mobile`, then
`docker compose -f ../../archive-companion/testenv/docker-compose.yml down -v`.
