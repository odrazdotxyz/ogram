// Package thumbs keeps thumbnails of server pictures on the phone, so a grid
// scrolled twice asks the server once. An entry is keyed by the file's path,
// ETag and the size asked for, so a changed file gets a new thumbnail; the
// cache is trimmed, least recently used first, to its size.
package thumbs

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/ogram/core/library"
)

// maxHeader bounds the content-type line of an entry.
const maxHeader = 64

// Cache is a folder of thumbnails, safe for concurrent use.
type Cache struct {
	dir string
	max int64
	mu  sync.Mutex // trimming
}

// Open uses dir (created if missing) for at most maxBytes of thumbnails.
func Open(dir string, maxBytes int64) (*Cache, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	return &Cache{dir: dir, max: maxBytes}, nil
}

func (c *Cache) file(path, etag string, edge int) string {
	sum := sha256.Sum256([]byte(fmt.Sprintf("%s\x00%s\x00%d", path, etag, edge)))
	return filepath.Join(c.dir, hex.EncodeToString(sum[:])+".thumb")
}

// Get returns the thumbnail of the server file at path (in its version etag):
// from the cache, or made by library.Thumbnail and kept. A damaged entry is a
// miss.
func (c *Cache) Get(ctx context.Context, fs files.FS, path, etag string, edge int) ([]byte, string, error) {
	f := c.file(path, etag, edge)
	if raw, err := os.ReadFile(f); err == nil {
		if ct, data, ok := parse(raw); ok {
			now := time.Now()
			_ = os.Chtimes(f, now, now) // most recently used
			return data, ct, nil
		}
	}
	data, ct, err := library.Thumbnail(ctx, fs, path, edge)
	if err != nil {
		return nil, "", err
	}
	if err := c.put(f, ct, data); err == nil {
		c.trim()
	}
	return data, ct, nil
}

func parse(raw []byte) (ct string, data []byte, ok bool) {
	i := bytes.IndexByte(raw, '\n')
	if i <= 0 || i > maxHeader {
		return "", nil, false
	}
	ct = string(raw[:i])
	if !strings.HasPrefix(ct, "image/") || len(raw) == i+1 {
		return "", nil, false
	}
	return ct, raw[i+1:], true
}

func (c *Cache) put(f, ct string, data []byte) error {
	if len(ct) >= maxHeader || strings.ContainsAny(ct, "\n") {
		return fmt.Errorf("thumbs: bad content type")
	}
	tmp, err := os.CreateTemp(c.dir, ".tmp-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if _, err := tmp.Write(append([]byte(ct+"\n"), data...)); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), f)
}

// trim removes the least recently used entries until the cache fits.
func (c *Cache) trim() {
	c.mu.Lock()
	defer c.mu.Unlock()
	entries, err := os.ReadDir(c.dir)
	if err != nil {
		return
	}
	type item struct {
		name string
		size int64
		used time.Time
	}
	var items []item
	var total int64
	for _, e := range entries {
		info, err := e.Info()
		if err != nil || !info.Mode().IsRegular() || !strings.HasSuffix(e.Name(), ".thumb") {
			continue
		}
		items = append(items, item{e.Name(), info.Size(), info.ModTime()})
		total += info.Size()
	}
	sort.Slice(items, func(i, j int) bool { return items[i].used.Before(items[j].used) })
	for _, it := range items {
		if total <= c.max {
			break
		}
		if os.Remove(filepath.Join(c.dir, it.name)) == nil {
			total -= it.size
		}
	}
}
