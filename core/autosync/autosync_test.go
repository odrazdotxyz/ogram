package autosync

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/odrazdotxyz/archive-companion/fakefs"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/manifest"
	"github.com/odrazdotxyz/ogram/core/index"
	"github.com/odrazdotxyz/ogram/core/photo"
)

var (
	ctx = context.Background()
	t0  = time.Date(2026, 11, 30, 10, 0, 0, 0, time.UTC)
)

// fakeSource holds assets as temp files; it counts Open and Release.
type fakeSource struct {
	dir      string
	assets   []photo.Asset
	data     map[string][]byte
	mu       sync.Mutex
	opened   []string
	released map[string]int
}

func newSource(t *testing.T) *fakeSource {
	return &fakeSource{dir: t.TempDir(), data: map[string][]byte{}, released: map[string]int{}}
}

func (s *fakeSource) add(id, name, folder string, kind photo.Kind, taken time.Time, data string) {
	s.assets = append(s.assets, photo.Asset{ID: id, Name: name, Folder: folder, Kind: kind, Taken: taken, Size: int64(len(data))})
	s.data[id] = []byte(data)
}

func (s *fakeSource) List(context.Context) ([]photo.Asset, error) { return s.assets, nil }

func (s *fakeSource) Open(_ context.Context, id string) (photo.Asset, error) {
	s.mu.Lock()
	s.opened = append(s.opened, id)
	s.mu.Unlock()
	for _, a := range s.assets {
		if a.ID == id {
			a.Path = filepath.Join(s.dir, id)
			return a, os.WriteFile(a.Path, s.data[id], 0o600)
		}
	}
	return photo.Asset{}, odraz.ErrNotFound
}

func (s *fakeSource) Release(id string) {
	s.mu.Lock()
	s.released[id]++
	s.mu.Unlock()
}

func deps(t *testing.T, src Source) (Deps, *fakefs.FS, *index.Index) {
	ix, err := index.Open(filepath.Join(t.TempDir(), "i.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ix.Close() })
	d := fakefs.New()
	return Deps{FS: d, Index: ix, Source: src, Now: func() time.Time { return t0.Add(time.Hour) }}, d, ix
}

func on() Settings { s := Defaults(); s.Enabled = true; return s }

func TestRunBacksUpNewestFirst(t *testing.T) {
	src := newSource(t)
	src.add("old", "a.jpg", "Camera", photo.Image, t0, "aaa")
	src.add("new", "b.jpg", "Camera", photo.Image, t0.Add(time.Minute), "bbb")
	dp, d, ix := deps(t, src)
	var seen []int
	st, err := Run(ctx, dp, on(), 0, func(done, total int) { seen = append(seen, done*10+total) })
	if err != nil || st.Uploaded != 2 || st.Failed != 0 || st.Stopped != "" || st.Left != 0 {
		t.Fatalf("status = %+v %v", st, err)
	}
	if len(src.opened) != 2 || src.opened[0] != "new" {
		t.Fatalf("opened %v", src.opened)
	}
	if string(d.Data("/Photos/ogram/2026/11/a.jpg")) != "aaa" {
		t.Fatal("not uploaded")
	}
	if p, ok, _ := ix.ByAsset("old"); !ok || p.ETag == "" || p.SHA256 == "" {
		t.Fatalf("pair = %+v", p)
	}
	if saved, _ := ix.Status(); saved.Uploaded != 2 {
		t.Fatalf("saved status = %+v", saved)
	}
	if len(seen) == 0 || seen[len(seen)-1] != 22 {
		t.Fatalf("progress %v", seen)
	}
	// A second run has nothing to do.
	if st, _ := Run(ctx, dp, on(), 0, nil); st.Uploaded != 0 || len(src.opened) != 2 {
		t.Fatalf("second run = %+v", st)
	}
}

func TestRunHonoursFoldersAndVideos(t *testing.T) {
	src := newSource(t)
	src.add("a", "a.jpg", "Camera", photo.Image, t0, "a")
	src.add("b", "b.jpg", "WhatsApp", photo.Image, t0, "b")
	src.add("v", "v.mp4", "Camera", photo.Video, t0, "v")
	dp, _, _ := deps(t, src)
	s := on()
	s.Folders = []string{"Camera"}
	if st, _ := Run(ctx, dp, s, 0, nil); st.Uploaded != 1 || len(src.opened) != 1 || src.opened[0] != "a" {
		t.Fatalf("status %+v, opened %v", st, src.opened)
	}
	s.Videos = true
	if st, _ := Run(ctx, dp, s, 0, nil); st.Uploaded != 1 || src.opened[1] != "v" {
		t.Fatalf("with videos: %+v %v", st, src.opened)
	}
}

func choosePhotos(t *testing.T, d *fakefs.FS) {
	if err := manifest.SetSection(ctx, d, manifest.Photos, manifest.Section{Folder: "/Pictures"}); err != nil {
		t.Fatal(err)
	}
}

func TestGuessIsConfirmedNotUploaded(t *testing.T) {
	src := newSource(t)
	src.add("a", "IMG_1.jpg", "Camera", photo.Image, t0, "same")
	dp, d, ix := deps(t, src)
	d.Put("/Pictures/IMG_1.jpg", []byte("same"))
	choosePhotos(t, d)
	st, err := Run(ctx, dp, on(), 0, nil)
	if err != nil || st.Skipped != 1 || st.Uploaded != 0 {
		t.Fatalf("status = %+v %v", st, err)
	}
	if p, ok, _ := ix.ByAsset("a"); !ok || p.ServerPath != "/Pictures/IMG_1.jpg" {
		t.Fatalf("pair = %+v", p)
	}
	if d.Has("/Photos/ogram/2026/11/IMG_1.jpg") {
		t.Fatal("a duplicate was uploaded")
	}
}

func TestGuessThatDiffersIsUploaded(t *testing.T) {
	src := newSource(t)
	src.add("a", "IMG_1.jpg", "Camera", photo.Image, t0, "mine")
	dp, d, _ := deps(t, src)
	d.Put("/Pictures/IMG_1.jpg", []byte("diff")) // same name and size, other content
	choosePhotos(t, d)
	if st, err := Run(ctx, dp, on(), 0, nil); err != nil || st.Uploaded != 1 {
		t.Fatalf("status = %+v %v", st, err)
	}
	if string(d.Data("/Photos/ogram/2026/11/IMG_1.jpg")) != "mine" {
		t.Fatal("not uploaded")
	}
}

func TestOfflineStopsTheRun(t *testing.T) {
	src := newSource(t)
	for i := range 5 {
		src.add(fmt.Sprint(i), fmt.Sprint(i, ".jpg"), "Camera", photo.Image, t0.Add(time.Duration(i)*time.Minute), "x")
	}
	dp, d, ix := deps(t, src)
	writes := 0
	d.Before = func(op, p string) error {
		if op == "mkdir" || op == "write" {
			writes++
			return &net.OpError{Op: "dial", Net: "tcp", Err: errors.New("network is unreachable")}
		}
		return nil
	}
	st, _ := Run(ctx, dp, on(), 0, nil)
	if st.Stopped != "offline" || writes != 1 || st.Left != 4 {
		t.Fatalf("status %+v, %d attempts", st, writes)
	}
	if fs, _ := ix.Failures(); len(fs) != 1 || fs[0].Code != "offline" {
		t.Fatalf("failures = %+v", fs)
	}
}

func TestAuthStopsTheRun(t *testing.T) {
	src := newSource(t)
	src.add("a", "a.jpg", "Camera", photo.Image, t0, "a")
	src.add("b", "b.jpg", "Camera", photo.Image, t0, "b")
	dp, d, ix := deps(t, src)
	d.Before = func(op, p string) error {
		if op == "mkdir" {
			return fmt.Errorf("401: %w", odraz.ErrAuth)
		}
		return nil
	}
	st, _ := Run(ctx, dp, on(), 0, nil)
	if st.Stopped != "auth" || len(src.opened) != 1 {
		t.Fatalf("status %+v, opened %v", st, src.opened)
	}
	if fs, _ := ix.Failures(); len(fs) != 0 {
		t.Fatalf("an auth problem was held against the picture: %+v", fs)
	}
}

func TestFailingAssetWaits(t *testing.T) {
	src := newSource(t)
	src.add("a", "a.jpg", "Camera", photo.Image, t0, "a")
	dp, d, ix := deps(t, src)
	fail := true
	d.Before = func(op, p string) error {
		if op == "write" && fail {
			return fmt.Errorf("refused: %w", odraz.ErrPermission)
		}
		return nil
	}
	if st, _ := Run(ctx, dp, on(), 0, nil); st.Failed != 1 {
		t.Fatalf("first = %+v", st)
	}
	fail = false
	if st, _ := Run(ctx, dp, on(), 0, nil); st.Uploaded != 0 || len(src.opened) != 1 {
		t.Fatalf("retried before its time: %+v", st)
	}
	dp.Now = func() time.Time { return t0.Add(time.Hour + 2*time.Minute) }
	if st, _ := Run(ctx, dp, on(), 0, nil); st.Uploaded != 1 {
		t.Fatalf("after the wait = %+v", st)
	}
	if fs, _ := ix.Failures(); len(fs) != 0 {
		t.Fatal("failure kept after success")
	}
}

func TestBudgetStopsWithinAFile(t *testing.T) {
	src := newSource(t)
	for i := range 5 {
		src.add(fmt.Sprint(i), fmt.Sprint(i, ".jpg"), "Camera", photo.Image, t0.Add(time.Duration(i)*time.Minute), "data")
	}
	dp, d, _ := deps(t, src)
	d.Before = func(op, p string) error {
		if op == "write" {
			time.Sleep(300 * time.Millisecond)
		}
		return nil
	}
	start := time.Now()
	st, _ := Run(ctx, dp, on(), 500*time.Millisecond, nil)
	if took := time.Since(start); took > 1500*time.Millisecond {
		t.Fatalf("took %v", took)
	}
	if st.Stopped != "budget" || st.Left == 0 || st.Uploaded+st.Left != 5 {
		t.Fatalf("status = %+v", st)
	}
	for _, f := range d.Files() {
		if string(d.Data(f)) != "data" {
			t.Fatalf("%s is half-written", f)
		}
	}
}

func TestReleaseAlwaysCalled(t *testing.T) {
	src := newSource(t)
	src.add("a", "a.jpg", "Camera", photo.Image, t0, "a")
	src.add("b", "b.jpg", "Camera", photo.Image, t0, "b")
	dp, d, _ := deps(t, src)
	d.Before = func(op, p string) error {
		if op == "write" && filepath.Base(p) == "a.jpg" {
			return odraz.ErrPermission
		}
		return nil
	}
	Run(ctx, dp, on(), 0, nil)
	for _, id := range src.opened {
		if src.released[id] != 1 {
			t.Fatalf("released %v for opened %v", src.released, src.opened)
		}
	}
}

// slowSource blocks List until released.
type slowSource struct {
	*fakeSource
	gate chan struct{}
}

func (s slowSource) List(ctx context.Context) ([]photo.Asset, error) {
	<-s.gate
	return s.fakeSource.List(ctx)
}

func TestOneRunAtATime(t *testing.T) {
	src := slowSource{newSource(t), make(chan struct{})}
	dp, _, _ := deps(t, src)
	done := make(chan struct{})
	go func() { Run(ctx, dp, on(), 0, nil); close(done) }()
	time.Sleep(50 * time.Millisecond)
	if _, err := Run(ctx, dp, on(), 0, nil); !errors.Is(err, odraz.ErrExists) {
		t.Fatalf("second run: %v", err)
	}
	close(src.gate)
	<-done
}

// A settings file from v0.1.0-dev.3 still has the app trash's retention.
func TestSettingsWithTrashDaysStillLoad(t *testing.T) {
	dir := t.TempDir()
	old := `{"enabled":false,"videos":true,"wifiOnly":true,"chargingOnly":false,"folders":[],"base":"/Photos/ogram","trashDays":30}`
	if err := os.WriteFile(filepath.Join(dir, "settings.json"), []byte(old), 0o600); err != nil {
		t.Fatal(err)
	}
	s, err := LoadSettings(dir)
	if err != nil || !s.Videos || !s.WifiOnly || s.Base != "/Photos/ogram" {
		t.Fatalf("old settings = %+v %v", s, err)
	}
}

func TestSettingsDefaultsAndUnknownFields(t *testing.T) {
	dir := t.TempDir()
	s, err := LoadSettings(dir)
	if err != nil {
		t.Fatal(err)
	}
	if s.Enabled || s.Videos || !s.WifiOnly || s.ChargingOnly || len(s.Folders) != 0 || s.Base != "/Photos/ogram" {
		t.Fatalf("defaults = %+v", s)
	}
	os.WriteFile(filepath.Join(dir, "settings.json"), []byte(`{"videos": true, "future": {"x": 1}}`), 0o600)
	s, err = LoadSettings(dir)
	if err != nil || !s.Videos || !s.WifiOnly {
		t.Fatalf("partial file = %+v %v", s, err)
	}
	s.Enabled = true
	if err := SaveSettings(dir, s); err != nil {
		t.Fatal(err)
	}
	var raw map[string]any
	data, _ := os.ReadFile(filepath.Join(dir, "settings.json"))
	json.Unmarshal(data, &raw)
	if raw["future"] == nil || raw["enabled"] != true {
		t.Fatalf("saved = %s", data)
	}
	if s, _ := LoadSettings(dir); !s.Enabled || !s.Videos {
		t.Fatalf("reloaded = %+v", s)
	}
}

func TestDeclinedIsLeftAlone(t *testing.T) {
	src := newSource(t)
	src.add("a", "a.jpg", "Camera", photo.Image, t0, "a")
	dp, _, ix := deps(t, src)
	if err := ix.Decline("a"); err != nil {
		t.Fatal(err)
	}
	if st, _ := Run(ctx, dp, on(), 0, nil); st.Uploaded != 0 || len(src.opened) != 0 {
		t.Fatalf("a declined picture was backed up: %+v", st)
	}
}

// failingList cannot list the phone's pictures.
type failingList struct{ *fakeSource }

func (failingList) List(context.Context) ([]photo.Asset, error) {
	return nil, errors.New("photo library permission revoked")
}

func TestListFailureSaysSo(t *testing.T) {
	dp, _, ix := deps(t, failingList{newSource(t)})
	st, err := Run(ctx, dp, on(), 0, nil)
	if err == nil || st.Stopped != "source" {
		t.Fatalf("status %+v, err %v", st, err)
	}
	if saved, _ := ix.Status(); saved.Stopped != "source" {
		t.Fatalf("saved = %+v", saved)
	}
}

func TestFailuresOfGonePicturesArePruned(t *testing.T) {
	src := newSource(t)
	src.add("a", "a.jpg", "Camera", photo.Image, t0, "a")
	dp, _, ix := deps(t, src)
	ix.Fail("gone", "checksum", t0)
	ix.Fail("a", "checksum", t0.Add(time.Hour)) // a is still on the phone, waiting
	Run(ctx, dp, on(), 0, nil)
	fs, _ := ix.Failures()
	if len(fs) != 1 || fs[0].AssetID != "a" {
		t.Fatalf("failures = %+v", fs)
	}
}

// resetSource removes the server (Reset) while a picture is being exported.
type resetSource struct {
	*fakeSource
	ix *index.Index
}

func (r resetSource) Open(ctx context.Context, id string) (photo.Asset, error) {
	r.ix.Reset()
	return r.fakeSource.Open(ctx, id)
}

func TestServerRemovedDuringARunLeavesNoPair(t *testing.T) {
	inner := newSource(t)
	inner.add("a", "a.jpg", "Camera", photo.Image, t0, "a")
	rs := resetSource{fakeSource: inner}
	dp, _, ix := deps(t, rs)
	rs.ix = ix
	dp.Source = rs
	Run(ctx, dp, on(), 0, nil)
	if all, _ := ix.All(); len(all) != 0 {
		t.Fatalf("a pair of the removed server was stored: %+v", all)
	}
}
