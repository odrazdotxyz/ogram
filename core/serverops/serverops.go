// Package serverops is what the user does to server files: new folder, move,
// delete, save to the phone, star and unstar, and confirming that a phone
// picture and a server file are the same. Nothing here touches the reserved
// folder /.odraz, overwrites a file, or deletes one that changed since the
// user saw it.
package serverops

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"time"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/favorites"
	"github.com/odrazdotxyz/ogram/core/index"
	"github.com/odrazdotxyz/ogram/core/names"
	"github.com/odrazdotxyz/ogram/core/photo"
)

// clean validates a drive path outside the reserved folder.
func clean(p string) (string, error) {
	c, err := files.CleanPath(p)
	if err != nil || scaffold.Inside(c) {
		return "", fmt.Errorf("serverops: %q is not a path for this: %w", p, odraz.ErrInvalidPath)
	}
	return c, nil
}

func join(dir, name string) string {
	if dir == "/" {
		return "/" + name
	}
	return dir + "/" + name
}

// Mkdir creates the folder name in parent and returns its path. The name is
// made safe; an existing folder is fine, a file of that name is ErrExists.
func Mkdir(ctx context.Context, fs files.FS, parent, name string) (string, error) {
	dir, err := clean(parent)
	if err != nil {
		return "", err
	}
	stem, ext, err := names.Safe(name)
	if err != nil {
		return "", err
	}
	p := join(dir, names.Numbered(stem, ext, 1))
	if scaffold.Inside(p) {
		return "", fmt.Errorf("serverops: %q is reserved: %w", p, odraz.ErrInvalidPath)
	}
	st, err := fs.Stat(ctx, p)
	switch {
	case err == nil && st.IsDir:
		return p, nil
	case err == nil:
		return "", fmt.Errorf("serverops: a file is named %s: %w", p, odraz.ErrExists)
	case !errors.Is(err, odraz.ErrNotFound):
		return "", err
	}
	return p, fs.Mkdir(ctx, p)
}

// Move moves the file from into the folder toFolder without overwriting: a
// taken name gets "name (2).ext". The index pair, if any, follows the file.
// ix may be nil.
func Move(ctx context.Context, fs files.FS, ix *index.Index, from, toFolder string) (string, error) {
	src, err := clean(from)
	if err != nil {
		return "", err
	}
	dir, err := clean(toFolder)
	if err != nil {
		return "", err
	}
	st, err := fs.Stat(ctx, src)
	if err != nil {
		return "", err
	}
	if st.IsDir {
		return "", fmt.Errorf("serverops: %s is a folder: %w", src, odraz.ErrInvalidPath)
	}
	if d, _ := files.Split(src); d == dir {
		return src, nil
	}
	stem, ext, err := names.Safe(st.Name)
	if err != nil {
		return "", err
	}
	for n := 1; n <= names.MaxNumber; n++ {
		to := join(dir, names.Numbered(stem, ext, n))
		err := moveFile(ctx, fs, src, to, st.Size)
		if errors.Is(err, odraz.ErrExists) {
			continue
		}
		if err != nil {
			return "", err
		}
		return to, follow(ctx, fs, ix, src, to)
	}
	return "", fmt.Errorf("serverops: no free name for %s in %s: %w", st.Name, dir, odraz.ErrExists)
}

// moveFile uses the server's move, or copies and then deletes the source
// once the copy has the source's size.
func moveFile(ctx context.Context, fs files.FS, from, to string, size int64) error {
	err := fs.Move(ctx, from, to, false)
	if !errors.Is(err, odraz.ErrUnsupported) {
		return err
	}
	if err := files.Copy(ctx, fs, from, to, false); err != nil {
		return err
	}
	st, err := fs.Stat(ctx, to)
	if err != nil {
		return err
	}
	if st.Size != size {
		return fmt.Errorf("serverops: the copy of %s has %d bytes, not %d: %w", from, st.Size, size, odraz.ErrChecksum)
	}
	return fs.Delete(ctx, from, false)
}

// follow points the index pair of from at to.
func follow(ctx context.Context, fs files.FS, ix *index.Index, from, to string) error {
	if ix == nil {
		return nil
	}
	p, ok, err := ix.ByServerPath(from)
	if err != nil || !ok {
		return err
	}
	st, err := fs.Stat(ctx, to)
	if err != nil {
		return ix.Delete(p.AssetID) // cannot tell what is there: forget the pair
	}
	p.ServerPath, p.ETag = to, st.ETag
	return ix.Put(p)
}

// Delete removes the server file at path if it is still the one the user saw
// (etag); a file changed since is kept (ErrChanged). The server's trash keeps
// what is deleted. The index pair is removed. ix may be nil.
func Delete(ctx context.Context, fs files.FS, ix *index.Index, path, etag string) error {
	p, err := clean(path)
	if err != nil {
		return err
	}
	if etag == "" {
		return fmt.Errorf("serverops: deleting needs the version the user saw: %w", odraz.ErrInvalidPath)
	}
	err = odraz.ErrUnsupported
	if cd, ok := fs.(files.ConditionalDeleter); ok {
		err = cd.DeleteIfMatch(ctx, p, etag)
	}
	if errors.Is(err, odraz.ErrUnsupported) {
		st, serr := fs.Stat(ctx, p)
		switch {
		case serr != nil:
			return serr
		case st.IsDir:
			return fmt.Errorf("serverops: %s is a folder: %w", p, odraz.ErrInvalidPath)
		case st.ETag != etag:
			return fmt.Errorf("serverops: %s changed since it was shown: %w", p, odraz.ErrChanged)
		}
		err = fs.Delete(ctx, p, false)
	}
	if err != nil {
		return err
	}
	if ix != nil {
		if pair, ok, perr := ix.ByServerPath(p); perr == nil && ok {
			return ix.Delete(pair.AssetID)
		}
	}
	return nil
}

// Download saves the server file at path into localDir under a safe name of
// its own (resuming a .part left by an earlier attempt), then checks the size
// and, where the server keeps one, the hash. A mismatch removes the local file
// (ErrChecksum).
func Download(ctx context.Context, fs files.FS, path, localDir string, progress func(done, total int64)) (string, error) {
	p, err := clean(path)
	if err != nil {
		return "", err
	}
	st, err := fs.Stat(ctx, p)
	if err != nil {
		return "", err
	}
	if st.IsDir {
		return "", fmt.Errorf("serverops: %s is a folder: %w", p, odraz.ErrInvalidPath)
	}
	stem, ext, err := names.Safe(st.Name)
	if err != nil {
		return "", err
	}
	local := ""
	for n := 1; n <= names.MaxNumber && local == ""; n++ {
		c := filepath.Join(localDir, names.Numbered(stem, ext, n))
		if _, err := os.Lstat(c); errors.Is(err, os.ErrNotExist) {
			local = c
		}
	}
	if local == "" {
		return "", fmt.Errorf("serverops: no free name for %s: %w", st.Name, odraz.ErrExists)
	}
	if err := files.DownloadFile(ctx, fs, p, local, files.DownloadOptions{Progress: progress}); err != nil {
		return "", err
	}
	if err := verifyLocal(ctx, fs, p, local, st.Size); err != nil {
		_ = os.Remove(local)
		return "", err
	}
	return local, nil
}

func verifyLocal(ctx context.Context, fs files.FS, remote, local string, size int64) error {
	info, err := os.Stat(local)
	if err != nil {
		return err
	}
	if info.Size() != size {
		return fmt.Errorf("serverops: %s has %d bytes, the server %d: %w", filepath.Base(local), info.Size(), size, odraz.ErrChecksum)
	}
	h, ok := fs.(files.Hasher)
	if !ok {
		return nil
	}
	want, err := h.SHA256(ctx, remote)
	if errors.Is(err, odraz.ErrUnsupported) {
		return nil
	}
	if err != nil {
		return err
	}
	got, err := hashFile(ctx, local)
	if err != nil {
		return err
	}
	if got != want {
		return fmt.Errorf("serverops: %s does not hold the server's content: %w", filepath.Base(local), odraz.ErrChecksum)
	}
	return nil
}

func hashFile(ctx context.Context, p string) (string, error) {
	f, err := os.Open(p)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, ctxReader{ctx, f}); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

type ctxReader struct {
	ctx context.Context
	r   io.Reader
}

func (c ctxReader) Read(b []byte) (int, error) {
	if err := c.ctx.Err(); err != nil {
		return 0, err
	}
	return c.r.Read(b)
}

// Star makes the server file at path a favorite (a marker in the drive) and
// returns its hash: the index pair's when it still holds, else the file is
// read. ix may be nil.
func Star(ctx context.Context, fs files.FS, ix *index.Index, path string) (string, error) {
	p, err := clean(path)
	if err != nil {
		return "", err
	}
	st, err := fs.Stat(ctx, p)
	if err != nil {
		return "", err
	}
	if st.IsDir {
		return "", fmt.Errorf("serverops: %s is a folder: %w", p, odraz.ErrInvalidPath)
	}
	sha := ""
	if ix != nil {
		if pair, ok, err := ix.ByServerPath(p); err == nil && ok && pair.SHA256 != "" &&
			pair.Size == st.Size && (pair.ETag == "" || st.ETag == "" || pair.ETag == st.ETag) {
			sha = pair.SHA256
		}
	}
	if sha == "" {
		if sha, err = files.SHA256(ctx, fs, p); err != nil {
			return "", err
		}
	}
	return sha, favorites.Set(ctx, fs, favorites.Marker{SHA256: sha, Path: p, Name: st.Name, Size: st.Size})
}

// Unstar removes the favorite with this hash.
func Unstar(ctx context.Context, fs files.FS, sha string) error {
	return favorites.Unset(ctx, fs, sha)
}

// Confirm hashes the phone picture and the server file; when they are the
// same it stores the pair and returns true.
func Confirm(ctx context.Context, fs files.FS, ix *index.Index, a photo.Asset, serverPath string) (bool, error) {
	p, err := clean(serverPath)
	if err != nil {
		return false, err
	}
	st, err := fs.Stat(ctx, p)
	if err != nil {
		return false, err
	}
	if st.IsDir || st.Size != a.Size {
		return false, nil
	}
	local, err := hashFile(ctx, a.Path)
	if err != nil {
		return false, err
	}
	remote, err := files.SHA256(ctx, fs, p)
	if err != nil {
		return false, err
	}
	if local != remote {
		return false, nil
	}
	return true, ix.Put(index.Pair{AssetID: a.ID, ServerPath: p, SHA256: local, ETag: st.ETag, Size: st.Size, SyncedAt: time.Now().UTC()})
}
