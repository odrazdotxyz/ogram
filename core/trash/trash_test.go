package trash

import (
	"bytes"
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"syscall"
	"testing"
	"time"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/ogram/core/photo"
)

var (
	ctx = context.Background()
	t0  = time.Date(2026, 12, 1, 12, 0, 0, 0, time.UTC)
)

func asset(t *testing.T, data []byte) photo.Asset {
	p := filepath.Join(t.TempDir(), "IMG_1.jpg")
	if err := os.WriteFile(p, data, 0o600); err != nil {
		t.Fatal(err)
	}
	return photo.Asset{ID: "a1", Name: "IMG_1.jpg", Path: p, Folder: "Camera", Size: int64(len(data)), Taken: t0.Add(-time.Hour), Kind: photo.Image}
}

func open(t *testing.T) (*Trash, string) {
	dir := filepath.Join(t.TempDir(), "trash")
	tr, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	return tr, dir
}

func TestPutCopiesAndVerifies(t *testing.T) {
	tr, _ := open(t)
	data := bytes.Repeat([]byte("pixel"), 50000)
	it, err := tr.Put(ctx, asset(t, data), t0)
	if err != nil {
		t.Fatal(err)
	}
	if it.Name != "IMG_1.jpg" || it.Folder != "Camera" || it.Size != int64(len(data)) || !it.Deleted.Equal(t0) || len(it.SHA256) != 64 {
		t.Fatalf("item = %+v", it)
	}
	p, err := tr.Path(it.ID)
	if err != nil {
		t.Fatal(err)
	}
	if got, _ := os.ReadFile(p); !bytes.Equal(got, data) {
		t.Fatal("the copy differs")
	}
	if items, err := tr.List(); err != nil || len(items) != 1 || items[0] != it {
		t.Fatalf("List = %+v %v", items, err)
	}
	if n, _ := tr.Size(); n != int64(len(data)) {
		t.Fatalf("Size = %d", n)
	}
}

func TestPutChangedSourceLeavesNothing(t *testing.T) {
	tr, dir := open(t)
	a := asset(t, bytes.Repeat([]byte("x"), 300000))
	duringCopy = func() { os.WriteFile(a.Path, bytes.Repeat([]byte("y"), 300000), 0o600) }
	t.Cleanup(func() { duringCopy = nil })
	if _, err := tr.Put(ctx, a, t0); !errors.Is(err, odraz.ErrChanged) {
		t.Fatalf("err = %v", err)
	}
	if entries, _ := os.ReadDir(dir); len(entries) != 0 {
		t.Fatalf("left %v", entries)
	}
}

type fullDisk struct {
	w    io.Writer
	left int
}

func (f *fullDisk) Write(b []byte) (int, error) {
	if len(b) > f.left {
		n, _ := f.w.Write(b[:f.left])
		f.left = 0
		return n, &os.PathError{Op: "write", Path: "data", Err: syscall.ENOSPC}
	}
	f.left -= len(b)
	return f.w.Write(b)
}

func TestPutNoSpaceLeavesNothing(t *testing.T) {
	tr, dir := open(t)
	wrapWriter = func(w io.Writer) io.Writer { return &fullDisk{w: w, left: 1000} }
	t.Cleanup(func() { wrapWriter = nil })
	if _, err := tr.Put(ctx, asset(t, bytes.Repeat([]byte("x"), 5000)), t0); !errors.Is(err, syscall.ENOSPC) {
		t.Fatalf("err = %v", err)
	}
	if entries, _ := os.ReadDir(dir); len(entries) != 0 {
		t.Fatalf("left %v", entries)
	}
}

func TestListSkipsDamagedItems(t *testing.T) {
	tr, dir := open(t)
	good, _ := tr.Put(ctx, asset(t, []byte("good")), t0)
	bad1, _ := tr.Put(ctx, asset(t, []byte("bad one")), t0)
	bad2, _ := tr.Put(ctx, asset(t, []byte("bad two")), t0)
	os.WriteFile(filepath.Join(dir, bad1.ID, "item.json"), []byte("{oops"), 0o600)
	os.WriteFile(filepath.Join(dir, bad2.ID, "data"), []byte("short"), 0o600)
	os.MkdirAll(filepath.Join(dir, "not-an-id"), 0o700)
	items, err := tr.List()
	if err != nil || len(items) != 1 || items[0].ID != good.ID {
		t.Fatalf("List = %+v %v", items, err)
	}
}

func TestPurgeOnlyExpired(t *testing.T) {
	tr, _ := open(t)
	day := 24 * time.Hour
	keep, _ := tr.Put(ctx, asset(t, []byte("29")), t0.Add(-29*day))
	edge, _ := tr.Put(ctx, asset(t, []byte("30")), t0.Add(-30*day))
	gone, _ := tr.Put(ctx, asset(t, []byte("31")), t0.Add(-31*day))
	n, err := tr.Purge(t0, 30)
	if err != nil || n != 2 {
		t.Fatalf("Purge = %d %v", n, err)
	}
	items, _ := tr.List()
	if len(items) != 1 || items[0].ID != keep.ID {
		t.Fatalf("left %+v (edge %s, gone %s)", items, edge.ID, gone.ID)
	}
	// days < 1 counts as 1.
	tr.Put(ctx, asset(t, []byte("new")), t0)
	if n, _ := tr.Purge(t0.Add(2*day), 0); n != 2 {
		t.Fatalf("Purge with 0 days removed %d", n)
	}
}

func TestEmpty(t *testing.T) {
	tr, dir := open(t)
	tr.Put(ctx, asset(t, []byte("a")), t0)
	tr.Put(ctx, asset(t, []byte("b")), t0)
	os.MkdirAll(filepath.Join(dir, "0123456789abcdef0123456789abcdef"), 0o700) // a damaged item
	if err := tr.Empty(); err != nil {
		t.Fatal(err)
	}
	if entries, _ := os.ReadDir(dir); len(entries) != 0 {
		t.Fatalf("left %v", entries)
	}
}

func TestRemove(t *testing.T) {
	tr, _ := open(t)
	it, _ := tr.Put(ctx, asset(t, []byte("a")), t0)
	if err := tr.Remove(it.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := tr.Path(it.ID); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatalf("Path after Remove: %v", err)
	}
}

func TestIDsCannotEscape(t *testing.T) {
	tr, _ := open(t)
	for _, id := range []string{"../x", "", "/etc/passwd", "..", "0123456789abcdef0123456789abcdeG"} {
		if _, err := tr.Path(id); !errors.Is(err, odraz.ErrInvalidPath) {
			t.Errorf("Path(%q): %v", id, err)
		}
		if err := tr.Remove(id); !errors.Is(err, odraz.ErrInvalidPath) {
			t.Errorf("Remove(%q): %v", id, err)
		}
	}
}
