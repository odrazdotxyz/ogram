package serverops

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/odrazdotxyz/archive-companion/fakefs"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/favorites"
	"github.com/odrazdotxyz/ogram/core/index"
	"github.com/odrazdotxyz/ogram/core/photo"
)

var ctx = context.Background()

func sum(b []byte) string { s := sha256.Sum256(b); return hex.EncodeToString(s[:]) }

func newIndex(t *testing.T) *index.Index {
	ix, err := index.Open(filepath.Join(t.TempDir(), "i.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ix.Close() })
	return ix
}

func TestMkdirSafeAndIdempotent(t *testing.T) {
	d := fakefs.New()
	d.Put("/P/x", nil)
	p, err := Mkdir(ctx, d, "/P", "../Holidays\x07")
	if err != nil || p != "/P/Holidays" {
		t.Fatalf("Mkdir = %q %v", p, err)
	}
	if st, err := d.Stat(ctx, p); err != nil || !st.IsDir {
		t.Fatalf("not a folder: %+v %v", st, err)
	}
	if p2, err := Mkdir(ctx, d, "/P", "Holidays"); err != nil || p2 != p {
		t.Fatalf("again: %q %v", p2, err)
	}
	if _, err := Mkdir(ctx, d, "/P", "x"); !errors.Is(err, odraz.ErrExists) {
		t.Fatalf("over a file: %v", err)
	}
	if _, err := Mkdir(ctx, d, "/P", ""); !errors.Is(err, odraz.ErrInvalidPath) {
		t.Fatalf("empty name: %v", err)
	}
}

// moveFS adds a native, no-overwrite Move to the fake.
type moveFS struct{ *fakefs.FS }

func (m moveFS) Move(ctx context.Context, from, to string, overwrite bool) error {
	if m.FS.Has(to) && !overwrite {
		return odraz.ErrExists
	}
	data := m.FS.Data(from)
	if data == nil {
		return odraz.ErrNotFound
	}
	m.FS.Put(to, data)
	return m.FS.Delete(ctx, from, false)
}

func TestMoveNeverOverwritesAndUpdatesTheIndex(t *testing.T) {
	for _, c := range []struct {
		name string
		fs   func() (files.FS, *fakefs.FS)
	}{
		{"native move", func() (files.FS, *fakefs.FS) { f := fakefs.New(); return moveFS{f}, f }},
		{"copy and delete", func() (files.FS, *fakefs.FS) { f := fakefs.New(); return f, f }},
	} {
		t.Run(c.name, func(t *testing.T) {
			d, f := c.fs()
			ix := newIndex(t)
			f.Put("/A/IMG_1.jpg", []byte("mine"))
			f.Put("/B/IMG_1.jpg", []byte("theirs"))
			if err := ix.Put(index.Pair{AssetID: "a1", ServerPath: "/A/IMG_1.jpg", Size: 4}); err != nil {
				t.Fatal(err)
			}
			to, err := Move(ctx, d, ix, "/A/IMG_1.jpg", "/B")
			if err != nil || to != "/B/IMG_1 (2).jpg" {
				t.Fatalf("Move = %q %v", to, err)
			}
			if string(f.Data("/B/IMG_1.jpg")) != "theirs" || string(f.Data(to)) != "mine" || f.Has("/A/IMG_1.jpg") {
				t.Fatal("files are wrong")
			}
			if p, ok, _ := ix.ByAsset("a1"); !ok || p.ServerPath != to || p.ETag == "" {
				t.Fatalf("pair = %+v %v", p, ok)
			}
		})
	}
}

func TestDeleteKeepsAChangedFile(t *testing.T) {
	d := fakefs.New()
	ix := newIndex(t)
	d.Put("/P/a.jpg", []byte("v1"))
	seen, _ := d.Stat(ctx, "/P/a.jpg")
	d.Put("/P/a.jpg", []byte("v2")) // changed on another device since
	if err := Delete(ctx, d, ix, "/P/a.jpg", seen.ETag); !errors.Is(err, odraz.ErrChanged) {
		t.Fatalf("err = %v", err)
	}
	if !d.Has("/P/a.jpg") {
		t.Fatal("a changed file was deleted")
	}
	now, _ := d.Stat(ctx, "/P/a.jpg")
	ix.Put(index.Pair{AssetID: "a1", ServerPath: "/P/a.jpg"})
	if err := Delete(ctx, d, ix, "/P/a.jpg", now.ETag); err != nil || d.Has("/P/a.jpg") {
		t.Fatalf("delete: %v", err)
	}
	if _, ok, _ := ix.ByAsset("a1"); ok {
		t.Fatal("pair kept")
	}
	if err := Delete(ctx, d, ix, "/P/b.jpg", ""); !errors.Is(err, odraz.ErrInvalidPath) {
		t.Fatalf("no etag: %v", err)
	}
}

func TestDeleteWithoutConditionalDelete(t *testing.T) {
	d := fakefs.New()
	d.NoConditionalDelete = true
	d.Put("/P/a.jpg", []byte("v1"))
	seen, _ := d.Stat(ctx, "/P/a.jpg")
	d.Put("/P/a.jpg", []byte("v2"))
	if err := Delete(ctx, d, nil, "/P/a.jpg", seen.ETag); !errors.Is(err, odraz.ErrChanged) || !d.Has("/P/a.jpg") {
		t.Fatalf("changed: %v", err)
	}
	now, _ := d.Stat(ctx, "/P/a.jpg")
	if err := Delete(ctx, d, nil, "/P/a.jpg", now.ETag); err != nil || d.Has("/P/a.jpg") {
		t.Fatalf("unchanged: %v", err)
	}
}

func TestReservedFolderIsRefused(t *testing.T) {
	d := fakefs.New()
	d.Put("/.odraz/manifest.json", []byte("{}"))
	d.Put("/P/a.jpg", []byte("a"))
	ix := newIndex(t)
	checks := map[string]error{}
	_, checks["mkdir"] = Mkdir(ctx, d, "/.odraz", "x")
	_, checks["move from"] = Move(ctx, d, ix, "/.odraz/manifest.json", "/P")
	_, checks["move to"] = Move(ctx, d, ix, "/P/a.jpg", "/.ODRAZ")
	checks["delete"] = Delete(ctx, d, ix, "/.odraz/manifest.json", "e1")
	_, checks["download"] = Download(ctx, d, "/.odraz/manifest.json", t.TempDir(), nil)
	_, checks["star"] = Star(ctx, d, ix, "/.odraz/manifest.json")
	for name, err := range checks {
		if !errors.Is(err, odraz.ErrInvalidPath) {
			t.Errorf("%s: %v", name, err)
		}
	}
	if !d.Has("/.odraz/manifest.json") || !d.Has("/P/a.jpg") {
		t.Fatal("something moved")
	}
}

// hashFS reports a stored hash: either the true one or a wrong one.
type hashFS struct {
	*fakefs.FS
	wrong bool
}

func (h hashFS) SHA256(ctx context.Context, p string) (string, error) {
	if h.wrong {
		return sum([]byte("something else")), nil
	}
	return sum(h.FS.Data(p)), nil
}

func TestDownloadVerifies(t *testing.T) {
	f := fakefs.New()
	f.Put("/P/a.jpg", []byte("content"))
	dir := t.TempDir()
	got, err := Download(ctx, hashFS{FS: f}, "/P/a.jpg", dir, nil)
	if err != nil || got != filepath.Join(dir, "a.jpg") {
		t.Fatalf("Download = %q %v", got, err)
	}
	if data, _ := os.ReadFile(got); string(data) != "content" {
		t.Fatalf("local = %q", data)
	}
	// A second download of the same name gets its own file.
	if again, err := Download(ctx, hashFS{FS: f}, "/P/a.jpg", dir, nil); err != nil || again == got {
		t.Fatalf("again = %q %v", again, err)
	}
	bad := t.TempDir()
	if _, err := Download(ctx, hashFS{FS: f, wrong: true}, "/P/a.jpg", bad, nil); !errors.Is(err, odraz.ErrChecksum) {
		t.Fatalf("err = %v", err)
	}
	if entries, _ := os.ReadDir(bad); len(entries) != 0 {
		t.Fatalf("left %v", entries)
	}
}

// offsetFS records the offsets reads start at.
type offsetFS struct {
	*fakefs.FS
	mu      sync.Mutex
	offsets []int64
}

func (o *offsetFS) Read(ctx context.Context, p string, off, n int64) (io.ReadCloser, error) {
	o.mu.Lock()
	o.offsets = append(o.offsets, off)
	o.mu.Unlock()
	return o.FS.Read(ctx, p, off, n)
}

func TestDownloadResumes(t *testing.T) {
	f := fakefs.New()
	data := bytes.Repeat([]byte("abcdefgh"), 1000)
	f.Put("/P/v.mp4", data)
	f.SetModTime("/P/v.mp4", time.Now().Add(-time.Hour))
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "v.mp4.part"), data[:3000], 0o600); err != nil {
		t.Fatal(err)
	}
	o := &offsetFS{FS: f}
	got, err := Download(ctx, o, "/P/v.mp4", dir, nil)
	if err != nil {
		t.Fatal(err)
	}
	if local, _ := os.ReadFile(got); !bytes.Equal(local, data) {
		t.Fatal("resumed file differs")
	}
	if len(o.offsets) == 0 || o.offsets[0] != 3000 {
		t.Fatalf("offsets = %v", o.offsets)
	}
}

func TestStarUsesTheKnownHash(t *testing.T) {
	d := fakefs.New()
	ix := newIndex(t)
	d.Put("/P/a.jpg", []byte("content"))
	st, _ := d.Stat(ctx, "/P/a.jpg")
	ix.Put(index.Pair{AssetID: "a1", ServerPath: "/P/a.jpg", SHA256: sum([]byte("content")), ETag: st.ETag, Size: st.Size})
	sha, err := Star(ctx, d, ix, "/P/a.jpg")
	if err != nil || sha != sum([]byte("content")) {
		t.Fatalf("Star = %q %v", sha, err)
	}
	if d.Reads("/P/a.jpg") != 0 {
		t.Fatal("the file was read although its hash was known")
	}
}

func TestStarAndUnstar(t *testing.T) {
	d := fakefs.New()
	d.Put("/P/a.jpg", []byte("content"))
	sha, err := Star(ctx, d, nil, "/P/a.jpg")
	if err != nil || sha != sum([]byte("content")) {
		t.Fatalf("Star = %q %v", sha, err)
	}
	marks, _, err := favorites.List(ctx, d)
	if err != nil || len(marks) != 1 || marks[0].Path != "/P/a.jpg" || marks[0].Size != 7 {
		t.Fatalf("marks = %+v %v", marks, err)
	}
	if err := Unstar(ctx, d, sha); err != nil {
		t.Fatal(err)
	}
	if marks, _, _ := favorites.List(ctx, d); len(marks) != 0 {
		t.Fatalf("still starred: %+v", marks)
	}
}

func TestConfirm(t *testing.T) {
	d := fakefs.New()
	ix := newIndex(t)
	d.Put("/P/IMG_1.jpg", []byte("same"))
	d.Put("/P/IMG_2.jpg", []byte("diff"))
	local := filepath.Join(t.TempDir(), "a")
	os.WriteFile(local, []byte("same"), 0o600)
	a := photo.Asset{ID: "a1", Name: "IMG_1.jpg", Path: local, Size: 4}
	if ok, err := Confirm(ctx, d, ix, a, "/P/IMG_2.jpg"); ok || err != nil {
		t.Fatalf("different: %v %v", ok, err)
	}
	if _, ok, _ := ix.ByAsset("a1"); ok {
		t.Fatal("a different file was paired")
	}
	if ok, err := Confirm(ctx, d, ix, a, "/P/IMG_1.jpg"); !ok || err != nil {
		t.Fatalf("same: %v %v", ok, err)
	}
	if p, ok, _ := ix.ByAsset("a1"); !ok || p.ServerPath != "/P/IMG_1.jpg" || p.SHA256 != sum([]byte("same")) || p.ETag == "" || p.Size != 4 {
		t.Fatalf("pair = %+v", p)
	}
}

func starredAt(t *testing.T, d files.FS, path string) bool {
	t.Helper()
	marks, _, err := favorites.List(ctx, d)
	if err != nil {
		t.Fatal(err)
	}
	st, err := d.Stat(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	return favorites.Starred(marks, path, st.Size, "")
}

func TestMoveKeepsTheStar(t *testing.T) {
	f := fakefs.New()
	d := moveFS{f}
	f.Put("/P/a.jpg", []byte("content"))
	if _, err := Star(ctx, d, nil, "/P/a.jpg"); err != nil {
		t.Fatal(err)
	}
	to, err := Move(ctx, d, nil, "/P/a.jpg", "/Album")
	if err != nil {
		t.Fatal(err)
	}
	if !starredAt(t, d, to) {
		t.Fatal("the star was lost by moving the picture in ogram")
	}
}

func TestStarAgainAfterAMoveElsewhere(t *testing.T) {
	d := fakefs.New()
	d.Put("/P/a.jpg", []byte("content"))
	if _, err := Star(ctx, d, nil, "/P/a.jpg"); err != nil {
		t.Fatal(err)
	}
	d.Put("/Album/a.jpg", []byte("content")) // moved with another tool
	d.Delete(ctx, "/P/a.jpg", false)
	if _, err := Star(ctx, d, nil, "/Album/a.jpg"); err != nil {
		t.Fatal(err)
	}
	if !starredAt(t, d, "/Album/a.jpg") {
		t.Fatal("starring again did not take")
	}
}

func TestDeleteDeclinesThePhonePicture(t *testing.T) {
	d := fakefs.New()
	ix := newIndex(t)
	d.Put("/P/a.jpg", []byte("v1"))
	st, _ := d.Stat(ctx, "/P/a.jpg")
	ix.Put(index.Pair{AssetID: "a1", ServerPath: "/P/a.jpg"})
	if err := Delete(ctx, d, ix, "/P/a.jpg", st.ETag); err != nil {
		t.Fatal(err)
	}
	if dec, _ := ix.Declined("a1"); !dec {
		t.Fatal("the phone picture will be backed up again")
	}
}
