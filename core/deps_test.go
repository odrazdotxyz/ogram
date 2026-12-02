package core

import (
	"path/filepath"
	"testing"
	"time"

	archive "github.com/odrazdotxyz/archive-companion"
	"github.com/odrazdotxyz/archive-companion/fakefs"
	"github.com/odrazdotxyz/archive-companion/media"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/favorites"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/manifest"
	"go.etcd.io/bbolt"
)

// TestDependenciesAreWired fails when a module the core builds on is missing
// or is not at a version with the parts the core uses.
func TestDependenciesAreWired(t *testing.T) {
	if p, err := files.CleanPath("/a/../b"); err != nil || p != "/b" {
		t.Errorf("CleanPath = %q, %v", p, err)
	}
	if manifest.Photos != "photos" {
		t.Errorf("manifest.Photos = %q", manifest.Photos)
	}
	if favorites.Dir != "/.odraz/favorites" {
		t.Errorf("favorites.Dir = %q", favorites.Dir)
	}
	if archive.Dir != "/.odraz/archive/photos" {
		t.Errorf("archive.Dir = %q", archive.Dir)
	}
	if k := media.KindOf("a.jpg", ""); k != media.Photo {
		t.Errorf("KindOf(a.jpg) = %v", k)
	}
	if fakefs.New() == nil {
		t.Error("fakefs.New() is nil")
	}
	db, err := bbolt.Open(filepath.Join(t.TempDir(), "x.db"), 0o600, &bbolt.Options{Timeout: time.Second})
	if err != nil {
		t.Fatal(err)
	}
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
}
