package library

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"io"
	"sort"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/odrazdotxyz/archive-companion/fakefs"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/manifest"
	"github.com/odrazdotxyz/ogram/core/photo"
)

var ctx = context.Background()

// previewFS adds a counted server preview to the fake drive.
type previewFS struct {
	*fakefs.FS
	image []byte // nil: no preview for any file
	calls atomic.Int32
}

func (p *previewFS) Preview(ctx context.Context, path string, w, h int) (io.ReadCloser, string, error) {
	p.calls.Add(1)
	if p.image == nil {
		return nil, "", odraz.ErrUnsupported
	}
	return io.NopCloser(bytes.NewReader(p.image)), "image/jpeg", nil
}

func choose(t *testing.T, d *fakefs.FS, folder string) {
	t.Helper()
	if err := manifest.SetSection(ctx, d, manifest.Photos, manifest.Section{Folder: folder}); err != nil {
		t.Fatal(err)
	}
}

func TestListPhotosOnlyMediaInTheChosenFolder(t *testing.T) {
	d := fakefs.New()
	d.Put("/Pictures/a.jpg", []byte("aaa"))
	d.Put("/Pictures/sub/b.png", []byte("bb"))
	d.Put("/Pictures/c.mp4", []byte("c"))
	d.Put("/Pictures/notes.txt", []byte("n"))
	d.Put("/Pictures/.hidden/x.jpg", []byte("x"))
	d.Put("/elsewhere/y.jpg", []byte("y"))
	choose(t, d, "/Pictures")
	list, truncated, err := ListPhotos(ctx, d)
	if err != nil || truncated {
		t.Fatalf("ListPhotos: %v, truncated %v", err, truncated)
	}
	sort.Slice(list, func(i, j int) bool { return list[i].Path < list[j].Path })
	want := []struct {
		path, name string
		size       int64
		kind       photo.Kind
	}{
		{"/Pictures/a.jpg", "a.jpg", 3, photo.Image},
		{"/Pictures/c.mp4", "c.mp4", 1, photo.Video},
		{"/Pictures/sub/b.png", "b.png", 2, photo.Image},
	}
	if len(list) != len(want) {
		t.Fatalf("list = %+v", list)
	}
	for i, w := range want {
		g := list[i]
		if g.Path != w.path || g.Name != w.name || g.Size != w.size || g.Kind != w.kind || g.ETag == "" {
			t.Errorf("item %d = %+v, want %+v", i, g, w)
		}
	}
}

func TestNoFolderChosenIsEmpty(t *testing.T) {
	d := fakefs.New()
	d.Put("/Pictures/a.jpg", []byte("a"))
	if f, ok, err := PhotosFolder(ctx, d); err != nil || ok || f != "" {
		t.Fatalf("PhotosFolder = %q %v %v", f, ok, err)
	}
	if list, truncated, err := ListPhotos(ctx, d); err != nil || truncated || len(list) != 0 {
		t.Fatalf("ListPhotos = %+v %v %v", list, truncated, err)
	}
}

func TestUnreadableManifestIsAnErrorAndUntouched(t *testing.T) {
	d := fakefs.New()
	d.Put("/Pictures/a.jpg", []byte("a"))
	d.Put(manifest.Path, []byte("{not json"))
	if _, _, err := PhotosFolder(ctx, d); !errors.Is(err, manifest.ErrUnreadable) {
		t.Fatalf("PhotosFolder err = %v", err)
	}
	if _, _, err := ListPhotos(ctx, d); !errors.Is(err, manifest.ErrUnreadable) {
		t.Fatalf("ListPhotos err = %v", err)
	}
	if err := SetPhotosFolder(ctx, d, "/Pictures"); !errors.Is(err, manifest.ErrUnreadable) {
		t.Fatalf("SetPhotosFolder err = %v", err)
	}
	if got := d.Data(manifest.Path); string(got) != "{not json" {
		t.Fatalf("manifest is now %q", got)
	}
}

func TestNewerManifestIsRefused(t *testing.T) {
	d := fakefs.New()
	d.Put("/Pictures/a.jpg", []byte("a"))
	newer := []byte(`{"version": 2, "sections": {"photos": {"folder": "/Pictures"}}}`)
	d.Put(manifest.Path, newer)
	if _, _, err := PhotosFolder(ctx, d); !errors.Is(err, manifest.ErrUnreadable) {
		t.Fatalf("PhotosFolder err = %v", err)
	}
	if err := SetPhotosFolder(ctx, d, "/Pictures"); !errors.Is(err, manifest.ErrUnreadable) {
		t.Fatalf("SetPhotosFolder err = %v", err)
	}
	if !bytes.Equal(d.Data(manifest.Path), newer) {
		t.Fatal("a newer manifest was overwritten")
	}
}

func TestBadFolderInTheManifestCountsAsNone(t *testing.T) {
	for _, folder := range []string{"/.odraz", "/.ODRAZ/archive", "/", "/../etc", "relative/x"} {
		d := fakefs.New()
		d.Put("/.odraz/archive/photos/x.jpg", []byte("x"))
		d.Put("/relative/x/y.jpg", []byte("y"))
		raw, _ := json.Marshal(map[string]any{"version": 1, "sections": map[string]any{"photos": map[string]any{"folder": folder}}})
		d.Put(manifest.Path, raw)
		if f, ok, err := PhotosFolder(ctx, d); err != nil || ok {
			t.Errorf("%q: PhotosFolder = %q %v %v", folder, f, ok, err)
		}
		if list, _, err := ListPhotos(ctx, d); err != nil || len(list) != 0 {
			t.Errorf("%q: ListPhotos = %+v %v", folder, list, err)
		}
	}
}

func TestSetPhotosFolderRefusals(t *testing.T) {
	d := fakefs.New()
	d.Put("/Pictures/a.jpg", []byte("a"))
	d.Put("/.odraz/x/keep", []byte("k"))
	for _, c := range []struct {
		folder string
		want   error
	}{
		{"/", odraz.ErrInvalidPath},
		{"/.odraz", odraz.ErrInvalidPath},
		{"/.odraz/x", odraz.ErrInvalidPath},
		{"/../x", odraz.ErrInvalidPath},
		{"/Pictures/a.jpg", odraz.ErrInvalidPath},
		{"/Missing", odraz.ErrNotFound},
	} {
		if err := SetPhotosFolder(ctx, d, c.folder); !errors.Is(err, c.want) {
			t.Errorf("SetPhotosFolder(%q) = %v, want %v", c.folder, err, c.want)
		}
	}
	if d.Has(manifest.Path) {
		t.Fatal("a refused folder was written")
	}
	if err := SetPhotosFolder(ctx, d, "/Pictures/"); err != nil {
		t.Fatal(err)
	}
	if f, ok, err := PhotosFolder(ctx, d); err != nil || !ok || f != "/Pictures" {
		t.Fatalf("PhotosFolder = %q %v %v", f, ok, err)
	}
}

func TestSetPhotosFolderKeepsUnknownFields(t *testing.T) {
	d := fakefs.New()
	d.Put("/Pictures/a.jpg", []byte("a"))
	d.Put(manifest.Path, []byte(`{"version": 1, "future": {"x": 1}, "sections": {"archive": {"bucket": "b"}, "photos": {"folder": "/Old", "color": "red"}}}`))
	if err := SetPhotosFolder(ctx, d, "/Pictures"); err != nil {
		t.Fatal(err)
	}
	var got map[string]any
	if err := json.Unmarshal(d.Data(manifest.Path), &got); err != nil {
		t.Fatal(err)
	}
	secs := got["sections"].(map[string]any)
	if got["future"] == nil || secs["archive"].(map[string]any)["bucket"] != "b" {
		t.Fatalf("lost unknown fields: %s", d.Data(manifest.Path))
	}
	if p := secs["photos"].(map[string]any); p["folder"] != "/Pictures" || p["color"] != "red" {
		t.Fatalf("photos section = %v", p)
	}
}

func TestListTruncates(t *testing.T) {
	old := maxPhotos
	maxPhotos = 3
	t.Cleanup(func() { maxPhotos = old })
	d := fakefs.New()
	for _, n := range []string{"a", "b", "c", "d", "e"} {
		d.Put("/P/"+n+".jpg", []byte(n))
	}
	choose(t, d, "/P")
	list, truncated, err := ListPhotos(ctx, d)
	if err != nil || !truncated || len(list) != 3 {
		t.Fatalf("ListPhotos = %d items, truncated %v, %v", len(list), truncated, err)
	}
}

func pngOf(w, h int) []byte {
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	for x := range w {
		img.Set(x, 0, color.RGBA{R: 200, A: 255})
	}
	var b bytes.Buffer
	png.Encode(&b, img)
	return b.Bytes()
}

func TestThumbnailUsesThePreview(t *testing.T) {
	d := &previewFS{FS: fakefs.New(), image: []byte("preview-bytes")}
	d.Put("/P/a.jpg", pngOf(10, 10))
	data, ct, err := Thumbnail(ctx, d, "/P/a.jpg", 5000)
	if err != nil || string(data) != "preview-bytes" || ct != "image/jpeg" {
		t.Fatalf("Thumbnail = %q %q %v", data, ct, err)
	}
	if d.calls.Load() != 1 || d.Reads("/P/a.jpg") != 0 {
		t.Fatalf("preview calls %d, file reads %d", d.calls.Load(), d.Reads("/P/a.jpg"))
	}
}

func TestThumbnailFallsBackToTheFile(t *testing.T) {
	d := &previewFS{FS: fakefs.New()}
	d.Put("/P/big.png", pngOf(2000, 1000))
	data, ct, err := Thumbnail(ctx, d, "/P/big.png", 256)
	if err != nil || ct != "image/jpeg" {
		t.Fatalf("Thumbnail: %q %v", ct, err)
	}
	cfg, err := jpeg.DecodeConfig(bytes.NewReader(data))
	if err != nil || cfg.Width != 512 || cfg.Height != 256 {
		t.Fatalf("thumbnail %dx%d, %v", cfg.Width, cfg.Height, err)
	}
	if d.calls.Load() != 1 {
		t.Fatalf("preview calls %d", d.calls.Load())
	}
}

func TestThumbnailNotAnImage(t *testing.T) {
	d := &previewFS{FS: fakefs.New()}
	d.Put("/P/notes.txt", []byte("hello"))
	d.Put("/P/clip.mp4", []byte("not decoded"))
	d.Put("/P/broken.jpg", []byte("not a jpeg"))
	for _, p := range []string{"/P/notes.txt", "/P/clip.mp4", "/P/broken.jpg"} {
		if _, _, err := Thumbnail(ctx, d, p, 256); !errors.Is(err, odraz.ErrUnsupported) {
			t.Errorf("%s: err = %v", p, err)
		}
	}
	if d.Reads("/P/clip.mp4") != 0 || d.Reads("/P/notes.txt") != 0 {
		t.Fatal("a file that cannot have a thumbnail was read")
	}
}

func TestThumbnailTooBigIsUnsupported(t *testing.T) {
	d := &previewFS{FS: fakefs.New()}
	d.PutGenerated("/P/huge.jpg", 65<<20)
	if _, _, err := Thumbnail(ctx, d, "/P/huge.jpg", 256); !errors.Is(err, odraz.ErrUnsupported) {
		t.Fatalf("err = %v", err)
	}
	if d.Reads("/P/huge.jpg") != 0 {
		t.Fatal("the huge file was read")
	}
}

func TestThumbnailMissingFile(t *testing.T) {
	d := &previewFS{FS: fakefs.New()}
	if _, _, err := Thumbnail(ctx, d, "/P/none.jpg", 256); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatalf("err = %v", err)
	}
}

func TestOneBadSubfolderKeepsTheRest(t *testing.T) {
	d := fakefs.New()
	d.Put("/Pictures/a.jpg", []byte("a"))
	d.Put("/Pictures/bad/x.jpg", []byte("x"))
	d.Put("/Pictures/good/b.jpg", []byte("b"))
	choose(t, d, "/Pictures")
	d.Before = func(op, p string) error {
		if op == "list" && p == "/Pictures/bad" {
			return errors.New("503 from an offline external storage")
		}
		return nil
	}
	list, truncated, err := ListPhotos(ctx, d)
	if !errors.Is(err, ErrPartial) || truncated {
		t.Fatalf("err = %v, truncated %v", err, truncated)
	}
	if len(list) != 2 {
		t.Fatalf("list = %+v", list)
	}
	// The Photos folder itself failing is an error with no list.
	d.Before = func(op, p string) error {
		if op == "list" && p == "/Pictures" {
			return odraz.ErrPermission
		}
		return nil
	}
	if list, _, err := ListPhotos(ctx, d); !errors.Is(err, odraz.ErrPermission) || errors.Is(err, ErrPartial) || list != nil {
		t.Fatalf("root failing: %+v, %v", list, err)
	}
}

// failingPreviewFS answers every preview with a server error.
type failingPreviewFS struct{ *fakefs.FS }

func (failingPreviewFS) Preview(ctx context.Context, path string, w, h int) (io.ReadCloser, string, error) {
	return nil, "", errors.New("500 internal server error")
}

func TestThumbnailFallsBackOnAPreviewError(t *testing.T) {
	d := failingPreviewFS{fakefs.New()}
	d.Put("/P/a.png", pngOf(100, 50))
	if _, ct, err := Thumbnail(ctx, d, "/P/a.png", 256); err != nil || ct != "image/jpeg" {
		t.Fatalf("%q %v", ct, err)
	}
}

func TestThumbnailRefusesTheReservedFolder(t *testing.T) {
	d := &previewFS{FS: fakefs.New()}
	d.Put("/.odraz/x.png", pngOf(10, 10))
	for _, p := range []string{"/.odraz/x.png", "/.ODRAZ/x.png"} {
		if _, _, err := Thumbnail(ctx, d, p, 256); !errors.Is(err, odraz.ErrInvalidPath) {
			t.Errorf("%s: err = %v", p, err)
		}
	}
	if d.calls.Load() != 0 || d.Reads("/.odraz/x.png") != 0 {
		t.Fatal("the reserved folder was read")
	}
}

func TestFallbackThumbnailsAreBounded(t *testing.T) {
	d := &previewFS{FS: fakefs.New()}
	for i := range 8 {
		d.Put(fmt.Sprintf("/P/%d.png", i), pngOf(300, 300))
	}
	var now, peak atomic.Int32
	d.Before = func(op, p string) error {
		if op == "read" {
			n := now.Add(1)
			for {
				old := peak.Load()
				if n <= old || peak.CompareAndSwap(old, n) {
					break
				}
			}
			time.Sleep(20 * time.Millisecond)
			now.Add(-1)
		}
		return nil
	}
	var wg sync.WaitGroup
	for i := range 8 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, _, err := Thumbnail(ctx, d, fmt.Sprintf("/P/%d.png", i), 256); err != nil {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	if p := peak.Load(); p > MaxFallbacks {
		t.Fatalf("%d fallback reads at once, want at most %d", p, MaxFallbacks)
	}
}

func TestUnreadableManifestListsNothing(t *testing.T) {
	d := fakefs.New()
	d.Put("/Pictures/a.jpg", []byte("a"))
	d.Put(manifest.Path, []byte("{not json"))
	list, truncated, err := ListPhotos(ctx, d)
	if len(list) != 0 || truncated || !errors.Is(err, manifest.ErrUnreadable) {
		t.Fatalf("%+v %v %v", list, truncated, err)
	}
}

func TestListFolderWithoutAManifest(t *testing.T) {
	d := fakefs.New()
	d.Put("/Photos/ogram/2026/11/a.jpg", []byte("a"))
	d.Put("/Photos/ogram/2026/11/notes.txt", []byte("n"))
	list, truncated, err := ListFolder(ctx, d, "/Photos/ogram")
	if err != nil || truncated || len(list) != 1 || list[0].Path != "/Photos/ogram/2026/11/a.jpg" {
		t.Fatalf("ListFolder = %+v %v %v", list, truncated, err)
	}
	if _, _, err := ListFolder(ctx, d, "/.odraz"); !errors.Is(err, odraz.ErrInvalidPath) {
		t.Fatalf("reserved folder: %v", err)
	}
	if list, _, err := ListFolder(ctx, d, "/Missing"); err != nil || len(list) != 0 {
		t.Fatalf("missing folder: %+v %v", list, err)
	}
}
