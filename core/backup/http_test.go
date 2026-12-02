package backup

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"

	"github.com/odrazdotxyz/archive-companion/fakefs"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
)

// httpFS sends Write as an HTTP/1.1 PUT with a Content-Length, as a WebDAV
// backend does; the server stores the body only when all of it arrived.
type httpFS struct {
	*fakefs.FS
	url string
}

func newHTTPFS(t *testing.T) *httpFS {
	h := &httpFS{FS: fakefs.New()}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		data, err := io.ReadAll(r.Body)
		if err != nil || int64(len(data)) != r.ContentLength {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		h.FS.Put(r.URL.Path, data)
		w.WriteHeader(http.StatusCreated)
	}))
	t.Cleanup(srv.Close)
	h.url = srv.URL
	return h
}

func (h *httpFS) Write(ctx context.Context, p string, r io.Reader, o files.WriteOptions) error {
	if h.FS.Has(p) {
		return odraz.ErrExists
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPut, h.url+p, r)
	if err != nil {
		return err
	}
	req.ContentLength = o.Size
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusCreated {
		return fmt.Errorf("status %d", resp.StatusCode)
	}
	return nil
}

func TestChangedFileOverHTTPLeavesNothing(t *testing.T) {
	for _, change := range []struct {
		name string
		do   func(p string) error
	}{
		{"same size, other bytes", func(p string) error {
			// rewrite in place, keeping the size (and possibly the mtime granularity)
			return os.WriteFile(p, bytes.Repeat([]byte("Y"), 1<<20), 0o600)
		}},
		{"grew", func(p string) error {
			f, err := os.OpenFile(p, os.O_APPEND|os.O_WRONLY, 0)
			if err != nil {
				return err
			}
			defer f.Close()
			_, err = f.Write([]byte("more"))
			return err
		}},
	} {
		t.Run(change.name, func(t *testing.T) {
			d := newHTTPFS(t)
			a := local(t, "IMG_1.jpg", bytes.Repeat([]byte("X"), 1<<20))
			afterHash = func() {
				if err := change.do(a.Path); err != nil {
					t.Error(err)
				}
			}
			t.Cleanup(func() { afterHash = nil })
			if _, err := Upload(ctx, d, DefaultBase, a, nil); !errors.Is(err, odraz.ErrChanged) {
				t.Fatalf("err = %v", err)
			}
			if len(d.Files()) != 0 {
				t.Fatalf("the server stored %v", d.Files())
			}
		})
	}
}
