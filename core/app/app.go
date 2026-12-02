// Package app holds the core's state in one place: the data folder (index,
// connections without secrets, settings, trash), the cache folder
// (thumbnails, downloads) and the app's SecretStore. Its methods compose the
// other packages; package mobile exposes them to the phone. It is safe for
// concurrent use.
package app

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	archive "github.com/odrazdotxyz/archive-companion"
	"github.com/odrazdotxyz/archive-companion/media"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/favorites"
	"github.com/odrazdotxyz/ogram/core/autosync"
	"github.com/odrazdotxyz/ogram/core/backup"
	"github.com/odrazdotxyz/ogram/core/connect"
	"github.com/odrazdotxyz/ogram/core/errcode"
	"github.com/odrazdotxyz/ogram/core/index"
	"github.com/odrazdotxyz/ogram/core/library"
	"github.com/odrazdotxyz/ogram/core/photo"
	"github.com/odrazdotxyz/ogram/core/serverops"
	"github.com/odrazdotxyz/ogram/core/thumbs"
	"github.com/odrazdotxyz/ogram/core/timeline"
	"github.com/odrazdotxyz/ogram/core/trash"
	"github.com/odrazdotxyz/ogram/core/vault"
)

// ThumbCacheSize is the most bytes of thumbnails kept.
const ThumbCacheSize = 256 << 20

// MaxFolders is the most folders ListFolders returns.
const MaxFolders = 2000

// maxFolders is MaxFolders; tests lower it.
var maxFolders = MaxFolders

// App is the core.
type App struct {
	data, cache string
	store       accounts.SecretStore
	book        *connect.Book
	ix          *index.Index
	trash       *trash.Trash
	thumbs      *thumbs.Cache

	opening chan struct{} // one opening of the server at a time; waiting honours ctx
	mu      sync.Mutex    // the fields below
	conn    uint64        // changes when a connection changes
	fs      files.FS
	srv     connect.Server
	vault   *vault.Vault
}

// Open opens the core on its data and cache folders (created if missing). A
// data folder another process has open is an error after about two seconds.
func Open(dataDir, cacheDir string, store accounts.SecretStore) (*App, error) {
	for _, d := range []string{dataDir, cacheDir, filepath.Join(cacheDir, "downloads")} {
		if err := os.MkdirAll(d, 0o700); err != nil {
			return nil, err
		}
	}
	ix, err := index.Open(filepath.Join(dataDir, "index.db"))
	if err != nil {
		return nil, err
	}
	a := &App{data: dataDir, cache: cacheDir, store: store, ix: ix, opening: make(chan struct{}, 1)}
	fail := func(err error) (*App, error) { ix.Close(); return nil, err }
	if a.book, err = connect.Load(dataDir); err != nil {
		return fail(err)
	}
	if a.trash, err = trash.Open(filepath.Join(dataDir, "trash")); err != nil {
		return fail(err)
	}
	if a.thumbs, err = thumbs.Open(filepath.Join(cacheDir, "thumbs"), ThumbCacheSize); err != nil {
		return fail(err)
	}
	return a, nil
}

// Close closes the index.
func (a *App) Close() error { return a.ix.Close() }

// forget drops the opened server and archive, after a connection changed.
func (a *App) forget() {
	a.mu.Lock()
	a.fs, a.vault, a.srv = nil, nil, connect.Server{}
	a.conn++
	a.mu.Unlock()
}

// lockOpening waits for the right to open, or for ctx to end.
func (a *App) lockOpening(ctx context.Context) error {
	select {
	case a.opening <- struct{}{}:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

func (a *App) unlockOpening() { <-a.opening }

// server returns the connected server's drive, opening it once. The network
// work runs outside the mutex; a caller waiting for another's opening gives up
// when its ctx ends.
func (a *App) server(ctx context.Context) (files.FS, connect.Server, error) {
	a.mu.Lock()
	fs, srv := a.fs, a.srv
	a.mu.Unlock()
	if fs != nil {
		return fs, srv, nil
	}
	if err := a.lockOpening(ctx); err != nil {
		return nil, connect.Server{}, err
	}
	defer a.unlockOpening()
	a.mu.Lock()
	fs, srv, conn := a.fs, a.srv, a.conn
	a.mu.Unlock()
	if fs != nil {
		return fs, srv, nil
	}
	fs, srv, err := connect.OpenServer(ctx, a.book, a.store)
	if err != nil {
		return nil, connect.Server{}, err
	}
	a.mu.Lock()
	if a.conn == conn {
		a.fs, a.srv = fs, srv
	}
	a.mu.Unlock()
	return fs, srv, nil
}

// archive returns the archive of the server's drive, opening it once.
func (a *App) archive(ctx context.Context) (*vault.Vault, error) {
	fs, srv, err := a.server(ctx)
	if err != nil {
		return nil, err
	}
	a.mu.Lock()
	v, conn := a.vault, a.conn
	a.mu.Unlock()
	if v != nil {
		return v, nil
	}
	if err := a.lockOpening(ctx); err != nil {
		return nil, err
	}
	defer a.unlockOpening()
	a.mu.Lock()
	v = a.vault
	a.mu.Unlock()
	if v != nil {
		return v, nil
	}
	v, err = vault.Open(ctx, a.book, a.store, fs, srv)
	if err != nil {
		return nil, err
	}
	a.mu.Lock()
	if a.conn == conn {
		a.vault = v
	}
	a.mu.Unlock()
	return v, nil
}

// Connections.

func (a *App) ConnectForm(ctx context.Context, adapter, method string, values map[string]string) (connect.Server, error) {
	defer a.forget()
	return connect.ConnectForm(ctx, a.book, a.store, adapter, method, values)
}

func (a *App) BeginOIDC(ctx context.Context, adapter, serverURL, clientID, redirectURI string) (string, error) {
	return connect.BeginOIDC(ctx, a.store, adapter, serverURL, clientID, redirectURI)
}

func (a *App) CompleteOIDC(ctx context.Context, callbackURL string) (connect.Server, error) {
	defer a.forget()
	return connect.CompleteOIDC(ctx, a.book, a.store, callbackURL)
}

func (a *App) BeginNextcloud(ctx context.Context, serverURL, appName string) (string, error) {
	return connect.BeginNextcloud(ctx, a.store, serverURL, appName)
}

func (a *App) PollNextcloud(ctx context.Context) (bool, connect.Server, error) {
	done, srv, err := connect.PollNextcloud(ctx, a.book, a.store)
	if done {
		a.forget()
	}
	return done, srv, err
}

func (a *App) CancelLogin(ctx context.Context) error { return connect.CancelLogin(ctx, a.store) }

// Server returns the connected server.
func (a *App) Server() (connect.Server, bool) { return a.book.Server() }

// RemoveServer forgets the server, its secrets, the index and the caches of
// its files.
func (a *App) RemoveServer(ctx context.Context) error {
	defer a.forget()
	if err := connect.RemoveServer(ctx, a.book, a.store, a.ix); err != nil {
		return err
	}
	return a.clearCaches()
}

// clearCaches removes the thumbnails and downloads of the server's files.
func (a *App) clearCaches() error {
	var errs []error
	for _, d := range []string{"thumbs", "downloads"} {
		dir := filepath.Join(a.cache, d)
		entries, err := os.ReadDir(dir)
		if err != nil {
			errs = append(errs, err)
			continue
		}
		for _, e := range entries {
			errs = append(errs, os.RemoveAll(filepath.Join(dir, e.Name())))
		}
	}
	return errors.Join(errs...)
}

// SuggestTarget is the S3 storage the web UI remembered on the drive.
func (a *App) SuggestTarget(ctx context.Context) (archive.TargetDescriptor, bool, error) {
	fs, _, err := a.server(ctx)
	if err != nil {
		return archive.TargetDescriptor{}, false, err
	}
	return vault.SuggestTarget(ctx, fs)
}

func (a *App) ConnectS3(ctx context.Context, endpoint, region, bucket, prefix, keyID, secret string) error {
	fs, _, err := a.server(ctx)
	if err != nil {
		return err
	}
	defer a.forget()
	return vault.ConnectS3(ctx, a.book, a.store, fs, endpoint, region, bucket, prefix, keyID, secret)
}

func (a *App) RemoveS3(ctx context.Context) error {
	defer a.forget()
	return vault.RemoveS3(ctx, a.book, a.store)
}

// Library.

func (a *App) PhotosFolder(ctx context.Context) (string, bool, error) {
	fs, _, err := a.server(ctx)
	if err != nil {
		return "", false, err
	}
	return library.PhotosFolder(ctx, fs)
}

func (a *App) SetPhotosFolder(ctx context.Context, folder string) error {
	fs, _, err := a.server(ctx)
	if err != nil {
		return err
	}
	return library.SetPhotosFolder(ctx, fs, folder)
}

// Timeline merges the phone's pictures with the server's (the Photos folder
// and the backup folder), the archive and the favorites. Without a server it
// is the phone's pictures. A part that fails (the server, the archive, the
// favorites) leaves the rest, with partial set; the error is only for the
// index.
func (a *App) Timeline(ctx context.Context, phone []photo.Asset) (es []timeline.Entry, partial bool, err error) {
	pairs, err := a.ix.All()
	if err != nil {
		return nil, false, err
	}
	fs, _, err := a.server(ctx)
	if errors.Is(err, odraz.ErrNotFound) {
		return timeline.MergeAll(phone, nil, nil, pairs), false, nil
	}
	if err != nil {
		return timeline.MergeAll(phone, nil, nil, pairs), true, nil
	}
	server, ok := a.serverFiles(ctx, fs)
	partial = !ok
	var archived []photo.Archived
	if v, err := a.archive(ctx); err != nil {
		partial = true
	} else if recs, _, _, problems, err := v.List(ctx); err != nil {
		partial = true
	} else {
		partial = partial || problems > 0
		archived = toArchived(recs)
	}
	es = timeline.MergeAll(phone, server, archived, pairs)
	if marks, _, err := favorites.List(ctx, fs); err != nil {
		partial = true
	} else {
		timeline.MarkFavorites(es, marks)
	}
	return es, partial, nil
}

// serverFiles lists the Photos folder and, when it lies outside it, the
// backup folder. ok is false when something could not be listed.
func (a *App) serverFiles(ctx context.Context, fs files.FS) ([]photo.File, bool) {
	ok := true
	folder, chosen, err := library.PhotosFolder(ctx, fs)
	if err != nil {
		ok = false
	}
	var out []photo.File
	if chosen {
		list, _, err := library.ListPhotos(ctx, fs)
		if err != nil {
			ok = false
		}
		out = append(out, list...)
	}
	s, _ := autosync.LoadSettings(a.data)
	base := path.Clean("/" + s.Base)
	if !chosen || !files.IsWithin(folder, base) {
		list, _, err := library.ListFolder(ctx, fs, base)
		if err != nil {
			ok = false
		}
		out = append(out, list...)
	}
	return out, ok
}

func toArchived(recs []archive.Record) []photo.Archived {
	out := make([]photo.Archived, 0, len(recs))
	for _, r := range recs {
		taken := r.ModTime
		if r.TakenAt != nil {
			taken = *r.TakenAt
		}
		kind := photo.Image
		if media.KindOf(r.OriginalPath, r.Mime) == media.Video {
			kind = photo.Video
		}
		it := photo.Archived{ID: r.ID, Name: path.Base(r.OriginalPath), OriginalPath: r.OriginalPath,
			SHA256: r.SHA256, Size: r.Size, Taken: taken, Kind: kind}
		if r.Restored != nil {
			it.RestoredPath = r.Restored.Path
		}
		out = append(out, it)
	}
	return out
}

// ListFolders returns the folders directly in path on the server, sorted by
// name without regard to case, without hidden ones (a name starting with ".")
// and the reserved folder; at most MaxFolders. A file is ErrInvalidPath.
func (a *App) ListFolders(ctx context.Context, p string) ([]files.Entry, error) {
	c, err := files.CleanPath(p)
	if err != nil || scaffold.Inside(c) {
		return nil, fmt.Errorf("app: %q cannot be listed: %w", p, odraz.ErrInvalidPath)
	}
	fs, _, err := a.server(ctx)
	if err != nil {
		return nil, err
	}
	st, err := fs.Stat(ctx, c)
	if err != nil {
		return nil, err
	}
	if !st.IsDir {
		return nil, fmt.Errorf("app: %s is a file: %w", c, odraz.ErrInvalidPath)
	}
	kids, err := fs.List(ctx, c)
	if err != nil {
		return nil, err
	}
	var out []files.Entry
	for _, e := range kids {
		if e.IsDir && !strings.HasPrefix(e.Name, ".") && !scaffold.Inside(e.Path) && files.IsWithin(c, e.Path) && e.Path != c {
			out = append(out, e)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		a, b := strings.ToLower(out[i].Name), strings.ToLower(out[j].Name)
		if a != b {
			return a < b
		}
		return out[i].Name < out[j].Name
	})
	if len(out) > maxFolders {
		out = out[:maxFolders]
	}
	return out, nil
}

// Thumbnail of a server picture, through the cache.
func (a *App) Thumbnail(ctx context.Context, path, etag string, edge int) ([]byte, string, error) {
	fs, _, err := a.server(ctx)
	if err != nil {
		return nil, "", err
	}
	return a.thumbs.Get(ctx, fs, path, etag, edge)
}

// ArchiveThumbnail of an archived item.
func (a *App) ArchiveThumbnail(ctx context.Context, id string) ([]byte, error) {
	v, err := a.archive(ctx)
	if err != nil {
		return nil, err
	}
	return v.Thumbnail(ctx, id)
}

// Actions.

// Backup uploads one phone picture to the backup folder and records the pair.
func (a *App) Backup(ctx context.Context, p photo.Asset, progress func(done, total int64)) (backup.Result, error) {
	fs, _, err := a.server(ctx)
	if err != nil {
		return backup.Result{}, err
	}
	s, err := autosync.LoadSettings(a.data)
	if err != nil {
		return backup.Result{}, err
	}
	gen, err := a.ix.Generation()
	if err != nil {
		return backup.Result{}, err
	}
	res, err := backup.Upload(ctx, fs, s.Base, p, progress)
	if err != nil {
		return res, err
	}
	return res, a.ix.PutAt(gen, index.Pair{AssetID: p.ID, ServerPath: res.ServerPath, SHA256: res.SHA256,
		ETag: res.ETag, Size: res.Size, SyncedAt: time.Now().UTC()})
}

func (a *App) Mkdir(ctx context.Context, parent, name string) (string, error) {
	fs, _, err := a.server(ctx)
	if err != nil {
		return "", err
	}
	return serverops.Mkdir(ctx, fs, parent, name)
}

func (a *App) Move(ctx context.Context, from, toFolder string) (string, error) {
	fs, _, err := a.server(ctx)
	if err != nil {
		return "", err
	}
	return serverops.Move(ctx, fs, a.ix, from, toFolder)
}

func (a *App) DeleteServer(ctx context.Context, path, etag string) error {
	fs, _, err := a.server(ctx)
	if err != nil {
		return err
	}
	return serverops.Delete(ctx, fs, a.ix, path, etag)
}

// Download saves a server picture into the cache's downloads folder and
// returns the local file; the app moves it into the phone's library.
func (a *App) Download(ctx context.Context, path string, progress func(done, total int64)) (string, error) {
	fs, _, err := a.server(ctx)
	if err != nil {
		return "", err
	}
	return serverops.Download(ctx, fs, path, filepath.Join(a.cache, "downloads"), progress)
}

func (a *App) Star(ctx context.Context, path string) (string, error) {
	fs, _, err := a.server(ctx)
	if err != nil {
		return "", err
	}
	return serverops.Star(ctx, fs, a.ix, path)
}

func (a *App) Unstar(ctx context.Context, sha string) error {
	fs, _, err := a.server(ctx)
	if err != nil {
		return err
	}
	return serverops.Unstar(ctx, fs, sha)
}

func (a *App) Confirm(ctx context.Context, p photo.Asset, serverPath string) (bool, error) {
	fs, _, err := a.server(ctx)
	if err != nil {
		return false, err
	}
	return serverops.Confirm(ctx, fs, a.ix, p, serverPath)
}

// The archive.

func (a *App) ArchiveList(ctx context.Context) ([]archive.Record, map[string]bool, bool, int, error) {
	v, err := a.archive(ctx)
	if err != nil {
		return nil, nil, false, 0, err
	}
	return v.List(ctx)
}

func (a *App) Archive(ctx context.Context, path string, thumb []byte, progress func(stage string, done, total int64)) (archive.Record, error) {
	v, err := a.archive(ctx)
	if err != nil {
		return archive.Record{}, err
	}
	return v.Archive(ctx, path, thumb, progress)
}

func (a *App) Restore(ctx context.Context, id string, progress func(stage string, done, total int64)) (string, error) {
	v, err := a.archive(ctx)
	if err != nil {
		return "", err
	}
	return v.Restore(ctx, id, progress)
}

func (a *App) ArchiveDelete(ctx context.Context, id string, keepsFile bool) error {
	v, err := a.archive(ctx)
	if err != nil {
		return err
	}
	return v.Delete(ctx, id, keepsFile)
}

func (a *App) Rescan(ctx context.Context) (rebuilt, orphans int, err error) {
	v, err := a.archive(ctx)
	if err != nil {
		return 0, 0, err
	}
	return v.Rescan(ctx)
}

// The trash.

func (a *App) TrashPut(ctx context.Context, p photo.Asset) (trash.Item, error) {
	return a.trash.Put(ctx, p, time.Now())
}
func (a *App) TrashList() ([]trash.Item, error)    { return a.trash.List() }
func (a *App) TrashPath(id string) (string, error) { return a.trash.Path(id) }
func (a *App) TrashRemove(id string) error         { return a.trash.Remove(id) }
func (a *App) TrashEmpty() error                   { return a.trash.Empty() }
func (a *App) TrashSize() (int64, error)           { return a.trash.Size() }

// PurgeTrash removes the items older than the settings' TrashDays.
func (a *App) PurgeTrash(now time.Time) (int, error) {
	s, err := autosync.LoadSettings(a.data)
	if err != nil {
		return 0, err
	}
	return a.trash.Purge(now, s.TrashDays)
}

// Sync.

func (a *App) Settings() (autosync.Settings, error)  { return autosync.LoadSettings(a.data) }
func (a *App) SetSettings(s autosync.Settings) error { return autosync.SaveSettings(a.data, s) }
func (a *App) SyncStatus() (index.Status, error)     { return a.ix.Status() }

// Sync runs automatic sync once with the saved settings, within budget (0:
// no limit), opening the server included.
func (a *App) Sync(ctx context.Context, src autosync.Source, budget time.Duration, progress func(done, total int)) (index.Status, error) {
	s, err := autosync.LoadSettings(a.data)
	if err != nil {
		return index.Status{}, err
	}
	start := time.Now()
	openCtx := ctx
	if budget > 0 {
		var cancel context.CancelFunc
		openCtx, cancel = context.WithTimeout(ctx, budget)
		defer cancel()
	}
	fs, _, err := a.server(openCtx)
	if err != nil && !errors.Is(err, odraz.ErrNotFound) {
		// The server cannot be opened (a revoked password, no network, no
		// time left): the saved status says why, as a run that stopped at once.
		code := errcode.Of(err)
		switch {
		case ctx.Err() != nil:
			code = "cancelled"
		case openCtx.Err() != nil:
			code = "budget"
		}
		now := time.Now().UTC()
		st := index.Status{Started: now, Ended: now, Stopped: code}
		return st, a.ix.SetStatus(st)
	}
	left := time.Duration(0)
	if budget > 0 {
		if left = budget - time.Since(start); left <= 0 {
			now := time.Now().UTC()
			st := index.Status{Started: now, Ended: now, Stopped: "budget"}
			return st, a.ix.SetStatus(st)
		}
	}
	return autosync.Run(ctx, autosync.Deps{FS: fs, Index: a.ix, Source: src}, s, left, progress)
}
