package vault

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"image"
	"image/png"
	"testing"

	archive "github.com/odrazdotxyz/archive-companion"
	"github.com/odrazdotxyz/archive-companion/fakefs"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/ogram/core/connect"
)

var ctx = context.Background()

var srv = connect.Server{Adapter: "testdav", URL: "https://cloud.example.org", DriveID: "home", OwnerID: "alice"}

// withTarget makes ConnectS3 and Open use target instead of a real S3 bucket.
func withTarget(t *testing.T, target files.FS) {
	old := openTarget
	openTarget = func(context.Context, accounts.Account, accounts.SecretStore) (files.FS, error) { return target, nil }
	t.Cleanup(func() { openTarget = old })
}

func setup(t *testing.T) (*connect.Book, *accounts.MemoryStore, *fakefs.FS, *fakefs.FS) {
	t.Helper()
	b, err := connect.Load(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	drive, target := fakefs.New(), fakefs.New()
	withTarget(t, target)
	return b, accounts.NewMemoryStore(), drive, target
}

func pngBytes() []byte {
	var buf bytes.Buffer
	png.Encode(&buf, image.NewRGBA(image.Rect(0, 0, 40, 30)))
	return buf.Bytes()
}

func TestDriveKeyAgreesWithTheWebUI(t *testing.T) {
	a := DriveKey(connect.Server{URL: "https://Cloud.example.org:443/", OwnerID: "alice", DriveID: "home"})
	b := DriveKey(connect.Server{URL: "https://cloud.example.org", OwnerID: "alice", DriveID: "home"})
	if a != b || a != archive.DriveKey("https://cloud.example.org", "alice", "home") {
		t.Fatalf("keys differ: %s %s", a, b)
	}
	if DriveKey(connect.Server{URL: "https://cloud.example.org", OwnerID: "bob", DriveID: "home"}) == a {
		t.Fatal("another owner gives the same key")
	}
}

func TestArchiveRestoreDelete(t *testing.T) {
	b, store, drive, target := setup(t)
	if err := ConnectS3(ctx, b, store, drive, "https://s3.example.org", "", "photos", "", "KEYID", "SECRETKEY"); err != nil {
		t.Fatal(err)
	}
	drive.Put("/Pictures/a.png", pngBytes())
	v, err := Open(ctx, b, store, drive, srv)
	if err != nil {
		t.Fatal(err)
	}
	var stages []string
	rec, err := v.Archive(ctx, "/Pictures/a.png", nil, func(s string, done, total int64) { stages = append(stages, s) })
	if err != nil {
		t.Fatal(err)
	}
	if drive.Has("/Pictures/a.png") || len(stages) == 0 {
		t.Fatalf("still on the drive, or no progress: %v", stages)
	}
	items, onDrive, truncated, problems, err := v.List(ctx)
	if err != nil || len(items) != 1 || items[0].ID != rec.ID || onDrive[rec.ID] || truncated || problems != 0 {
		t.Fatalf("List = %+v %v %v %d %v", items, onDrive, truncated, problems, err)
	}
	if th, err := v.Thumbnail(ctx, rec.ID); err != nil || len(th) == 0 {
		t.Fatalf("Thumbnail: %d bytes, %v", len(th), err)
	}
	p, err := v.Restore(ctx, rec.ID, nil)
	if err != nil || p != "/Pictures/a.png" || !drive.Has(p) {
		t.Fatalf("Restore = %q %v", p, err)
	}
	if _, onDrive, _, _, _ = v.List(ctx); !onDrive[rec.ID] {
		t.Fatal("restored item not marked as on the drive")
	}
	copies := len(target.Files())
	if copies == 0 {
		t.Fatal("restoring removed the S3 copy")
	}
	if err := v.Delete(ctx, rec.ID, true); err != nil {
		t.Fatal(err)
	}
	if !drive.Has("/Pictures/a.png") {
		t.Fatal("deleting from the archive removed the restored file")
	}
	if items, _, _, _, _ := v.List(ctx); len(items) != 0 {
		t.Fatalf("still listed: %+v", items)
	}
}

func TestBrowseWithoutS3(t *testing.T) {
	b, store, drive, _ := setup(t)
	v, err := Open(ctx, b, store, drive, srv)
	if err != nil {
		t.Fatal(err)
	}
	if items, _, _, _, err := v.List(ctx); err != nil || len(items) != 0 {
		t.Fatalf("List = %v %v", items, err)
	}
	drive.Put("/Pictures/a.png", pngBytes())
	if _, err := v.Archive(ctx, "/Pictures/a.png", nil, nil); !errors.Is(err, odraz.ErrUnsupported) {
		t.Fatalf("Archive without S3: %v", err)
	}
	if _, err := v.Restore(ctx, "x", nil); !errors.Is(err, odraz.ErrUnsupported) {
		t.Fatalf("Restore without S3: %v", err)
	}
}

func TestListIsCapped(t *testing.T) {
	old := maxItems
	maxItems = 2
	t.Cleanup(func() { maxItems = old })
	b, store, drive, _ := setup(t)
	if err := ConnectS3(ctx, b, store, drive, "https://s3.example.org", "", "photos", "", "K", "S"); err != nil {
		t.Fatal(err)
	}
	v, err := Open(ctx, b, store, drive, srv)
	if err != nil {
		t.Fatal(err)
	}
	for i := range 3 {
		p := fmt.Sprintf("/P/%d.png", i)
		drive.Put(p, pngBytes())
		if _, err := v.Archive(ctx, p, nil, nil); err != nil {
			t.Fatal(err)
		}
	}
	items, _, truncated, _, err := v.List(ctx)
	if err != nil || len(items) != 2 || !truncated {
		t.Fatalf("%d items, truncated %v, %v", len(items), truncated, err)
	}
	if items[0].ArchivedAt.Before(items[1].ArchivedAt) {
		t.Fatal("not newest first")
	}
}

func TestSuggestTargetReadsTheWebUIsChoice(t *testing.T) {
	drive := fakefs.New()
	if _, ok, err := SuggestTarget(ctx, drive); ok || err != nil {
		t.Fatalf("empty drive: %v %v", ok, err)
	}
	d, _ := archive.NewTargetDescriptor("https://s3.example.org", "photos", "phone")
	if err := archive.SetTarget(ctx, drive, d); err != nil {
		t.Fatal(err)
	}
	got, ok, err := SuggestTarget(ctx, drive)
	if err != nil || !ok || got != d {
		t.Fatalf("SuggestTarget = %+v %v %v", got, ok, err)
	}
}

func TestConnectS3BadKeysLeavesNothing(t *testing.T) {
	b, store, drive, target := setup(t)
	target.Before = func(op, p string) error {
		if op != "stat" {
			return fmt.Errorf("403: %w", odraz.ErrAuth)
		}
		return nil
	}
	if err := ConnectS3(ctx, b, store, drive, "https://s3.example.org", "", "photos", "", "KEYID", "BADSECRET"); !errors.Is(err, odraz.ErrAuth) {
		t.Fatalf("err = %v", err)
	}
	if _, err := store.Get(ctx, connect.ArchiveID, accounts.SecretPassword); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatal("bad keys kept")
	}
	if _, ok := b.Archive(); ok {
		t.Fatal("bad target kept")
	}
}

func TestRemoveS3(t *testing.T) {
	b, store, drive, _ := setup(t)
	if err := ConnectS3(ctx, b, store, drive, "https://s3.example.org", "", "photos", "", "K", "S"); err != nil {
		t.Fatal(err)
	}
	if err := RemoveS3(ctx, b, store); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Get(ctx, connect.ArchiveID, accounts.SecretPassword); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatal("keys kept")
	}
	if _, ok := b.Archive(); ok {
		t.Fatal("target kept")
	}
}
