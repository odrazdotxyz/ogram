// Package mobile is the core as the phone app sees it, through gomobile bind:
// only plain types cross (string, bool, int, int64, []byte, error and the
// callback interfaces below), lists and records as JSON (see json.go), and
// every error is an *Error with a code (see errors.go).
//
// Every call that may take long takes an operation name first; Cancel(op)
// stops it (its error has the code "cancelled"), and a second call with a name
// that is still running is refused (code "exists"). An empty name is allowed
// and cannot be cancelled.
//
// The app implements SecretStore on the platform's secure storage (Keychain,
// Keystore): secrets go nowhere else.
//
// Threads: every call blocks, so the app calls from a background thread; the
// callbacks (SecretStore, AssetSource, Progress) may be called on any thread,
// and several at once. A panic in the core's own calls becomes an error of
// code "other"; one in a goroutine the SDK starts cannot be caught there.
//
// One data folder is opened once per process: a second New (the background
// worker beside the app) shares it. Sync does not look at the "enabled"
// setting: "Sync now" runs whatever it says, and the app's scheduler starts
// automatic runs only when it is on (and on Wi-Fi or charging, as set).
package mobile

import (
	"context"
	"encoding/json"
	"fmt"
	"path"
	"path/filepath"
	"runtime/debug"
	"strings"
	"sync"
	"time"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold"
	"github.com/odrazdotxyz/ogram/core/app"
	"github.com/odrazdotxyz/ogram/core/autosync"
	"github.com/odrazdotxyz/ogram/core/errcode"
	"github.com/odrazdotxyz/ogram/core/photo"
)

// APIVersion changes when a call or a JSON shape changes incompatibly.
const APIVersion = 1

// SecretStore is the platform's secure storage. A missing secret is Get
// returning nil and no error.
type SecretStore interface {
	Put(account, key string, value []byte) error
	Get(account, key string) ([]byte, error)
	Delete(account string) error
}

// AssetSource is the phone's media library, for a sync run. List returns a
// JSON array of assets (without path); Open exports one to a readable file and
// returns its JSON with "path"; Release lets the app remove that export.
type AssetSource interface {
	List() (string, error)
	Open(id string) (string, error)
	Release(id string)
}

// Progress is told how far an operation is. stage is empty except for the
// archive's operations ("uploading", "verifying", "saving", "removing").
type Progress interface {
	Update(stage string, done, total int64)
}

// Core is one handle on the opened core.
type Core struct {
	sh  *shared
	app *app.App
	red *redactor

	mu      sync.Mutex
	ops     map[string]context.CancelFunc
	running sync.WaitGroup
	closed  bool
}

// shared is the core of one data folder, used by every Core of the process
// that opened it (the app's plugin and its background worker).
type shared struct {
	app  *app.App
	red  *redactor
	refs int
}

var (
	openMu sync.Mutex
	opened = map[string]*shared{}
)

// New opens the core on the app's data folder (kept, not backed up) and cache
// folder, with the platform's secret store. A data folder is opened once per
// process: a second New for it (the background worker beside the app) shares
// the open core and its secret store, and the folder is closed when every
// Core is.
func New(dataDir, cacheDir string, secrets SecretStore) (c *Core, err error) {
	c = &Core{red: &redactor{}, ops: map[string]context.CancelFunc{}}
	defer c.recover(&err)
	if secrets == nil {
		return nil, &CoreError{Code: errcode.Invalid, Message: "a secret store is needed"}
	}
	key, err := filepath.Abs(dataDir)
	if err != nil {
		return nil, c.wrap(err)
	}
	openMu.Lock()
	defer openMu.Unlock()
	sh := opened[key]
	if sh == nil {
		red := &redactor{}
		a, err := app.Open(dataDir, cacheDir, &secretAdapter{s: secrets, red: red})
		if err != nil {
			return nil, c.wrap(err)
		}
		sh = &shared{app: a, red: red}
		opened[key] = sh
	}
	sh.refs++
	c.sh, c.app, c.red = sh, sh.app, sh.red
	return c, nil
}

// Close cancels this Core's running calls, waits for them, and closes the
// data folder if no other Core of the process uses it. Calls after Close fail.
func (c *Core) Close() (err error) {
	defer c.recover(&err)
	c.mu.Lock()
	if c.closed {
		c.mu.Unlock()
		return nil
	}
	c.closed = true
	for _, cancel := range c.ops {
		cancel()
	}
	c.mu.Unlock()
	c.running.Wait()
	openMu.Lock()
	defer openMu.Unlock()
	c.sh.refs--
	if c.sh.refs > 0 {
		return nil
	}
	for k, v := range opened {
		if v == c.sh {
			delete(opened, k)
		}
	}
	return c.wrap(c.app.Close())
}

// Cancel stops the operation op, if it is running.
func (c *Core) Cancel(op string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if cancel := c.ops[op]; cancel != nil {
		cancel()
	}
}

// Version is {"api":1,"core":"<module version>"}.
func Version() string {
	v := "devel"
	if bi, ok := debug.ReadBuildInfo(); ok {
		for _, d := range append([]*debug.Module{&bi.Main}, bi.Deps...) {
			if d != nil && d.Path == "github.com/odrazdotxyz/ogram/core" && d.Version != "" {
				v = d.Version
			}
		}
	}
	raw, _ := json.Marshal(map[string]any{"api": APIVersion, "core": v})
	return string(raw)
}

// run runs f under op: registered for Cancel, its panics and errors turned
// into *Error.
func (c *Core) run(op string, f func(ctx context.Context) error) (err error) {
	defer c.recover(&err)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	c.mu.Lock()
	if c.closed {
		c.mu.Unlock()
		return &CoreError{Code: errcode.Other, Message: "the core is closed"}
	}
	if op != "" {
		if _, busy := c.ops[op]; busy {
			c.mu.Unlock()
			return &CoreError{Code: errcode.Exists, Message: fmt.Sprintf("the operation %q is already running", op)}
		}
		c.ops[op] = cancel
	}
	c.running.Add(1)
	c.mu.Unlock()
	defer c.running.Done()
	if op != "" {
		defer func() {
			c.mu.Lock()
			delete(c.ops, op)
			c.mu.Unlock()
		}()
	}
	return c.wrap(f(ctx))
}

func (c *Core) local(f func() error) error {
	return c.run("", func(context.Context) error { return f() })
}

// secretAdapter is the app's SecretStore as the SDK's; every value that
// passes is remembered for scrubbing errors.
type secretAdapter struct {
	s   SecretStore
	red *redactor
}

func (a *secretAdapter) Put(_ context.Context, account, key string, v []byte) error {
	a.red.addBlob(v)
	return a.s.Put(account, key, v)
}

func (a *secretAdapter) Get(_ context.Context, account, key string) ([]byte, error) {
	v, err := a.s.Get(account, key)
	if err != nil {
		return nil, err
	}
	if len(v) == 0 {
		return nil, fmt.Errorf("secret %s/%s: %w", account, key, odraz.ErrNotFound)
	}
	a.red.addBlob(v)
	return v, nil
}

func (a *secretAdapter) Delete(_ context.Context, account string) error { return a.s.Delete(account) }

func bytesProgress(p Progress) func(done, total int64) {
	if p == nil {
		return nil
	}
	return func(done, total int64) { p.Update("", done, total) }
}

func stageProgress(p Progress) func(stage string, done, total int64) {
	if p == nil {
		return nil
	}
	return p.Update
}

// sourceAdapter is the app's AssetSource as the sync's.
type sourceAdapter struct{ s AssetSource }

func (a sourceAdapter) List(context.Context) ([]photo.Asset, error) {
	raw, err := a.s.List()
	if err != nil {
		return nil, err
	}
	return decodeAssets(raw)
}

func (a sourceAdapter) Open(_ context.Context, id string) (photo.Asset, error) {
	raw, err := a.s.Open(id)
	if err != nil {
		return photo.Asset{}, err
	}
	return decodeAsset(raw)
}

func (a sourceAdapter) Release(id string) { a.s.Release(id) }

// rememberSecrets notes the secret values of a form before they are used.
func (c *Core) rememberSecrets(adapter string, values map[string]string) {
	secret := map[string]bool{}
	if ad, ok := accounts.Lookup(adapter); ok {
		fields := append([]accounts.Field{}, ad.Fields...)
		for _, m := range ad.AuthMethods {
			fields = append(fields, m.Fields...)
		}
		for _, f := range fields {
			if f.Secret || f.Type == accounts.FieldSecret {
				secret[f.Name] = true
			}
		}
	}
	for k, v := range values {
		if secret[k] || strings.HasPrefix(k, accounts.FormSecretHeaderPrefix) || k == accounts.SecretPassword {
			c.red.add(v)
		}
	}
}

// Connections.

// ConnectForm connects the server with a form login; values is a JSON object
// of the adapter's fields. It returns the server's JSON.
func (c *Core) ConnectForm(op, adapter, method, values string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		var vals map[string]string
		if err := json.Unmarshal([]byte(values), &vals); err != nil {
			return fmt.Errorf("mobile: bad form JSON: %w", odraz.ErrInvalidPath)
		}
		c.rememberSecrets(adapter, vals)
		srv, err := c.app.ConnectForm(ctx, adapter, method, vals)
		if err != nil {
			return err
		}
		out, err = toJSON(encodeServer(srv))
		return err
	})
	return out, err
}

// BeginOIDC starts a browser login and returns the address to open.
func (c *Core) BeginOIDC(op, adapter, serverURL, clientID, redirectURI string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		out, err = c.app.BeginOIDC(ctx, adapter, serverURL, clientID, redirectURI)
		return err
	})
	return out, err
}

// CompleteOIDC finishes it with the address the browser returned.
func (c *Core) CompleteOIDC(op, callbackURL string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		srv, err := c.app.CompleteOIDC(ctx, callbackURL)
		if err != nil {
			return err
		}
		out, err = toJSON(encodeServer(srv))
		return err
	})
	return out, err
}

// BeginNextcloud starts a Nextcloud browser login and returns the address to open.
func (c *Core) BeginNextcloud(op, serverURL, appName string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		out, err = c.app.BeginNextcloud(ctx, serverURL, appName)
		return err
	})
	return out, err
}

// PollNextcloud asks once: {"done":bool,"server":{...}|null}.
func (c *Core) PollNextcloud(op string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		done, srv, err := c.app.PollNextcloud(ctx)
		if err != nil {
			return err
		}
		res := map[string]any{"done": done, "server": nil}
		if done {
			res["server"] = encodeServer(srv)
		}
		out, err = toJSON(res)
		return err
	})
	return out, err
}

// CancelLogin forgets any login in progress.
func (c *Core) CancelLogin() error {
	return c.run("", func(ctx context.Context) error { return c.app.CancelLogin(ctx) })
}

// Server is the connected server's JSON, or "null".
func (c *Core) Server() (out string, err error) {
	err = c.local(func() error {
		srv, ok := c.app.Server()
		if !ok {
			out = "null"
			return nil
		}
		out, err = toJSON(encodeServer(srv))
		return err
	})
	return out, err
}

// RemoveServer forgets the server, its secrets and the index.
func (c *Core) RemoveServer(op string) error {
	return c.run(op, func(ctx context.Context) error { return c.app.RemoveServer(ctx) })
}

// SuggestTarget: {"found":bool,"endpoint","bucket","prefix"}.
func (c *Core) SuggestTarget(op string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		d, ok, err := c.app.SuggestTarget(ctx)
		if err != nil {
			return err
		}
		out, err = toJSON(map[string]any{"found": ok, "endpoint": d.Endpoint, "bucket": d.Bucket, "prefix": d.Prefix})
		return err
	})
	return out, err
}

// ConnectS3 connects the S3 storage of the archive.
func (c *Core) ConnectS3(op, endpoint, region, bucket, prefix, keyID, secret string) error {
	c.red.add(keyID, secret)
	return c.run(op, func(ctx context.Context) error {
		return c.app.ConnectS3(ctx, endpoint, region, bucket, prefix, keyID, secret)
	})
}

// RemoveS3 forgets the S3 storage and its keys.
func (c *Core) RemoveS3(op string) error {
	return c.run(op, func(ctx context.Context) error { return c.app.RemoveS3(ctx) })
}

// Library.

// PhotosFolder: {"folder":"...","chosen":bool}.
func (c *Core) PhotosFolder(op string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		f, ok, err := c.app.PhotosFolder(ctx)
		if err != nil {
			return err
		}
		out, err = toJSON(map[string]any{"folder": f, "chosen": ok})
		return err
	})
	return out, err
}

// ListFolders is the JSON array of the folders directly in path on the
// server: [{"name","path"}], sorted by name.
func (c *Core) ListFolders(op, path string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		es, err := c.app.ListFolders(ctx, path)
		if err != nil {
			return err
		}
		out, err = toJSON(encodeFolders(es))
		return err
	})
	return out, err
}

// SetPhotosFolder chooses the Photos folder (shared with the web UI).
func (c *Core) SetPhotosFolder(op, folder string) error {
	return c.run(op, func(ctx context.Context) error { return c.app.SetPhotosFolder(ctx, folder) })
}

// Timeline merges the phone's assets (a JSON array) with the server, the
// archive and the favorites: {"entries":[...],"partial":bool}.
func (c *Core) Timeline(op, assets string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		phone, err := decodeAssets(assets)
		if err != nil {
			return err
		}
		es, partial, err := c.app.Timeline(ctx, phone)
		if err != nil {
			return err
		}
		out, err = toJSON(encodeTimeline(es, partial))
		return err
	})
	return out, err
}

// Thumbnail of a server picture (an image file's bytes).
func (c *Core) Thumbnail(op, path, etag string, edge int) (out []byte, err error) {
	err = c.run(op, func(ctx context.Context) error {
		out, _, err = c.app.Thumbnail(ctx, path, etag, edge)
		return err
	})
	return out, err
}

// ArchiveThumbnail of an archived item (a JPEG).
func (c *Core) ArchiveThumbnail(op, id string) (out []byte, err error) {
	err = c.run(op, func(ctx context.Context) error {
		out, err = c.app.ArchiveThumbnail(ctx, id)
		return err
	})
	return out, err
}

// Actions.

// Backup uploads one phone picture (asset JSON with path); returns the result's JSON.
func (c *Core) Backup(op, asset string, p Progress) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		a, err := decodeAsset(asset)
		if err != nil {
			return err
		}
		r, err := c.app.Backup(ctx, a, bytesProgress(p))
		if err != nil {
			return err
		}
		out, err = toJSON(encodeBackup(r))
		return err
	})
	return out, err
}

// Mkdir creates a server folder and returns its path.
func (c *Core) Mkdir(op, parent, name string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		out, err = c.app.Mkdir(ctx, parent, name)
		return err
	})
	return out, err
}

// Move moves a server file into a folder and returns its new path.
func (c *Core) Move(op, from, toFolder string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		out, err = c.app.Move(ctx, from, toFolder)
		return err
	})
	return out, err
}

// DeleteServer deletes a server file if it is still the version etag.
func (c *Core) DeleteServer(op, path, etag string) error {
	return c.run(op, func(ctx context.Context) error { return c.app.DeleteServer(ctx, path, etag) })
}

// Download saves a server picture to the cache and returns the local file.
func (c *Core) Download(op, path string, p Progress) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		out, err = c.app.Download(ctx, path, bytesProgress(p))
		return err
	})
	return out, err
}

// Star makes a server picture a favorite and returns its hash.
func (c *Core) Star(op, path string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		out, err = c.app.Star(ctx, path)
		return err
	})
	return out, err
}

// Unstar removes the favorite with this hash.
func (c *Core) Unstar(op, sha string) error {
	return c.run(op, func(ctx context.Context) error { return c.app.Unstar(ctx, sha) })
}

// Confirm checks by hash that a phone picture (asset JSON with path) is the
// server file, and pairs them if so.
func (c *Core) Confirm(op, asset, serverPath string) (out bool, err error) {
	err = c.run(op, func(ctx context.Context) error {
		a, err := decodeAsset(asset)
		if err != nil {
			return err
		}
		out, err = c.app.Confirm(ctx, a, serverPath)
		return err
	})
	return out, err
}

// The archive.

// ArchiveList: {"items":[...],"truncated":bool,"problems":int}.
func (c *Core) ArchiveList(op string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		recs, onDrive, truncated, problems, err := c.app.ArchiveList(ctx)
		if err != nil {
			return err
		}
		out, err = toJSON(encodeArchive(recs, onDrive, truncated, problems))
		return err
	})
	return out, err
}

// Archive moves a server file to the S3 storage; thumb is an optional picture
// made by the app (a video frame). Returns the item's JSON.
func (c *Core) Archive(op, path string, thumb []byte, p Progress) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		rec, err := c.app.Archive(ctx, path, thumb, stageProgress(p))
		if err != nil {
			return err
		}
		out, err = toJSON(encodeRecord(rec, false))
		return err
	})
	return out, err
}

// Restore brings an item back to the server and returns where.
func (c *Core) Restore(op, id string, p Progress) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		out, err = c.app.Restore(ctx, id, stageProgress(p))
		return err
	})
	return out, err
}

// ArchiveDelete removes an item from the archive for good.
func (c *Core) ArchiveDelete(op, id string, keepsFile bool) error {
	return c.run(op, func(ctx context.Context) error { return c.app.ArchiveDelete(ctx, id, keepsFile) })
}

// Rescan: {"rebuilt":n,"orphans":n}.
func (c *Core) Rescan(op string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		rebuilt, orphans, err := c.app.Rescan(ctx)
		if err != nil {
			return err
		}
		out, err = toJSON(map[string]int{"rebuilt": rebuilt, "orphans": orphans})
		return err
	})
	return out, err
}

// The trash.

// TrashPut copies a phone picture (asset JSON with path) into the trash;
// remove the original only after it succeeded. Returns the item's JSON.
func (c *Core) TrashPut(op, asset string) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		a, err := decodeAsset(asset)
		if err != nil {
			return err
		}
		it, err := c.app.TrashPut(ctx, a)
		if err != nil {
			return err
		}
		out, err = toJSON(encodeTrashItem(it))
		return err
	})
	return out, err
}

// TrashList is the JSON array of the trash's items.
func (c *Core) TrashList() (out string, err error) {
	err = c.local(func() error {
		items, err := c.app.TrashList()
		if err != nil {
			return err
		}
		out, err = toJSON(encodeTrash(items))
		return err
	})
	return out, err
}

// TrashPath is the file of a trash item.
func (c *Core) TrashPath(id string) (out string, err error) {
	err = c.local(func() error { out, err = c.app.TrashPath(id); return err })
	return out, err
}

// TrashRemove deletes a trash item for good.
func (c *Core) TrashRemove(id string) error {
	return c.local(func() error { return c.app.TrashRemove(id) })
}

// TrashEmpty empties the trash.
func (c *Core) TrashEmpty() error { return c.local(c.app.TrashEmpty) }

// TrashSize is the bytes the trash takes.
func (c *Core) TrashSize() (out int64, err error) {
	err = c.local(func() error { out, err = c.app.TrashSize(); return err })
	return out, err
}

// PurgeTrash removes the items older than the settings' trashDays.
func (c *Core) PurgeTrash() (out int, err error) {
	err = c.local(func() error { out, err = c.app.PurgeTrash(time.Now()); return err })
	return out, err
}

// Sync.

// Settings is the settings' JSON.
func (c *Core) Settings() (out string, err error) {
	err = c.local(func() error {
		s, err := c.app.Settings()
		if err != nil {
			return err
		}
		out, err = toJSON(s)
		return err
	})
	return out, err
}

// SetSettings changes the settings given in the JSON object; the others stay.
func (c *Core) SetSettings(settings string) error {
	return c.local(func() error {
		s, err := c.app.Settings()
		if err != nil {
			return err
		}
		if err := json.Unmarshal([]byte(settings), &s); err != nil {
			return fmt.Errorf("mobile: bad settings JSON: %w", odraz.ErrInvalidPath)
		}
		base := path.Clean("/" + s.Base)
		if !strings.HasPrefix(s.Base, "/") || scaffold.Inside(base) || base == "/" {
			return fmt.Errorf("mobile: %q cannot be the backup folder: %w", s.Base, odraz.ErrInvalidPath)
		}
		s.Base = base
		if s.TrashDays < 1 {
			return fmt.Errorf("mobile: the trash keeps pictures at least a day: %w", odraz.ErrInvalidPath)
		}
		return c.app.SetSettings(s)
	})
}

// Sync runs automatic sync once, within budgetSeconds (0: no limit), and
// returns the run's status JSON. The app's background worker calls it too.
func (c *Core) Sync(op string, src AssetSource, budgetSeconds int64, p Progress) (out string, err error) {
	err = c.run(op, func(ctx context.Context) error {
		if src == nil {
			return fmt.Errorf("mobile: Sync needs an asset source: %w", odraz.ErrInvalidPath)
		}
		var progress func(done, total int)
		if p != nil {
			progress = func(done, total int) { p.Update("", int64(done), int64(total)) }
		}
		st, err := c.app.Sync(ctx, sourceAdapter{src}, time.Duration(budgetSeconds)*time.Second, progress)
		if err != nil {
			return err
		}
		if st.Stopped == "cancelled" {
			return context.Canceled // as every cancelled call: code "cancelled"
		}
		out, err = toJSON(encodeStatus(st))
		return err
	})
	return out, err
}

// SyncStatus is the last run's status JSON.
func (c *Core) SyncStatus() (out string, err error) {
	err = c.local(func() error {
		st, err := c.app.SyncStatus()
		if err != nil {
			return err
		}
		out, err = toJSON(encodeStatus(st))
		return err
	})
	return out, err
}

var _ autosync.Source = sourceAdapter{}
