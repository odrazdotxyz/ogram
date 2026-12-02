// Package testdav is a server adapter for the core's tests: accounts of the
// adapter "testdav" open in-memory drives (fakefs) of a Server registered by
// its URL. It is registered with the SDK when imported. Tests only.
package testdav

import (
	"context"
	"fmt"
	"sync"

	"github.com/odrazdotxyz/archive-companion/fakefs"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
)

// Name is the adapter's name.
const Name = "testdav"

// Server is a fake server: its drives, the password it accepts and the bearer
// token it accepts.
type Server struct {
	URL      string
	Password string
	Token    string
	Drives   []files.Drive
	FS       map[string]files.FS // by drive ID
	// Hang makes opening a drive wait until its context ends, as a server
	// behind a black-holed network.
	Hang bool
}

var (
	mu      sync.Mutex
	servers = map[string]*Server{}
)

// New registers a server at url with one personal drive "home" owned by
// "alice", backed by a fresh fakefs, accepting password "right".
func New(url string) (*Server, *fakefs.FS) {
	d := fakefs.New()
	s := &Server{URL: url, Password: "right",
		Drives: []files.Drive{{ID: "home", Name: "Home", Kind: files.DrivePersonal, OwnerID: "alice"}},
		FS:     map[string]files.FS{"home": d}}
	Add(s)
	return s, d
}

// Add registers s by its URL, replacing any earlier one.
func Add(s *Server) { mu.Lock(); defer mu.Unlock(); servers[s.URL] = s }

func lookup(env *accounts.Env) (*Server, error) {
	mu.Lock()
	defer mu.Unlock()
	s := servers[env.Account.Config["url"]]
	if s == nil {
		return nil, fmt.Errorf("testdav: no server at %q: %w", env.Account.Config["url"], odraz.ErrNotFound)
	}
	c, err := env.Creds.Credentials(context.Background())
	if err != nil {
		return nil, err
	}
	switch {
	case c.Kind == accounts.CredBearer && s.Token != "" && c.AccessToken == s.Token:
	case c.Kind == accounts.CredBasic && c.Password == s.Password:
	default:
		return nil, fmt.Errorf("testdav: wrong credentials: %w", odraz.ErrAuth)
	}
	return s, nil
}

type client struct{ s *Server }

func (c client) Drives(context.Context) ([]files.Drive, error) { return c.s.Drives, nil }

func (c client) OpenDrive(ctx context.Context, id string) (files.FS, error) {
	if c.s.Hang {
		<-ctx.Done()
		return nil, ctx.Err()
	}
	fs := c.s.FS[id]
	if fs == nil {
		return nil, fmt.Errorf("testdav: no drive %q: %w", id, odraz.ErrNotFound)
	}
	return fs, nil
}

func init() {
	accounts.Register(accounts.Adapter{
		Name: Name, Label: "Test server",
		AuthMethods: []accounts.AuthMethod{{
			ID: "basic", Label: "Username and password", Kind: accounts.AuthForm,
			Fields: []accounts.Field{
				{Name: accounts.SecretUsername, Label: "Username", Type: accounts.FieldText, Required: true},
				{Name: accounts.SecretPassword, Label: "Password", Type: accounts.FieldSecret, Required: true, Secret: true},
			},
		}, {ID: "oidc", Label: "Browser", Kind: accounts.AuthBrowser}},
		Fields: []accounts.Field{{Name: "url", Label: "Server URL", Type: accounts.FieldURL, Required: true}},
		Domains: map[accounts.Domain]any{files.Domain: files.Factory(func(ctx context.Context, env *accounts.Env) (files.Client, error) {
			s, err := lookup(env)
			if err != nil {
				return nil, err
			}
			return client{s}, nil
		})},
		Validate: func(ctx context.Context, env *accounts.Env) error { _, err := lookup(env); return err },
	})
}
