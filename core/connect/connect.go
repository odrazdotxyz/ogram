// Package connect keeps the core's connections: one server and one S3 storage.
// What is not secret is kept in <data>/connections.json; secrets go only to the
// app's SecretStore (Keychain, Keystore), under the account IDs ServerID and
// ArchiveID.
package connect

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/ogram/core/index"

	_ "github.com/odrazdotxyz/odraz-go-sdk/drivers/s3"     // adapters
	_ "github.com/odrazdotxyz/odraz-go-sdk/drivers/webdav" //
	_ "github.com/odrazdotxyz/odraz-go-sdk/vendors/nextcloud"
	_ "github.com/odrazdotxyz/odraz-go-sdk/vendors/opencloud"
)

// Account IDs in the SecretStore.
const (
	ServerID  = "server"
	ArchiveID = "archive"
)

const bookFile = "connections.json"

// Server is the connected server, without secrets. Config is the account's
// non-secret configuration.
type Server struct {
	Adapter, URL, Label, Method, DriveID, OwnerID string
	Config                                        map[string]string
}

// Account is the server's account, to open it with the SecretStore.
func (s Server) Account() accounts.Account {
	cfg := make(map[string]string, len(s.Config))
	for k, v := range s.Config {
		cfg[k] = v
	}
	return accounts.Account{ID: ServerID, Label: s.Label, Adapter: s.Adapter, Config: cfg}
}

type bookData struct {
	Version int               `json:"version"`
	Server  *Server           `json:"server,omitempty"`
	Archive *accounts.Account `json:"archive,omitempty"`
}

// Book is the connections file. It is safe for concurrent use.
type Book struct {
	path string
	mu   sync.Mutex
	data bookData
}

// Load reads <dir>/connections.json. A missing file is an empty book; a
// damaged one is set aside as connections.json.bad and the book starts empty.
func Load(dir string) (*Book, error) {
	b := &Book{path: filepath.Join(dir, bookFile), data: bookData{Version: 1}}
	raw, err := os.ReadFile(b.path)
	switch {
	case errors.Is(err, os.ErrNotExist):
		return b, nil
	case err != nil:
		return nil, err
	}
	var d bookData
	if json.Unmarshal(raw, &d) != nil || d.Version != 1 {
		_ = os.Rename(b.path, b.path+".bad")
		return b, nil
	}
	b.data = d
	return b, nil
}

// Server returns the connected server.
func (b *Book) Server() (Server, bool) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.data.Server == nil {
		return Server{}, false
	}
	return *b.data.Server, true
}

// SetServer saves s as the server.
func (b *Book) SetServer(s Server) error {
	return b.change(func(d *bookData) { d.Server = &s })
}

// ClearServer forgets the server (not its secrets: see RemoveServer).
func (b *Book) ClearServer() error { return b.change(func(d *bookData) { d.Server = nil }) }

// Archive returns the S3 storage's account.
func (b *Book) Archive() (accounts.Account, bool) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.data.Archive == nil {
		return accounts.Account{}, false
	}
	return *b.data.Archive, true
}

// SetArchive saves the S3 storage's account (its Config, never its keys).
func (b *Book) SetArchive(a accounts.Account) error {
	return b.change(func(d *bookData) { d.Archive = &a })
}

// ClearArchive forgets the S3 storage.
func (b *Book) ClearArchive() error { return b.change(func(d *bookData) { d.Archive = nil }) }

func (b *Book) change(f func(*bookData)) error {
	b.mu.Lock()
	defer b.mu.Unlock()
	next := b.data
	f(&next)
	raw, err := json.MarshalIndent(next, "", "  ")
	if err != nil {
		return err
	}
	if err := writeAtomic(b.path, raw); err != nil {
		return err
	}
	b.data = next
	return nil
}

// writeAtomic writes data to path through a temporary file, mode 0600.
func writeAtomic(path string, data []byte) error {
	tmp, err := os.CreateTemp(filepath.Dir(path), "."+filepath.Base(path)+".*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if err := tmp.Chmod(0o600); err != nil {
		tmp.Close()
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Sync(); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), path)
}

// CleanURL checks a server address: http(s)://host[:port][/path], without a
// user name or password (they would end up in connections.json), query or
// fragment. Spaces around it and a trailing "/" are dropped.
func CleanURL(raw string) (string, error) {
	s := strings.TrimRight(strings.TrimSpace(raw), "/")
	u, err := url.Parse(s)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" || u.User != nil ||
		u.RawQuery != "" || u.Fragment != "" || strings.Contains(s, "@") {
		return "", fmt.Errorf("connect: a server address is http(s)://host[:port][/path], without a user name or password: %w", odraz.ErrInvalidPath)
	}
	return s, nil
}

// ConnectForm connects the server with a form login (WebDAV password,
// Nextcloud app password, OpenCloud app token): the secrets go to store, the
// rest to the book. A server already connected is ErrExists. On any failure
// nothing is kept.
func ConnectForm(ctx context.Context, b *Book, store accounts.SecretStore, adapter, method string, values map[string]string) (srv Server, err error) {
	if _, ok := b.Server(); ok {
		return Server{}, fmt.Errorf("connect: a server is already connected: %w", odraz.ErrExists)
	}
	if u, ok := values["url"]; ok {
		if _, err := CleanURL(u); err != nil {
			return Server{}, err
		}
	}
	defer func() {
		if err != nil {
			_ = store.Delete(context.WithoutCancel(ctx), ServerID)
		}
	}()
	acc, err := accounts.Configure(ctx, store, accounts.Account{ID: ServerID, Adapter: adapter}, method, values)
	if err != nil {
		return Server{}, err
	}
	return finish(ctx, b, store, acc, method)
}

// finish validates an account whose secrets are in store, picks its drive and
// saves it as the server.
func finish(ctx context.Context, b *Book, store accounts.SecretStore, acc accounts.Account, method string) (Server, error) {
	if err := accounts.Validate(ctx, acc, store); err != nil {
		return Server{}, err
	}
	h, err := accounts.Open(ctx, acc, store)
	if err != nil {
		return Server{}, err
	}
	d, err := PickDrive(ctx, h)
	if err != nil {
		return Server{}, err
	}
	srv := Server{Adapter: acc.Adapter, URL: acc.Config["url"], Label: acc.Label, Method: method,
		DriveID: d.ID, OwnerID: d.OwnerID, Config: acc.Config}
	if err := b.SetServer(srv); err != nil {
		return Server{}, err
	}
	return srv, nil
}

// PickDrive returns the account's personal, writable drive.
func PickDrive(ctx context.Context, h *accounts.Handle) (files.Drive, error) {
	cl, err := files.ForAccount(ctx, h)
	if err != nil {
		return files.Drive{}, err
	}
	drives, err := cl.Drives(ctx)
	if err != nil {
		return files.Drive{}, err
	}
	for _, d := range drives {
		if d.Kind == files.DrivePersonal && !d.ReadOnly {
			if err := checkOwner(h.Account.Adapter, d); err != nil {
				return files.Drive{}, err
			}
			return d, nil
		}
	}
	return files.Drive{}, fmt.Errorf("connect: the server offers no personal drive: %w", odraz.ErrNotFound)
}

// checkOwner refuses a Nextcloud drive whose owner the server does not tell:
// the archive names drives by owner, and two users would share a name.
func checkOwner(adapter string, d files.Drive) error {
	if adapter == "nextcloud" && d.OwnerID == "" {
		return fmt.Errorf("connect: the server does not say whose drive this is: %w", odraz.ErrUnsupported)
	}
	return nil
}

// OpenServer opens the connected server's drive.
func OpenServer(ctx context.Context, b *Book, store accounts.SecretStore) (files.FS, Server, error) {
	srv, ok := b.Server()
	if !ok {
		return nil, Server{}, fmt.Errorf("connect: no server is connected: %w", odraz.ErrNotFound)
	}
	h, err := accounts.Open(ctx, srv.Account(), store)
	if err != nil {
		return nil, Server{}, err
	}
	cl, err := files.ForAccount(ctx, h)
	if err != nil {
		return nil, Server{}, err
	}
	fsys, err := cl.OpenDrive(ctx, srv.DriveID)
	if err != nil {
		return nil, Server{}, err
	}
	return fsys, srv, nil
}

// RemoveServer forgets the server: its secrets, the book's entry and every
// pair of the index.
func RemoveServer(ctx context.Context, b *Book, store accounts.SecretStore, ix *index.Index) error {
	if err := store.Delete(ctx, ServerID); err != nil {
		return err
	}
	if ix != nil {
		if err := ix.Reset(); err != nil {
			return err
		}
	}
	return b.ClearServer()
}
