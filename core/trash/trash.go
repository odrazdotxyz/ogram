// Package trash is the app's own trash for phone pictures, the same on both
// platforms: a deleted picture is copied here first, and the app removes the
// original (after the system's own confirmation) only once Put has succeeded.
// Items are kept for a number of days, then purged.
//
// Layout: <dir>/<id>/item.json and <dir>/<id>/data, id 32 lower-case hex.
package trash

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"time"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/ogram/core/photo"
)

const (
	itemFile = "item.json"
	dataFile = "data"
	maxItem  = 64 << 10 // bytes of an item.json
)

var idRE = regexp.MustCompile(`^[0-9a-f]{32}$`)

// Test hooks.
var (
	duringCopy func()                    // called once, after the first chunk is copied
	wrapWriter func(io.Writer) io.Writer // wraps the copy's file
)

// Item is a picture in the trash.
type Item struct {
	ID      string     `json:"id"`
	Name    string     `json:"name"`
	Folder  string     `json:"folder"`
	SHA256  string     `json:"sha256"`
	Size    int64      `json:"size"`
	Taken   time.Time  `json:"taken"`
	Deleted time.Time  `json:"deleted"`
	Kind    photo.Kind `json:"kind"`
}

// Trash is a trash folder.
type Trash struct{ dir string }

// Open uses dir, created if missing.
func Open(dir string) (*Trash, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	return &Trash{dir: dir}, nil
}

func (t *Trash) itemDir(id string) (string, error) {
	if !idRE.MatchString(id) {
		return "", fmt.Errorf("trash: %q is not an item id: %w", id, odraz.ErrInvalidPath)
	}
	return filepath.Join(t.dir, id), nil
}

// Put copies the phone picture a.Path into the trash and checks the copy: the
// source is hashed while it is copied and again afterwards, and the copy is
// read back. Any failure (no space, a source that changed, a copy that
// differs) leaves nothing and returns the error: the original must then stay.
func (t *Trash) Put(ctx context.Context, a photo.Asset, now time.Time) (it Item, err error) {
	var raw [16]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return Item{}, err
	}
	id := hex.EncodeToString(raw[:])
	dir := filepath.Join(t.dir, id)
	if err := os.Mkdir(dir, 0o700); err != nil {
		return Item{}, err
	}
	defer func() {
		if err != nil {
			_ = os.RemoveAll(dir)
		}
	}()
	before, err := os.Stat(a.Path)
	if err != nil {
		return Item{}, err
	}
	if !before.Mode().IsRegular() {
		return Item{}, fmt.Errorf("trash: not a regular file: %w", odraz.ErrInvalidPath)
	}
	sum, size, err := copyFile(ctx, a.Path, filepath.Join(dir, dataFile))
	if err != nil {
		return Item{}, err
	}
	again, err := hashFile(ctx, a.Path)
	if err != nil {
		return Item{}, err
	}
	after, err := os.Stat(a.Path)
	if err != nil {
		return Item{}, err
	}
	if again != sum || after.Size() != size || !after.ModTime().Equal(before.ModTime()) {
		return Item{}, fmt.Errorf("trash: %s changed while it was copied: %w", a.Name, odraz.ErrChanged)
	}
	copied, err := hashFile(ctx, filepath.Join(dir, dataFile))
	if err != nil {
		return Item{}, err
	}
	if copied != sum {
		return Item{}, fmt.Errorf("trash: the copy of %s differs: %w", a.Name, odraz.ErrChecksum)
	}
	it = Item{ID: id, Name: a.Name, Folder: a.Folder, SHA256: sum, Size: size,
		Taken: a.Taken.UTC(), Deleted: now.UTC(), Kind: a.Kind}
	data, err := json.Marshal(it)
	if err != nil {
		return Item{}, err
	}
	if err := writeSynced(filepath.Join(dir, itemFile), data); err != nil {
		return Item{}, err
	}
	// The item's folder and its entry in the trash must survive a power loss:
	// the app removes the original once Put returns.
	if err := syncDir(dir); err != nil {
		return Item{}, err
	}
	if err := syncDir(t.dir); err != nil {
		return Item{}, err
	}
	return it, nil
}

// syncDir flushes a folder's entries to the disk.
func syncDir(p string) error {
	d, err := os.Open(p)
	if err != nil {
		return err
	}
	defer d.Close()
	return d.Sync()
}

func copyFile(ctx context.Context, from, to string) (string, int64, error) {
	src, err := os.Open(from)
	if err != nil {
		return "", 0, err
	}
	defer src.Close()
	dst, err := os.OpenFile(to, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if err != nil {
		return "", 0, err
	}
	var w io.Writer = dst
	if wrapWriter != nil {
		w = wrapWriter(dst)
	}
	h := sha256.New()
	buf := make([]byte, 64<<10)
	var n int64
	hooked := false
	for {
		if err := ctx.Err(); err != nil {
			dst.Close()
			return "", 0, err
		}
		k, rerr := src.Read(buf)
		if k > 0 {
			h.Write(buf[:k])
			if _, werr := w.Write(buf[:k]); werr != nil {
				dst.Close()
				return "", 0, werr
			}
			n += int64(k)
			if !hooked && duringCopy != nil {
				hooked = true
				duringCopy()
			}
		}
		if rerr == io.EOF {
			break
		}
		if rerr != nil {
			dst.Close()
			return "", 0, rerr
		}
	}
	if err := dst.Sync(); err != nil {
		dst.Close()
		return "", 0, err
	}
	if err := dst.Close(); err != nil {
		return "", 0, err
	}
	return hex.EncodeToString(h.Sum(nil)), n, nil
}

func hashFile(ctx context.Context, p string) (string, error) {
	f, err := os.Open(p)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	buf := make([]byte, 64<<10)
	for {
		if err := ctx.Err(); err != nil {
			return "", err
		}
		k, rerr := f.Read(buf)
		h.Write(buf[:k])
		if rerr == io.EOF {
			return hex.EncodeToString(h.Sum(nil)), nil
		}
		if rerr != nil {
			return "", rerr
		}
	}
}

func writeSynced(p string, data []byte) error {
	f, err := os.OpenFile(p, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	if _, err := f.Write(data); err != nil {
		f.Close()
		return err
	}
	if err := f.Sync(); err != nil {
		f.Close()
		return err
	}
	return f.Close()
}

// read returns the item in dir, checked against its data.
func (t *Trash) read(id string) (Item, error) {
	dir, err := t.itemDir(id)
	if err != nil {
		return Item{}, err
	}
	f, err := os.Open(filepath.Join(dir, itemFile))
	if err != nil {
		return Item{}, err
	}
	defer f.Close()
	raw, err := io.ReadAll(io.LimitReader(f, maxItem+1))
	if err != nil {
		return Item{}, err
	}
	var it Item
	if len(raw) > maxItem || json.Unmarshal(raw, &it) != nil || it.ID != id {
		return Item{}, fmt.Errorf("trash: item %s is damaged: %w", id, odraz.ErrInvalidPath)
	}
	st, err := os.Stat(filepath.Join(dir, dataFile))
	if err != nil || !st.Mode().IsRegular() || st.Size() != it.Size {
		return Item{}, fmt.Errorf("trash: item %s has lost its picture: %w", id, odraz.ErrInvalidPath)
	}
	return it, nil
}

// List returns the items, most recently deleted first. A damaged item is
// skipped.
func (t *Trash) List() ([]Item, error) {
	entries, err := os.ReadDir(t.dir)
	if err != nil {
		return nil, err
	}
	var out []Item
	for _, e := range entries {
		if !e.IsDir() || !idRE.MatchString(e.Name()) {
			continue
		}
		if it, err := t.read(e.Name()); err == nil {
			out = append(out, it)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if !out[i].Deleted.Equal(out[j].Deleted) {
			return out[i].Deleted.After(out[j].Deleted)
		}
		return out[i].ID < out[j].ID
	})
	return out, nil
}

// Path returns the file of the item, to show it or to restore it from.
func (t *Trash) Path(id string) (string, error) {
	if _, err := t.read(id); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return "", fmt.Errorf("trash: no item %s: %w", id, odraz.ErrNotFound)
		}
		return "", err
	}
	return filepath.Join(t.dir, id, dataFile), nil
}

// Remove deletes the item for good (after the app restored it, or when the
// user deletes it from the trash). A missing item is not an error.
func (t *Trash) Remove(id string) error {
	dir, err := t.itemDir(id)
	if err != nil {
		return err
	}
	return os.RemoveAll(dir)
}

// Empty removes every item, damaged ones included.
func (t *Trash) Empty() error {
	entries, err := os.ReadDir(t.dir)
	if err != nil {
		return err
	}
	var errs []error
	for _, e := range entries {
		errs = append(errs, os.RemoveAll(filepath.Join(t.dir, e.Name())))
	}
	return errors.Join(errs...)
}

// Purge removes the items deleted days ago or longer (days < 1 counts as 1),
// and damaged items whose folder is that old.
func (t *Trash) Purge(now time.Time, days int) (int, error) {
	limit := time.Duration(max(days, 1)) * 24 * time.Hour
	entries, err := os.ReadDir(t.dir)
	if err != nil {
		return 0, err
	}
	removed := 0
	for _, e := range entries {
		if !e.IsDir() || !idRE.MatchString(e.Name()) {
			continue
		}
		when := time.Time{}
		if it, err := t.read(e.Name()); err == nil {
			when = it.Deleted
		} else if info, err := e.Info(); err == nil {
			when = info.ModTime()
		}
		if when.IsZero() || now.Sub(when) < limit {
			continue
		}
		if err := os.RemoveAll(filepath.Join(t.dir, e.Name())); err != nil {
			return removed, err
		}
		removed++
	}
	return removed, nil
}

// Size is the bytes the trash's pictures take.
func (t *Trash) Size() (int64, error) {
	var total int64
	err := filepath.WalkDir(t.dir, func(p string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() && d.Name() == dataFile {
			if info, err := d.Info(); err == nil {
				total += info.Size()
			}
		}
		return nil
	})
	return total, err
}
