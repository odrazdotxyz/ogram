// Package backup uploads a phone picture to the server without ever
// overwriting: a name taken by other content gets a numbered name, the same
// content is recognised and skipped, and the upload is read back before it
// counts. A file that changes while it is read leaves nothing on the server:
// its last bytes are held back until the whole content is checked. Upload
// never deletes a server file, since one at its name may be another device's;
// a read-back that does not match is reported (ErrChecksum).
package backup

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold"
	"github.com/odrazdotxyz/ogram/core/photo"
)

// DefaultBase is the default upload folder.
const DefaultBase = "/Photos/ogram"

const (
	maxName   = 200 // bytes of a file name on the server
	maxNumber = 99  // the highest "name (N).ext" tried
	maxExt    = 16  // a longer "extension" is part of the name
)

// afterHash is called, in tests, once the local file has been hashed.
var afterHash func()

// Destination is <base>/YYYY/MM in UTC; a zero time gives <base>/undated.
func Destination(base string, taken time.Time) string {
	b := path.Clean("/" + base)
	if taken.IsZero() {
		return path.Join(b, "undated")
	}
	u := taken.UTC()
	return path.Join(b, fmt.Sprintf("%04d", u.Year()), fmt.Sprintf("%02d", int(u.Month())))
}

// Result says what Upload did. ETag is the server file's, for the index. Skipped means the same content was already
// there (nothing was uploaded); Renamed that the name had to change.
type Result struct {
	ServerPath, SHA256, ETag string
	Size                     int64
	Skipped, Renamed         bool
}

// Upload backs up the phone file a.Path to Destination(base, a.Taken) under a
// safe form of a.Name. progress, if set, is called with bytes sent and the
// total, never going back, ending at the total.
func Upload(ctx context.Context, fs files.FS, base string, a photo.Asset, progress func(done, total int64)) (Result, error) {
	if err := ctx.Err(); err != nil {
		return Result{}, err
	}
	stem, ext, err := safeName(a.Name)
	if err != nil {
		return Result{}, err
	}
	b, err := files.CleanPath(base)
	if err != nil || !strings.HasPrefix(base, "/") || scaffold.Inside(b) {
		return Result{}, fmt.Errorf("backup: %q cannot be the upload folder: %w", base, odraz.ErrInvalidPath)
	}
	dir := Destination(b, a.Taken)

	seen, err := measure(ctx, a.Path)
	if err != nil {
		return Result{}, err
	}
	if afterHash != nil {
		afterHash()
	}
	if err := fs.Mkdir(ctx, dir); err != nil {
		return Result{}, err
	}

	// The same content may already be there under any number (an earlier one
	// deleted since): one listing finds it.
	differs := map[string]bool{} // targets already hashed and found different
	if kids, err := fs.List(ctx, dir); err == nil {
		byName := make(map[string]files.Entry, len(kids))
		for _, e := range kids {
			byName[e.Name] = e
		}
		for n := 1; n <= maxNumber; n++ {
			name := numbered(stem, ext, n)
			e, ok := byName[name]
			if !ok || e.IsDir || e.Size != seen.size {
				continue
			}
			target := dir + "/" + name
			sum, err := files.SHA256(ctx, fs, target)
			if err != nil {
				return Result{}, err
			}
			if sum == seen.sum {
				return Result{ServerPath: target, SHA256: seen.sum, ETag: e.ETag, Size: seen.size, Skipped: true, Renamed: n > 1}, nil
			}
			differs[target] = true
		}
	} else if ctx.Err() != nil {
		return Result{}, ctx.Err()
	}

	// Progress never goes back, even when a retry starts the bytes again.
	var high int64
	report := func(done, total int64) {
		if progress != nil && done > high {
			high = done
			progress(done, total)
		}
	}

	retried := false // a write of this name already met ErrExists once
	for n := 1; n <= maxNumber; {
		target := dir + "/" + numbered(stem, ext, n)
		st, err := fs.Stat(ctx, target)
		switch {
		case err == nil:
			if !st.IsDir && st.Size == seen.size && !differs[target] {
				sum, err := files.SHA256(ctx, fs, target)
				if err != nil {
					return Result{}, err
				}
				if sum == seen.sum {
					return Result{ServerPath: target, SHA256: seen.sum, ETag: st.ETag, Size: seen.size, Skipped: true, Renamed: n > 1}, nil
				}
			}
			n, retried = n+1, false
			continue
		case !errors.Is(err, odraz.ErrNotFound):
			return Result{}, err
		}
		err = write(ctx, fs, target, a.Path, seen, report)
		if errors.Is(err, odraz.ErrExists) {
			// Another device was first: look at what it wrote. If the name is
			// still taken but not visible (a server that folds case), move on.
			if retried {
				n, retried = n+1, false
			} else {
				retried = true
			}
			continue
		}
		if err != nil {
			if errors.Is(err, odraz.ErrChanged) || seen.changed(a.Path) {
				return Result{}, fmt.Errorf("backup: %s changed while it was read: %w", a.Name, odraz.ErrChanged)
			}
			return Result{}, err
		}
		// Nothing is deleted from here on: the file at target can be another
		// device's (a server whose no-overwrite check is not atomic), and what
		// was sent is whole and is the content that was hashed.
		if seen.changed(a.Path) {
			return Result{}, fmt.Errorf("backup: %s changed while it was read: %w", a.Name, odraz.ErrChanged)
		}
		etag, err := verify(ctx, fs, target, seen)
		if err != nil {
			return Result{}, err
		}
		return Result{ServerPath: target, SHA256: seen.sum, ETag: etag, Size: seen.size, Renamed: n > 1}, nil
	}
	return Result{}, fmt.Errorf("backup: no free name for %s%s in %s: %w", stem, ext, dir, odraz.ErrExists)
}

// seenFile is what the first read of the phone file saw.
type seenFile struct {
	size int64
	mod  time.Time
	sum  string
}

func measure(ctx context.Context, p string) (seenFile, error) {
	f, err := os.Open(p)
	if err != nil {
		return seenFile{}, err
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return seenFile{}, err
	}
	if !st.Mode().IsRegular() {
		return seenFile{}, fmt.Errorf("backup: not a regular file: %w", odraz.ErrInvalidPath)
	}
	h := sha256.New()
	n, err := io.Copy(h, ctxReader{ctx, f})
	if err != nil {
		return seenFile{}, err
	}
	if n != st.Size() {
		return seenFile{}, fmt.Errorf("backup: the file changed while it was read: %w", odraz.ErrChanged)
	}
	return seenFile{size: n, mod: st.ModTime(), sum: hex.EncodeToString(h.Sum(nil))}, nil
}

// changed reports whether the phone file is no longer what measure saw.
func (l seenFile) changed(p string) bool {
	st, err := os.Stat(p)
	return err != nil || st.Size() != l.size || !st.ModTime().Equal(l.mod)
}

// write uploads the file without overwriting. The reader refuses to end
// unless it gave exactly the bytes measure hashed, so a backend reading to
// the end stores nothing when the file changed.
func write(ctx context.Context, fs files.FS, target, localPath string, seen seenFile, progress func(done, total int64)) error {
	f, err := os.Open(localPath)
	if err != nil {
		return err
	}
	defer f.Close()
	r := &checkedReader{r: ctxReader{ctx, f}, h: sha256.New(), want: seen, progress: progress}
	err = fs.Write(ctx, target, r, files.WriteOptions{Size: seen.size, SHA256: seen.sum})
	if err != nil {
		return err
	}
	if progress != nil && r.done < seen.size {
		progress(seen.size, seen.size) // a backend that did not read to the end itself
	}
	return nil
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

type checkedReader struct {
	r io.Reader
	h interface {
		io.Writer
		Sum([]byte) []byte
	}
	want     seenFile
	done     int64
	progress func(done, total int64)
}

func (c *checkedReader) Read(b []byte) (int, error) {
	left := c.want.size - c.done
	if left == 0 {
		if err := c.final(); err != nil {
			return 0, err
		}
		return 0, io.EOF
	}
	if int64(len(b)) > left {
		b = b[:left]
	}
	n, err := c.r.Read(b)
	c.h.Write(b[:n])
	if err == io.EOF && int64(n) < left {
		return 0, fmt.Errorf("backup: the file shrank while it was read: %w", odraz.ErrChanged)
	}
	if err != nil && err != io.EOF {
		return 0, err
	}
	if int64(n) == left {
		// The last bytes go out only once the whole content is known to be the
		// one hashed: a server never receives Content-Length bytes of a changed
		// file, so every backend discards the upload (net/http sends the full
		// body before it reads past it).
		if err := c.final(); err != nil {
			return 0, err
		}
	}
	c.done += int64(n)
	if n > 0 && c.progress != nil {
		c.progress(c.done, c.want.size)
	}
	return n, nil
}

// final checks that the file has ended and hashes to what measure saw.
func (c *checkedReader) final() error {
	var one [1]byte
	if n, _ := c.r.Read(one[:]); n > 0 {
		return fmt.Errorf("backup: the file grew while it was read: %w", odraz.ErrChanged)
	}
	if hex.EncodeToString(c.h.Sum(nil)) != c.want.sum {
		return fmt.Errorf("backup: the file changed while it was read: %w", odraz.ErrChanged)
	}
	return nil
}

// verify reads the upload back: the size, and the stored hash where the
// backend keeps one. It returns the file's ETag. A mismatch is ErrChecksum and
// the file is left as it is.
func verify(ctx context.Context, fs files.FS, target string, seen seenFile) (string, error) {
	st, err := fs.Stat(ctx, target)
	if err != nil {
		return "", err
	}
	if st.IsDir || st.Size != seen.size {
		return "", fmt.Errorf("backup: %s holds %d bytes, sent %d: %w", target, st.Size, seen.size, odraz.ErrChecksum)
	}
	h, ok := fs.(files.Hasher)
	if !ok {
		return st.ETag, nil
	}
	sum, err := h.SHA256(ctx, target)
	if errors.Is(err, odraz.ErrUnsupported) {
		return st.ETag, nil
	}
	if err != nil {
		return "", err
	}
	if !strings.EqualFold(sum, seen.sum) {
		return "", fmt.Errorf("backup: %s does not hold what was sent: %w", target, odraz.ErrChecksum)
	}
	return st.ETag, nil
}

// safeName returns the base name of name without control characters, split
// into stem and extension. Empty, "." and ".." are ErrInvalidPath.
func safeName(name string) (stem, ext string, err error) {
	if i := strings.LastIndexAny(name, `/\`); i >= 0 {
		name = name[i+1:]
	}
	name = strings.ToValidUTF8(name, "")
	name = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return -1
		}
		return r
	}, name)
	name = strings.TrimSpace(name)
	if name == "" || name == "." || name == ".." {
		return "", "", fmt.Errorf("backup: %q is not a usable file name: %w", name, odraz.ErrInvalidPath)
	}
	ext = path.Ext(name)
	if ext == name || len(ext) > maxExt {
		ext = ""
	}
	return strings.TrimSuffix(name, ext), ext, nil
}

// numbered is stem+ext for n == 1 and "stem (n)ext" after, cut to maxName
// bytes by shortening the stem on a character boundary.
func numbered(stem, ext string, n int) string {
	suffix := ext
	if n > 1 {
		suffix = fmt.Sprintf(" (%d)%s", n, ext)
	}
	room := maxName - len(suffix)
	for len(stem) > room {
		_, size := utf8.DecodeLastRuneInString(stem)
		stem = stem[:len(stem)-size]
	}
	return stem + suffix
}
