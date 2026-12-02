package thumbs

import (
	"bytes"
	"context"
	"fmt"
	"image"
	"image/png"
	"os"
	"path/filepath"
	"testing"

	"github.com/odrazdotxyz/archive-companion/fakefs"
)

var ctx = context.Background()

func pngOf(w, h int) []byte {
	var b bytes.Buffer
	png.Encode(&b, image.NewRGBA(image.Rect(0, 0, w, h)))
	return b.Bytes()
}

func open(t *testing.T, max int64) (*Cache, string) {
	dir := t.TempDir()
	c, err := Open(dir, max)
	if err != nil {
		t.Fatal(err)
	}
	return c, dir
}

func TestCacheHitDoesNotRead(t *testing.T) {
	c, _ := open(t, 1<<20)
	d := fakefs.New()
	d.Put("/P/a.png", pngOf(100, 100))
	first, ct, err := c.Get(ctx, d, "/P/a.png", "e1", 256)
	if err != nil || ct != "image/jpeg" || len(first) == 0 {
		t.Fatalf("Get: %q %v", ct, err)
	}
	reads := d.Reads("/P/a.png")
	second, ct2, err := c.Get(ctx, d, "/P/a.png", "e1", 256)
	if err != nil || ct2 != ct || !bytes.Equal(first, second) || d.Reads("/P/a.png") != reads {
		t.Fatalf("hit read the file again: %v", err)
	}
}

func TestNewETagIsAMiss(t *testing.T) {
	c, _ := open(t, 1<<20)
	d := fakefs.New()
	d.Put("/P/a.png", pngOf(10, 10))
	c.Get(ctx, d, "/P/a.png", "e1", 256)
	reads := d.Reads("/P/a.png")
	if _, _, err := c.Get(ctx, d, "/P/a.png", "e2", 256); err != nil || d.Reads("/P/a.png") == reads {
		t.Fatalf("a new etag did not read the file: %v", err)
	}
}

func TestCacheIsTrimmed(t *testing.T) {
	c, dir := open(t, 3000)
	d := fakefs.New()
	for i := range 10 {
		p := fmt.Sprintf("/P/%d.png", i)
		d.Put(p, pngOf(200, 200))
		if _, _, err := c.Get(ctx, d, p, "e", 256); err != nil {
			t.Fatal(err)
		}
	}
	var total int64
	entries, _ := os.ReadDir(dir)
	for _, e := range entries {
		if info, err := e.Info(); err == nil {
			total += info.Size()
		}
	}
	if total > 3000 || len(entries) == 0 {
		t.Fatalf("cache holds %d bytes in %d files", total, len(entries))
	}
}

func TestDamagedEntryIsAMiss(t *testing.T) {
	c, dir := open(t, 1<<20)
	d := fakefs.New()
	d.Put("/P/a.png", pngOf(10, 10))
	c.Get(ctx, d, "/P/a.png", "e1", 256)
	entries, _ := os.ReadDir(dir)
	for _, e := range entries {
		os.WriteFile(filepath.Join(dir, e.Name()), []byte("garbage without a header"), 0o600)
	}
	reads := d.Reads("/P/a.png")
	data, ct, err := c.Get(ctx, d, "/P/a.png", "e1", 256)
	if err != nil || ct != "image/jpeg" || bytes.Contains(data, []byte("garbage")) || d.Reads("/P/a.png") == reads {
		t.Fatalf("damaged entry served: %q %v", ct, err)
	}
}

func TestTrimOnlyWhenFull(t *testing.T) {
	c, _ := open(t, 1<<30)
	d := fakefs.New()
	before := scans.Load()
	for i := range 20 {
		p := fmt.Sprintf("/P/%d.png", i)
		d.Put(p, pngOf(50, 50))
		if _, _, err := c.Get(ctx, d, p, "e", 128); err != nil {
			t.Fatal(err)
		}
	}
	if n := scans.Load() - before; n != 0 {
		t.Fatalf("the cache folder was scanned %d times while far from full", n)
	}
}

func TestSizeIsKnownAfterReopening(t *testing.T) {
	c, dir := open(t, 1<<30)
	d := fakefs.New()
	for i := range 5 {
		p := fmt.Sprintf("/P/%d.png", i)
		d.Put(p, pngOf(200, 200))
		c.Get(ctx, d, p, "e", 256)
	}
	full, err := Open(dir, 2000) // a smaller cache on the next start
	if err != nil {
		t.Fatal(err)
	}
	d.Put("/P/new.png", pngOf(200, 200))
	full.Get(ctx, d, "/P/new.png", "e", 256)
	var total int64
	entries, _ := os.ReadDir(dir)
	for _, e := range entries {
		if info, err := e.Info(); err == nil {
			total += info.Size()
		}
	}
	if total > 2000 {
		t.Fatalf("cache holds %d bytes", total)
	}
}
