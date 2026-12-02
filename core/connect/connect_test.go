package connect

import (
	"bytes"
	"context"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"testing"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/ogram/core/index"
	"github.com/odrazdotxyz/ogram/core/internal/testdav"
)

var ctx = context.Background()

func values(url, pw string) map[string]string {
	return map[string]string{"url": url, accounts.SecretUsername: "alice", accounts.SecretPassword: pw}
}

func setup(t *testing.T, url string) (*Book, *accounts.MemoryStore, string) {
	t.Helper()
	testdav.New(url)
	dir := t.TempDir()
	b, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	return b, accounts.NewMemoryStore(), dir
}

func TestConnectFormSavesWithoutSecrets(t *testing.T) {
	b, store, dir := setup(t, "https://a.example")
	srv, err := ConnectForm(ctx, b, store, testdav.Name, "basic", values("https://a.example", "right"))
	if err != nil {
		t.Fatal(err)
	}
	if srv.URL != "https://a.example" || srv.DriveID != "home" || srv.OwnerID != "alice" || srv.Method != "basic" {
		t.Fatalf("server = %+v", srv)
	}
	if pw, err := store.Get(ctx, ServerID, accounts.SecretPassword); err != nil || string(pw) != "right" {
		t.Fatalf("password in store: %q %v", pw, err)
	}
	b2, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	if got, ok := b2.Server(); !ok || got.URL != srv.URL {
		t.Fatalf("reloaded = %+v %v", got, ok)
	}
	fsys, _, err := OpenServer(ctx, b2, store)
	if err != nil || fsys == nil {
		t.Fatalf("OpenServer: %v", err)
	}
	data, _ := os.ReadFile(filepath.Join(dir, "connections.json"))
	if !bytes.Contains(data, []byte("https://a.example")) || bytes.Contains(data, []byte("right")) {
		t.Fatalf("connections.json = %s", data)
	}
}

func TestWrongPasswordLeavesNothing(t *testing.T) {
	b, store, _ := setup(t, "https://b.example")
	if _, err := ConnectForm(ctx, b, store, testdav.Name, "basic", values("https://b.example", "wrong")); !errors.Is(err, odraz.ErrAuth) {
		t.Fatalf("err = %v", err)
	}
	if _, err := store.Get(ctx, ServerID, accounts.SecretPassword); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatal("the password stayed in the store")
	}
	if _, ok := b.Server(); ok {
		t.Fatal("a server was saved")
	}
}

func TestSecondServerIsRefused(t *testing.T) {
	b, store, _ := setup(t, "https://c.example")
	if _, err := ConnectForm(ctx, b, store, testdav.Name, "basic", values("https://c.example", "right")); err != nil {
		t.Fatal(err)
	}
	if _, err := ConnectForm(ctx, b, store, testdav.Name, "basic", values("https://c.example", "right")); !errors.Is(err, odraz.ErrExists) {
		t.Fatalf("err = %v", err)
	}
	// The first one's secrets are untouched.
	if _, err := store.Get(ctx, ServerID, accounts.SecretPassword); err != nil {
		t.Fatal(err)
	}
}

func TestRemoveServerForgetsEverything(t *testing.T) {
	b, store, dir := setup(t, "https://d.example")
	if _, err := ConnectForm(ctx, b, store, testdav.Name, "basic", values("https://d.example", "right")); err != nil {
		t.Fatal(err)
	}
	ix, err := index.Open(filepath.Join(dir, "index.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer ix.Close()
	if err := ix.Put(index.Pair{AssetID: "A", ServerPath: "/x"}); err != nil {
		t.Fatal(err)
	}
	if err := RemoveServer(ctx, b, store, ix); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Get(ctx, ServerID, accounts.SecretPassword); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatal("secret kept")
	}
	if _, ok := b.Server(); ok {
		t.Fatal("server kept")
	}
	if all, _ := ix.All(); len(all) != 0 {
		t.Fatal("index kept")
	}
	if _, _, err := OpenServer(ctx, b, store); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatalf("OpenServer after remove: %v", err)
	}
}

func TestDamagedBookStartsEmpty(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "connections.json"), []byte("{oops"), 0o600); err != nil {
		t.Fatal(err)
	}
	b, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := b.Server(); ok {
		t.Fatal("damaged book has a server")
	}
	if err := b.SetServer(Server{Adapter: "x", URL: "https://x"}); err != nil {
		t.Fatal(err)
	}
}

func TestNoSecretInTheDataFolder(t *testing.T) {
	b, store, dir := setup(t, "https://e.example")
	vals := values("https://e.example", "right")
	testdav.Add(&testdav.Server{URL: "https://e.example", Password: "Sup3r-Secret-pw",
		Drives: []files.Drive{{ID: "home", Kind: files.DrivePersonal, OwnerID: "alice"}},
		FS:     map[string]files.FS{"home": nil}})
	vals[accounts.SecretPassword] = "Sup3r-Secret-pw"
	if _, err := ConnectForm(ctx, b, store, testdav.Name, "basic", vals); err != nil {
		t.Fatal(err)
	}
	assertNoSecretFiles(t, dir, "Sup3r-Secret-pw")
}

func assertNoSecretFiles(t *testing.T, dir string, secrets ...string) {
	t.Helper()
	filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			data, _ := os.ReadFile(p)
			for _, s := range secrets {
				if bytes.Contains(data, []byte(s)) {
					t.Errorf("%s holds a secret", p)
				}
			}
		}
		return nil
	})
}

func TestPickDrive(t *testing.T) {
	cases := []struct {
		drives []files.Drive
		want   string
		err    error
	}{
		{[]files.Drive{{ID: "p", Kind: files.DriveProject}, {ID: "ro", Kind: files.DrivePersonal, ReadOnly: true, OwnerID: "a"}, {ID: "me", Kind: files.DrivePersonal, OwnerID: "a"}}, "me", nil},
		{[]files.Drive{{ID: "p", Kind: files.DriveProject}}, "", odraz.ErrNotFound},
	}
	for i, c := range cases {
		url := "https://pick" + string(rune('a'+i))
		testdav.Add(&testdav.Server{URL: url, Password: "right", Drives: c.drives, FS: map[string]files.FS{}})
		h, err := accounts.Open(ctx, accounts.Account{ID: "t", Adapter: testdav.Name, Config: map[string]string{"url": url}}, storeWith("right"))
		if err != nil {
			t.Fatal(err)
		}
		d, err := PickDrive(ctx, h)
		if !errors.Is(err, c.err) || (c.err == nil && d.ID != c.want) {
			t.Errorf("case %d: %+v %v", i, d, err)
		}
	}
	// A Nextcloud drive without an owner cannot be archived from: refused.
	if err := checkOwner("nextcloud", files.Drive{ID: "personal", Kind: files.DrivePersonal}); !errors.Is(err, odraz.ErrUnsupported) {
		t.Fatalf("nextcloud without owner: %v", err)
	}
	if err := checkOwner("webdav", files.Drive{ID: "default", Kind: files.DrivePersonal}); err != nil {
		t.Fatalf("webdav without owner: %v", err)
	}
}

func storeWith(pw string) *accounts.MemoryStore {
	s := accounts.NewMemoryStore()
	s.Put(ctx, "t", accounts.SecretUsername, []byte("alice"))
	s.Put(ctx, "t", accounts.SecretPassword, []byte(pw))
	return s
}

func TestURLWithCredentialsIsRefused(t *testing.T) {
	b, store, dir := setup(t, "https://g.example")
	vals := values("https://alice:Sup3r-Secret-pw@g.example", "right")
	if _, err := ConnectForm(ctx, b, store, testdav.Name, "basic", vals); !errors.Is(err, odraz.ErrInvalidPath) {
		t.Fatalf("err = %v", err)
	}
	assertNoSecretFiles(t, dir, "Sup3r-Secret-pw")
}
