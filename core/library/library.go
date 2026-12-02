// Package library reads the server side of the gallery: which folder of the
// drive is the Photos folder (the drive manifest, shared with the web UI), the
// pictures and videos in it, and their thumbnails. What it reads from the drive
// is untrusted: sizes are capped, a bad folder choice counts as none, and an
// unreadable manifest is never written over.
package library

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"sort"
	"strings"

	"github.com/odrazdotxyz/archive-companion/media"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/manifest"
	"github.com/odrazdotxyz/ogram/core/photo"
)

// MaxFallbacks is how many thumbnails are made from the file at once (each
// holds up to 64 MiB in memory while it is read and decoded).
const MaxFallbacks = 2

// MaxPhotos is the most pictures ListPhotos returns.
const MaxPhotos = 100000

// maxPhotos is MaxPhotos; tests lower it.
var maxPhotos = MaxPhotos

// fallbackSlots bounds the thumbnails made from the file.
var fallbackSlots = make(chan struct{}, MaxFallbacks)

const (
	// maxOriginal is the largest file read to make a thumbnail.
	maxOriginal = 64 << 20
	// maxPreview is the largest server preview accepted.
	maxPreview   = 16 << 20
	minEdge      = 64
	maxEdgeLimit = 1024
)

// cleanFolder validates a Photos folder: inside the drive, not its root, not
// the reserved folder or anything in it.
func cleanFolder(p string) (string, error) {
	if !strings.HasPrefix(p, "/") {
		return "", fmt.Errorf("library: %q is not an absolute path: %w", p, odraz.ErrInvalidPath)
	}
	c, err := files.CleanPath(p)
	if err != nil {
		return "", fmt.Errorf("library: %q: %w", p, odraz.ErrInvalidPath)
	}
	if files.IsRoot(c) || scaffold.Inside(c) {
		return "", fmt.Errorf("library: %q cannot be the Photos folder: %w", p, odraz.ErrInvalidPath)
	}
	return c, nil
}

// PhotosFolder returns the drive's Photos folder. None chosen, or a choice that
// is not a valid folder path, is ("", false, nil). An unreadable or newer
// manifest gives an error matching manifest.ErrUnreadable.
func PhotosFolder(ctx context.Context, fs files.FS) (string, bool, error) {
	m, err := manifest.Read(ctx, fs)
	if err != nil {
		return "", false, err
	}
	sec, ok := m.Sections[manifest.Photos]
	if !ok || sec.Folder == "" {
		return "", false, nil
	}
	folder, err := cleanFolder(sec.Folder)
	if err != nil {
		return "", false, nil
	}
	return folder, true, nil
}

// SetPhotosFolder makes folder the drive's Photos folder, keeping the rest of
// the manifest. It refuses the root, the reserved folder and anything in it
// (ErrInvalidPath), a missing folder (ErrNotFound), a file (ErrInvalidPath)
// and an unreadable manifest, which it leaves untouched.
func SetPhotosFolder(ctx context.Context, fs files.FS, folder string) error {
	c, err := cleanFolder(folder)
	if err != nil {
		return err
	}
	st, err := fs.Stat(ctx, c)
	if err != nil {
		return err
	}
	if !st.IsDir {
		return fmt.Errorf("library: %s is a file, not a folder: %w", c, odraz.ErrInvalidPath)
	}
	return manifest.Update(ctx, fs, func(m *manifest.Manifest) error {
		sec := m.Sections[manifest.Photos]
		sec.Folder = c
		m.Sections[manifest.Photos] = sec
		return nil
	})
}

var errTooMany = errors.New("library: too many photos")

// ErrPartial means some subfolders of the Photos folder could not be listed
// (an offline external storage, a folder too large for one listing): the list
// holds the rest, and the error names the folders.
var ErrPartial = errors.New("library: some folders could not be listed")

// ListPhotos walks the Photos folder and returns its pictures and videos,
// skipping folders whose name starts with ".". It stops at MaxPhotos and
// reports truncated. No folder chosen gives an empty list. An unreadable or
// newer manifest gives an empty list and an error matching
// manifest.ErrUnreadable, so the app can say why (the drive is browsed as if
// no folder were chosen, and the manifest is never written). A subfolder that
// cannot be listed is skipped: the list holds the rest and the error matches
// ErrPartial. The Photos folder itself failing is an error with no list.
// Favorite is left false: favorites are the drive's markers (scaffold/favorites).
func ListPhotos(ctx context.Context, fs files.FS) (list []photo.File, truncated bool, err error) {
	folder, ok, err := PhotosFolder(ctx, fs)
	if err != nil || !ok {
		return nil, false, err
	}
	return listFolder(ctx, fs, folder)
}

// ListFolder is ListPhotos for any folder outside the reserved one (the backup
// folder, say), with the same rules. A missing folder is an empty list.
func ListFolder(ctx context.Context, fs files.FS, folder string) ([]photo.File, bool, error) {
	c, err := files.CleanPath(folder)
	if err != nil || scaffold.Inside(c) {
		return nil, false, fmt.Errorf("library: %q cannot be listed: %w", folder, odraz.ErrInvalidPath)
	}
	list, truncated, err := listFolder(ctx, fs, c)
	if errors.Is(err, odraz.ErrNotFound) {
		return nil, false, nil
	}
	return list, truncated, err
}

func listFolder(ctx context.Context, fs files.FS, folder string) (list []photo.File, truncated bool, err error) {
	var skipped []error
	var walk func(dir string) error
	walk = func(dir string) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		kids, err := fs.List(ctx, dir)
		if err != nil {
			if dir == folder || ctx.Err() != nil {
				return err
			}
			skipped = append(skipped, fmt.Errorf("%s: %w", dir, err))
			return nil
		}
		sort.Slice(kids, func(i, j int) bool { return kids[i].Name < kids[j].Name })
		for _, e := range kids {
			if e.IsDir {
				if strings.HasPrefix(e.Name, ".") || scaffold.Inside(e.Path) || !files.IsWithin(folder, e.Path) || e.Path == dir {
					continue
				}
				if err := walk(e.Path); err != nil {
					return err
				}
				continue
			}
			if scaffold.Inside(e.Path) || e.Size < 0 {
				continue
			}
			kind := kindOf(e.Name, e.MimeType)
			if kind == "" {
				continue
			}
			if len(list) >= maxPhotos {
				return errTooMany
			}
			list = append(list, photo.File{Path: e.Path, Name: e.Name, Mime: e.MimeType, ETag: e.ETag,
				Size: e.Size, ModTime: e.ModTime, Kind: kind})
		}
		return nil
	}
	err = walk(folder)
	if errors.Is(err, errTooMany) {
		truncated, err = true, nil
	}
	if err != nil {
		return nil, false, err
	}
	if len(skipped) > 0 {
		return list, truncated, fmt.Errorf("%w: %w", ErrPartial, errors.Join(skipped...))
	}
	return list, truncated, nil
}

func kindOf(name, mime string) photo.Kind {
	switch media.KindOf(name, mime) {
	case media.Photo:
		return photo.Image
	case media.Video:
		return photo.Video
	}
	return ""
}

// Thumbnail returns a small picture of the file at path. maxEdge is clamped to
// 64..1024 and asked of the server's preview when it has one; without one, or
// when the server fails to make it, an image file of at most 64 MiB is read and
// shrunk to a JPEG of at most 512 pixels, at most MaxFallbacks at a time. A
// path in the reserved folder is ErrInvalidPath. A file that is not an image, a video the server cannot preview, a
// file too big or one that cannot be decoded gives ErrUnsupported.
func Thumbnail(ctx context.Context, fs files.FS, path string, maxEdge int) ([]byte, string, error) {
	p, err := files.CleanPath(path)
	if err != nil {
		return nil, "", err
	}
	if scaffold.Inside(p) {
		return nil, "", fmt.Errorf("library: %s is in the reserved folder: %w", p, odraz.ErrInvalidPath)
	}
	edge := min(max(maxEdge, minEdge), maxEdgeLimit)
	rc, ct, err := files.Preview(ctx, fs, p, edge, edge)
	if err == nil {
		data, rerr := io.ReadAll(io.LimitReader(rc, maxPreview+1))
		rc.Close()
		if rerr == nil && len(data) > 0 && len(data) <= maxPreview && strings.HasPrefix(strings.ToLower(ct), "image/") {
			return data, ct, nil
		}
		if rerr != nil && ctx.Err() != nil {
			return nil, "", ctx.Err()
		}
		// a broken preview: fall back to the file
	} else if ctx.Err() != nil {
		return nil, "", ctx.Err()
	}
	// No preview, or the server failed to make one: make it from the file.

	select {
	case fallbackSlots <- struct{}{}:
		defer func() { <-fallbackSlots }()
	case <-ctx.Done():
		return nil, "", ctx.Err()
	}

	st, err := fs.Stat(ctx, p)
	if err != nil {
		return nil, "", err
	}
	if st.IsDir {
		return nil, "", fmt.Errorf("library: %s is a folder: %w", p, odraz.ErrInvalidPath)
	}
	if media.KindOf(st.Name, st.MimeType) != media.Photo {
		return nil, "", fmt.Errorf("library: no thumbnail for %s: %w", st.Name, odraz.ErrUnsupported)
	}
	if st.Size > maxOriginal {
		return nil, "", fmt.Errorf("library: %s is too big for a thumbnail: %w", st.Name, odraz.ErrUnsupported)
	}
	r, err := fs.Read(ctx, p, 0, -1)
	if err != nil {
		return nil, "", err
	}
	defer r.Close()
	data, err := io.ReadAll(io.LimitReader(r, maxOriginal+1))
	if err != nil {
		return nil, "", err
	}
	if len(data) > maxOriginal {
		return nil, "", fmt.Errorf("library: %s is too big for a thumbnail: %w", st.Name, odraz.ErrUnsupported)
	}
	img, err := media.FromReader(bytes.NewReader(data))
	if err != nil {
		return nil, "", err
	}
	return img.JPEG, "image/jpeg", nil
}
