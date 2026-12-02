package backup

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/odrazdotxyz/archive-companion/fakefs"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/ogram/core/photo"
)

var (
	ctx   = context.Background()
	taken = time.Date(2026, 11, 30, 9, 0, 0, 0, time.UTC)
)

func local(t *testing.T, name string, data []byte) photo.Asset {
	t.Helper()
	p := filepath.Join(t.TempDir(), "asset")
	if err := os.WriteFile(p, data, 0o600); err != nil {
		t.Fatal(err)
	}
	return photo.Asset{ID: "A", Name: name, Path: p, Size: int64(len(data)), Taken: taken, Kind: photo.Image}
}

func sum(b []byte) string { s := sha256.Sum256(b); return hex.EncodeToString(s[:]) }

func TestDestination(t *testing.T) {
	for _, c := range []struct {
		base string
		when time.Time
		want string
	}{
		{DefaultBase, time.Date(2026, 11, 30, 23, 0, 0, 0, time.UTC), "/Photos/ogram/2026/11"},
		{DefaultBase, time.Date(2026, 12, 1, 0, 30, 0, 0, time.FixedZone("x", 3600)), "/Photos/ogram/2026/11"},
		{DefaultBase, time.Time{}, "/Photos/ogram/undated"},
		{"/Backup/", time.Date(2026, 1, 2, 0, 0, 0, 0, time.UTC), "/Backup/2026/01"},
	} {
		if got := Destination(c.base, c.when); got != c.want {
			t.Errorf("Destination(%q, %v) = %q, want %q", c.base, c.when, got, c.want)
		}
	}
}

func TestUploadNew(t *testing.T) {
	d := fakefs.New()
	data := bytes.Repeat([]byte("pixel"), 100000)
	a := local(t, "IMG_1.jpg", data)
	var calls [][2]int64
	res, err := Upload(ctx, d, DefaultBase, a, func(done, total int64) { calls = append(calls, [2]int64{done, total}) })
	if err != nil {
		t.Fatal(err)
	}
	st, _ := d.Stat(ctx, "/Photos/ogram/2026/11/IMG_1.jpg")
	want := Result{ServerPath: "/Photos/ogram/2026/11/IMG_1.jpg", SHA256: sum(data), ETag: st.ETag, Size: int64(len(data))}
	if res != want {
		t.Fatalf("Result = %+v, want %+v", res, want)
	}
	if !bytes.Equal(d.Data(want.ServerPath), data) {
		t.Fatal("server bytes differ")
	}
	if len(calls) == 0 {
		t.Fatal("no progress")
	}
	for i, c := range calls {
		if c[1] != int64(len(data)) || (i > 0 && c[0] < calls[i-1][0]) {
			t.Fatalf("progress %d = %v after %v", i, c, calls[max(i-1, 0)])
		}
	}
	if last := calls[len(calls)-1]; last[0] != last[1] {
		t.Fatalf("progress ends at %v", last)
	}
}

func TestSameNameSameContentIsSkipped(t *testing.T) {
	d := fakefs.New()
	d.Put("/Photos/ogram/2026/11/IMG_1.jpg", []byte("same"))
	res, err := Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("same")), nil)
	if err != nil || !res.Skipped || res.Renamed || res.ServerPath != "/Photos/ogram/2026/11/IMG_1.jpg" || res.SHA256 != sum([]byte("same")) {
		t.Fatalf("Result = %+v, %v", res, err)
	}
	for _, l := range d.Log() {
		if strings.HasPrefix(l, "write ") {
			t.Fatalf("something was written: %v", d.Log())
		}
	}
}

func TestSameNameOtherContentIsRenamed(t *testing.T) {
	d := fakefs.New()
	dir := "/Photos/ogram/2026/11/"
	d.Put(dir+"IMG_1.jpg", []byte("theirs"))
	res, err := Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("mine")), nil)
	if err != nil || res.Skipped || !res.Renamed || res.ServerPath != dir+"IMG_1 (2).jpg" {
		t.Fatalf("Result = %+v, %v", res, err)
	}
	if string(d.Data(dir+"IMG_1.jpg")) != "theirs" || string(d.Data(dir+"IMG_1 (2).jpg")) != "mine" {
		t.Fatal("files are not as expected")
	}
	res, err = Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("third")), nil)
	if err != nil || res.ServerPath != dir+"IMG_1 (3).jpg" {
		t.Fatalf("third = %+v, %v", res, err)
	}
	// The second one again is recognised under its numbered name.
	res, err = Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("mine")), nil)
	if err != nil || !res.Skipped || res.ServerPath != dir+"IMG_1 (2).jpg" {
		t.Fatalf("again = %+v, %v", res, err)
	}
}

func TestNoFreeNameIsErrExists(t *testing.T) {
	d := fakefs.New()
	dir := "/Photos/ogram/2026/11/"
	d.Put(dir+"a.jpg", []byte("x"))
	for n := 2; n <= 99; n++ {
		d.Put(fmt.Sprintf("%sa (%d).jpg", dir, n), []byte("x"))
	}
	if _, err := Upload(ctx, d, DefaultBase, local(t, "a.jpg", []byte("mine")), nil); !errors.Is(err, odraz.ErrExists) {
		t.Fatalf("err = %v", err)
	}
}

// raceFS lets another device take the name just before our write.
type raceFS struct {
	*fakefs.FS
	theirs []byte
	done   bool
}

func (r *raceFS) Write(ctx context.Context, p string, rd io.Reader, o files.WriteOptions) error {
	if !r.done {
		r.done = true
		r.FS.Put(p, r.theirs)
		return fmt.Errorf("race: %w", odraz.ErrExists)
	}
	return r.FS.Write(ctx, p, rd, o)
}

func TestRaceBetweenTwoDevices(t *testing.T) {
	d := &raceFS{FS: fakefs.New(), theirs: []byte("other device")}
	res, err := Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("mine")), nil)
	dir := "/Photos/ogram/2026/11/"
	if err != nil || res.ServerPath != dir+"IMG_1 (2).jpg" || !res.Renamed {
		t.Fatalf("Result = %+v, %v", res, err)
	}
	if string(d.Data(dir+"IMG_1.jpg")) != "other device" || string(d.Data(dir+"IMG_1 (2).jpg")) != "mine" {
		t.Fatal("a file was damaged")
	}
	d = &raceFS{FS: fakefs.New(), theirs: []byte("same")}
	res, err = Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("same")), nil)
	if err != nil || !res.Skipped || res.ServerPath != dir+"IMG_1.jpg" {
		t.Fatalf("same content: %+v, %v", res, err)
	}
}

func TestUnsafeNames(t *testing.T) {
	dir := "/Photos/ogram/2026/11/"
	long := strings.Repeat("é", 150) + ".jpg" // 304 bytes
	for _, c := range []struct{ name, want string }{
		{"../x.jpg", dir + "x.jpg"},
		{"a/b.jpg", dir + "b.jpg"},
		{`c:\d\e.jpg`, dir + "e.jpg"},
		{"bad\x00\x07name\n.jpg", dir + "badname.jpg"},
		{long, dir + strings.Repeat("é", 98) + ".jpg"},
	} {
		d := fakefs.New()
		res, err := Upload(ctx, d, DefaultBase, local(t, c.name, []byte("x")), nil)
		if err != nil || res.ServerPath != c.want {
			t.Errorf("%q: %+v, %v; want %q", c.name, res, err, c.want)
		}
	}
	for _, name := range []string{"", ".", "..", "a/..", "\x00", "dir/"} {
		d := fakefs.New()
		if _, err := Upload(ctx, d, DefaultBase, local(t, name, []byte("x")), nil); !errors.Is(err, odraz.ErrInvalidPath) {
			t.Errorf("%q: err = %v", name, err)
		}
		if len(d.Files()) != 0 {
			t.Errorf("%q: wrote %v", name, d.Files())
		}
	}
}

func TestLongNameNumberedStaysShort(t *testing.T) {
	d := fakefs.New()
	name := strings.Repeat("a", 300) + ".jpg"
	first, err := Upload(ctx, d, DefaultBase, local(t, name, []byte("1")), nil)
	if err != nil {
		t.Fatal(err)
	}
	second, err := Upload(ctx, d, DefaultBase, local(t, name, []byte("2")), nil)
	if err != nil {
		t.Fatal(err)
	}
	_, n1 := files.Split(first.ServerPath)
	_, n2 := files.Split(second.ServerPath)
	if len(n1) != 200 || len(n2) > 200 || !strings.HasSuffix(n2, " (2).jpg") {
		t.Fatalf("names %d %q, %d %q", len(n1), n1, len(n2), n2)
	}
}

func TestBaseInsideTheReservedFolderIsRefused(t *testing.T) {
	d := fakefs.New()
	for _, base := range []string{"/.odraz/x", "/../x"} {
		if _, err := Upload(ctx, d, base, local(t, "a.jpg", []byte("x")), nil); !errors.Is(err, odraz.ErrInvalidPath) {
			t.Errorf("%q: err = %v", base, err)
		}
	}
	if len(d.Files()) != 0 {
		t.Fatalf("wrote %v", d.Files())
	}
}

func TestFileChangesWhileUploading(t *testing.T) {
	for _, change := range []struct {
		name string
		do   func(path string) error
	}{
		{"truncated", func(p string) error { return os.Truncate(p, 3) }},
		{"same size, other bytes", func(p string) error { return os.WriteFile(p, bytes.Repeat([]byte("Y"), 1000), 0o600) }},
	} {
		t.Run(change.name, func(t *testing.T) {
			d := fakefs.New()
			a := local(t, "IMG_1.jpg", bytes.Repeat([]byte("X"), 1000))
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
				t.Fatalf("left %v on the server", d.Files())
			}
		})
	}
}

// hasherFS is a drive that reports a stored checksum of what it holds.
type hasherFS struct{ *fakefs.FS }

func (h hasherFS) SHA256(ctx context.Context, p string) (string, error) {
	if !h.FS.Has(p) {
		return "", odraz.ErrNotFound
	}
	return sum(h.FS.Data(p)), nil
}

func TestVerificationFailureIsReportedNotDeleted(t *testing.T) {
	f := fakefs.New()
	f.DamageWrites = "IMG_1"
	d := hasherFS{f}
	if _, err := Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("content")), nil); !errors.Is(err, odraz.ErrChecksum) {
		t.Fatalf("err = %v", err)
	}
	// The file at the name may be another device's (a server whose no-overwrite
	// check is not atomic): it is never deleted.
	if !f.Has("/Photos/ogram/2026/11/IMG_1.jpg") {
		t.Fatal("a file Upload cannot prove is its own was deleted")
	}
}

// lateRaceFS lets another device's write land right after ours, as on a
// server that checks If-None-Match before the body and commits by rename.
type lateRaceFS struct {
	*fakefs.FS
	theirs []byte
}

func (l lateRaceFS) Write(ctx context.Context, p string, r io.Reader, o files.WriteOptions) error {
	if err := l.FS.Write(ctx, p, r, o); err != nil {
		return err
	}
	l.FS.Put(p, l.theirs)
	return nil
}

func TestOtherDevicesLateWriteIsKept(t *testing.T) {
	d := lateRaceFS{FS: fakefs.New(), theirs: []byte("the other device's picture")}
	if _, err := Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("mine")), nil); !errors.Is(err, odraz.ErrChecksum) {
		t.Fatalf("err = %v", err)
	}
	if got := string(d.Data("/Photos/ogram/2026/11/IMG_1.jpg")); got != "the other device's picture" {
		t.Fatalf("the other device's file is now %q", got)
	}
}

func TestVerifyStatErrorDeletesNothing(t *testing.T) {
	f := fakefs.New()
	stats := 0
	f.Before = func(op, p string) error {
		if op == "stat" && p == "/Photos/ogram/2026/11/IMG_1.jpg" {
			stats++
			if stats == 2 { // the read-back
				return errors.New("network blip")
			}
		}
		return nil
	}
	if _, err := Upload(ctx, f, DefaultBase, local(t, "IMG_1.jpg", []byte("x")), nil); err == nil {
		t.Fatal("no error")
	}
	if !f.Has("/Photos/ogram/2026/11/IMG_1.jpg") {
		t.Fatal("a good upload was deleted after a read-back error")
	}
}

func TestResultCarriesTheServerETag(t *testing.T) {
	d := fakefs.New()
	res, err := Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("x")), nil)
	if err != nil {
		t.Fatal(err)
	}
	st, _ := d.Stat(ctx, res.ServerPath)
	if res.ETag == "" || res.ETag != st.ETag {
		t.Fatalf("ETag %q, server %q", res.ETag, st.ETag)
	}
	again, err := Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("x")), nil)
	if err != nil || !again.Skipped || again.ETag != st.ETag {
		t.Fatalf("skipped: %+v %v", again, err)
	}
}

// shortFS stores fewer bytes than it was given, without saying so.
type shortFS struct{ *fakefs.FS }

func (s shortFS) Write(ctx context.Context, p string, r io.Reader, o files.WriteOptions) error {
	data, err := io.ReadAll(r)
	if err != nil {
		return err
	}
	s.FS.Put(p, data[:len(data)/2])
	return nil
}

func TestShortWriteIsReported(t *testing.T) {
	d := shortFS{fakefs.New()}
	if _, err := Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("0123456789")), nil); !errors.Is(err, odraz.ErrChecksum) {
		t.Fatalf("err = %v", err)
	}
}

func TestCancelledContextLeavesNothing(t *testing.T) {
	d := fakefs.New()
	c, cancel := context.WithCancel(ctx)
	cancel()
	if _, err := Upload(c, d, DefaultBase, local(t, "IMG_1.jpg", []byte("x")), nil); !errors.Is(err, context.Canceled) {
		t.Fatalf("err = %v", err)
	}
	if len(d.Files()) != 0 {
		t.Fatalf("wrote %v", d.Files())
	}
}

// ghostFS refuses one name as taken although Stat does not see it (a server
// that folds letter case, say).
type ghostFS struct {
	*fakefs.FS
	ghost string
}

func (g ghostFS) Write(ctx context.Context, p string, r io.Reader, o files.WriteOptions) error {
	if p == g.ghost {
		return odraz.ErrExists
	}
	return g.FS.Write(ctx, p, r, o)
}

func TestNameTakenButNotVisibleMovesOn(t *testing.T) {
	d := ghostFS{FS: fakefs.New(), ghost: "/Photos/ogram/2026/11/IMG_1.jpg"}
	done := make(chan struct{})
	var res Result
	var err error
	go func() { res, err = Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("x")), nil); close(done) }()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("Upload loops")
	}
	if err != nil || res.ServerPath != "/Photos/ogram/2026/11/IMG_1 (2).jpg" {
		t.Fatalf("Result = %+v, %v", res, err)
	}
}

// partialRaceFS reads part of the body before it finds the name taken, as a
// server answering 412 mid-upload.
type partialRaceFS struct {
	*fakefs.FS
	done bool
}

func (p *partialRaceFS) Write(ctx context.Context, path string, r io.Reader, o files.WriteOptions) error {
	if !p.done {
		p.done = true
		io.CopyN(io.Discard, r, o.Size/2)
		p.FS.Put(path, []byte("theirs"))
		return odraz.ErrExists
	}
	return p.FS.Write(ctx, path, r, o)
}

func TestProgressNeverGoesBackAfterARetry(t *testing.T) {
	d := &partialRaceFS{FS: fakefs.New()}
	data := bytes.Repeat([]byte("z"), 200000)
	var last int64
	back := false
	res, err := Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", data), func(done, total int64) {
		if done < last {
			back = true
		}
		last = done
	})
	if err != nil || !res.Renamed {
		t.Fatalf("%+v %v", res, err)
	}
	if back || last != int64(len(data)) {
		t.Fatalf("progress went back: %v, ended at %d", back, last)
	}
}

func TestSameContentUnderALaterNumberIsFound(t *testing.T) {
	d := fakefs.New()
	dir := "/Photos/ogram/2026/11/"
	d.Put(dir+"IMG_1.jpg", []byte("theirs"))
	d.Put(dir+"IMG_1 (3).jpg", []byte("mine")) // "(2)" was deleted since
	res, err := Upload(ctx, d, DefaultBase, local(t, "IMG_1.jpg", []byte("mine")), nil)
	if err != nil || !res.Skipped || res.ServerPath != dir+"IMG_1 (3).jpg" {
		t.Fatalf("%+v %v", res, err)
	}
	if d.Has(dir + "IMG_1 (2).jpg") {
		t.Fatal("a duplicate was uploaded")
	}
}
