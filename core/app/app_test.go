package app

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"image"
	"image/png"
	"net"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/odrazdotxyz/archive-companion/fakefs"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/ogram/core/internal/testdav"
	"github.com/odrazdotxyz/ogram/core/photo"
	"github.com/odrazdotxyz/ogram/core/timeline"
	"github.com/odrazdotxyz/ogram/core/vault"
)

var ctx = context.Background()

func pngBytes(seed int) []byte {
	img := image.NewRGBA(image.Rect(0, 0, 20+seed, 20))
	var b bytes.Buffer
	png.Encode(&b, img)
	return b.Bytes()
}

func newApp(t *testing.T, url string) (*App, *fakefs.FS, *fakefs.FS) {
	t.Helper()
	_, drive := testdav.New(url)
	target := fakefs.New()
	old := vault.OpenTarget
	vault.OpenTarget = func(context.Context, accounts.Account, accounts.SecretStore) (files.FS, error) { return target, nil }
	t.Cleanup(func() { vault.OpenTarget = old })
	a, err := Open(t.TempDir(), t.TempDir(), accounts.NewMemoryStore())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { a.Close() })
	if _, err := a.ConnectForm(ctx, testdav.Name, "basic", map[string]string{"url": url, accounts.SecretUsername: "alice", accounts.SecretPassword: "right"}); err != nil {
		t.Fatal(err)
	}
	return a, drive, target
}

func phoneAsset(t *testing.T, id string, data []byte, taken time.Time) photo.Asset {
	p := filepath.Join(t.TempDir(), id+".png")
	os.WriteFile(p, data, 0o600)
	return photo.Asset{ID: id, Name: id + ".png", Path: p, Size: int64(len(data)), Taken: taken, Kind: photo.Image, Folder: "Camera"}
}

func TestOpenTwiceIsAnError(t *testing.T) {
	dir := t.TempDir()
	a, err := Open(dir, t.TempDir(), accounts.NewMemoryStore())
	if err != nil {
		t.Fatal(err)
	}
	defer a.Close()
	start := time.Now()
	if b, err := Open(dir, t.TempDir(), accounts.NewMemoryStore()); err == nil {
		b.Close()
		t.Fatal("a second Open of the same data folder succeeded")
	}
	if time.Since(start) > 5*time.Second {
		t.Fatal("took too long")
	}
}

func TestTimelineEndToEnd(t *testing.T) {
	a, drive, _ := newApp(t, "https://app-e2e.example")
	t0 := time.Date(2026, 11, 30, 9, 0, 0, 0, time.UTC)
	drive.Put("/Pictures/server.png", pngBytes(1))
	drive.Put("/Pictures/old.png", pngBytes(2))
	if err := a.SetPhotosFolder(ctx, "/Pictures"); err != nil {
		t.Fatal(err)
	}
	if err := a.ConnectS3(ctx, "https://s3.example.org", "", "photos", "", "K", "S"); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Archive(ctx, "/Pictures/old.png", nil, nil); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Star(ctx, "/Pictures/server.png"); err != nil {
		t.Fatal(err)
	}
	backed := phoneAsset(t, "A", pngBytes(3), t0)
	if _, err := a.Backup(ctx, backed, nil); err != nil {
		t.Fatal(err)
	}
	only := phoneAsset(t, "B", pngBytes(4), t0.Add(time.Minute))
	es, partial, err := a.Timeline(ctx, []photo.Asset{backed, only})
	if err != nil || partial {
		t.Fatalf("Timeline: partial %v, %v", partial, err)
	}
	states := map[string]timeline.State{}
	for _, e := range es {
		switch {
		case e.Phone != nil:
			states[e.Phone.ID] = e.State
		case e.Server != nil:
			states[e.Server.Path] = e.State
			if e.Server.Path == "/Pictures/server.png" && !e.Server.Favorite {
				t.Error("the starred picture has no star")
			}
		case e.Archive != nil:
			states["archived:"+e.Archive.Name] = e.State
		}
	}
	want := map[string]timeline.State{"A": timeline.Both, "B": timeline.PhoneOnly,
		"/Pictures/server.png": timeline.ServerOnly, "archived:old.png": timeline.Archived}
	if fmt.Sprint(states) != fmt.Sprint(want) {
		t.Fatalf("states = %v, want %v", states, want)
	}
}

func TestTimelineWithAnOfflineArchive(t *testing.T) {
	a, drive, _ := newApp(t, "https://app-offline.example")
	drive.Put("/Pictures/server.png", pngBytes(1))
	if err := a.SetPhotosFolder(ctx, "/Pictures"); err != nil {
		t.Fatal(err)
	}
	drive.Before = func(op, p string) error {
		if op == "list" && p == "/.odraz/archive/photos" {
			return &net.OpError{Op: "read", Err: errors.New("connection reset")}
		}
		return nil
	}
	es, partial, err := a.Timeline(ctx, nil)
	if err != nil || !partial || len(es) != 1 {
		t.Fatalf("Timeline = %d entries, partial %v, %v", len(es), partial, err)
	}
}

func TestReconnectReopens(t *testing.T) {
	a, drive, _ := newApp(t, "https://first.example")
	drive.Put("/Photos/ogram/2026/11/first.png", pngBytes(1))
	if es, _, err := a.Timeline(ctx, nil); err != nil || len(es) != 1 {
		t.Fatalf("first: %d %v", len(es), err)
	}
	if err := a.RemoveServer(ctx); err != nil {
		t.Fatal(err)
	}
	_, second := testdav.New("https://second.example")
	second.Put("/Photos/ogram/2026/11/second-a.png", pngBytes(2))
	second.Put("/Photos/ogram/2026/11/second-b.png", pngBytes(3))
	if _, err := a.ConnectForm(ctx, testdav.Name, "basic", map[string]string{"url": "https://second.example", accounts.SecretUsername: "alice", accounts.SecretPassword: "right"}); err != nil {
		t.Fatal(err)
	}
	es, _, err := a.Timeline(ctx, nil)
	if err != nil || len(es) != 2 || es[0].Server.Name == "first.png" {
		t.Fatalf("second: %+v %v", es, err)
	}
}

func TestNoServerTimelineIsThePhone(t *testing.T) {
	a, err := Open(t.TempDir(), t.TempDir(), accounts.NewMemoryStore())
	if err != nil {
		t.Fatal(err)
	}
	defer a.Close()
	es, partial, err := a.Timeline(ctx, []photo.Asset{{ID: "A", Name: "a.png", Kind: photo.Image}})
	if err != nil || partial || len(es) != 1 || es[0].State != timeline.PhoneOnly {
		t.Fatalf("%+v %v %v", es, partial, err)
	}
}

type noAssets struct{}

func (noAssets) List(context.Context) ([]photo.Asset, error)       { return nil, nil }
func (noAssets) Open(context.Context, string) (photo.Asset, error) { return photo.Asset{}, nil }
func (noAssets) Release(string)                                    {}

func TestSyncWithARevokedPasswordSaysSo(t *testing.T) {
	a, _, _ := newApp(t, "https://revoked.example")
	srv, _ := testdav.New("https://revoked.example") // the server now wants another password
	srv.Password = "changed"
	st, err := a.Sync(ctx, noAssets{}, time.Minute, nil)
	if err != nil || st.Stopped != "auth" {
		t.Fatalf("status = %+v %v", st, err)
	}
	if saved, _ := a.SyncStatus(); saved.Stopped != "auth" {
		t.Fatalf("saved = %+v", saved)
	}
}
