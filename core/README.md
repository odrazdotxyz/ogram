# ogram core

The Go core of ogram: the phone app's logic, built on [odraz-go-sdk](https://github.com/odrazdotxyz/odraz-go-sdk)
and [archive-companion](https://github.com/odrazdotxyz/archive-companion). It is pure Go (no cgo), so that gomobile
can bind it into the app; the bridge to Dart comes with a later part.

**Nothing here reads the phone's media library.** The app reads it and passes lists of pictures and local file paths in.

- `photo` holds the plain types the packages share: `Asset` (a picture on the phone) and `File` (a picture on the
  server). It does nothing by itself.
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

Favorites are the SDK's `scaffold/favorites`; the archive is `archive-companion`'s.

Checks, in this folder: `gofmt -l .`, `go vet ./...`, `go test -race -count=1 ./...`, `CGO_ENABLED=0 go build ./...`,
`GOOS=android GOARCH=arm64 CGO_ENABLED=0 go build ./...` (CI also builds android/arm, 386, amd64 and ios/arm64,
amd64, and runs the tests as 32-bit). The tests need no servers.
