package mobile

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	archive "github.com/odrazdotxyz/archive-companion"
	"github.com/odrazdotxyz/archive-companion/fakefs"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/manifest"
	"github.com/odrazdotxyz/ogram/core/autosync"
	"github.com/odrazdotxyz/ogram/core/backup"
	"github.com/odrazdotxyz/ogram/core/connect"
	"github.com/odrazdotxyz/ogram/core/index"
	"github.com/odrazdotxyz/ogram/core/internal/testdav"
	"github.com/odrazdotxyz/ogram/core/library"
	"github.com/odrazdotxyz/ogram/core/photo"
	"github.com/odrazdotxyz/ogram/core/timeline"
	"github.com/odrazdotxyz/ogram/core/trash"
	"github.com/odrazdotxyz/ogram/core/vault"
)

var update = flag.Bool("update", false, "rewrite the golden JSON files")

// memSecrets is a SecretStore as the app implements it: a missing secret is nil, nil.
type memSecrets struct {
	mu    sync.Mutex
	m     map[string][]byte
	panic bool
}

func newSecrets() *memSecrets { return &memSecrets{m: map[string][]byte{}} }

func (s *memSecrets) Put(account, key string, value []byte) error {
	if s.panic {
		panic("keystore exploded")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.m[account+"/"+key] = append([]byte(nil), value...)
	return nil
}

func (s *memSecrets) Get(account, key string) ([]byte, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.m[account+"/"+key], nil
}

func (s *memSecrets) Delete(account string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	for k := range s.m {
		if strings.HasPrefix(k, account+"/") {
			delete(s.m, k)
		}
	}
	return nil
}

func newCore(t *testing.T, url string) (*Core, *fakefs.FS) {
	t.Helper()
	_, drive := testdav.New(url)
	c, err := New(t.TempDir(), t.TempDir(), newSecrets())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	vals, _ := json.Marshal(map[string]string{"url": url, "username": "alice", "password": "right"})
	if _, err := c.ConnectForm("connect", testdav.Name, "basic", string(vals)); err != nil {
		t.Fatal(err)
	}
	return c, drive
}

func codeOf(t *testing.T, err error) string {
	t.Helper()
	if err == nil {
		return ""
	}
	var e struct{ Code, Message string }
	if jerr := json.Unmarshal([]byte(err.Error()), &e); jerr != nil {
		t.Fatalf("error is not JSON: %q", err.Error())
	}
	return e.Code
}

func TestErrorCodes(t *testing.T) {
	cases := map[string]error{
		"cancelled":   fmt.Errorf("x: %w", context.Canceled),
		"auth":        fmt.Errorf("x: %w", odraz.ErrAuth),
		"proxy":       fmt.Errorf("x: %w", odraz.ErrBlockedByProxy),
		"offline":     &net.OpError{Op: "dial", Err: errors.New("unreachable")},
		"no_space":    &os.PathError{Op: "write", Err: syscall.ENOSPC},
		"not_found":   fmt.Errorf("x: %w", odraz.ErrNotFound),
		"exists":      fmt.Errorf("x: %w", odraz.ErrExists),
		"changed":     fmt.Errorf("x: %w", odraz.ErrChanged),
		"checksum":    fmt.Errorf("x: %w", odraz.ErrChecksum),
		"invalid":     fmt.Errorf("x: %w, %w", odraz.ErrInvalidPath, odraz.ErrPermission),
		"permission":  fmt.Errorf("x: %w", odraz.ErrPermission),
		"unsupported": fmt.Errorf("x: %w", odraz.ErrUnsupported),
		"manifest":    fmt.Errorf("x: %w", manifest.ErrUnreadable),
		"partial":     fmt.Errorf("x: %w", library.ErrPartial),
		"other":       errors.New("something else"),
	}
	c := &Core{}
	for want, err := range cases {
		if got := codeOf(t, c.wrap(err)); got != want {
			t.Errorf("%v: code %q, want %q", err, got, want)
		}
	}
	if (&Core{}).wrap(nil) != nil {
		t.Error("nil is not nil")
	}
	// archive's manifest error too
	if got := codeOf(t, c.wrap(archive.ErrManifest)); got != "manifest" {
		t.Errorf("archive.ErrManifest: %q", got)
	}
}

func TestErrorsNeverCarrySecrets(t *testing.T) {
	c, _ := newCore(t, "https://secrets.example")
	target := fakefs.New()
	target.Before = func(op, p string) error {
		return fmt.Errorf("403 for key KEYID1234 with secret SECRET-XYZ-987 at https://alice:hunter22@s3.example.org/b: %w", odraz.ErrAuth)
	}
	old := vault.OpenTarget
	vault.OpenTarget = func(context.Context, accounts.Account, accounts.SecretStore) (files.FS, error) { return target, nil }
	t.Cleanup(func() { vault.OpenTarget = old })
	err := c.ConnectS3("s3", "https://s3.example.org", "", "b", "", "KEYID1234", "SECRET-XYZ-987")
	if codeOf(t, err) != "auth" {
		t.Fatalf("err = %v", err)
	}
	msg := err.Error()
	for _, s := range []string{"KEYID1234", "SECRET-XYZ-987", "hunter22", "alice:"} {
		if strings.Contains(msg, s) {
			t.Errorf("error carries %q: %s", s, msg)
		}
	}
	if !strings.Contains(msg, "[secret]") {
		t.Errorf("nothing was replaced: %s", msg)
	}
	// A secret the store holds (the server's password) is replaced too.
	if m := c.wrap(errors.New("server said: bad password right?")).Error(); strings.Contains(m, "right") {
		t.Errorf("stored password in %s", m)
	}
}

func TestPanicBecomesAnError(t *testing.T) {
	testdav.New("https://panic.example")
	s := newSecrets()
	s.panic = true
	c, err := New(t.TempDir(), t.TempDir(), s)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	vals := `{"url": "https://panic.example", "username": "alice", "password": "right"}`
	if _, err := c.ConnectForm("p", testdav.Name, "basic", vals); codeOf(t, err) != "other" {
		t.Fatalf("err = %v", err)
	}
}

func slowDrive(d *fakefs.FS) {
	d.Before = func(op, p string) error {
		if op == "write" {
			time.Sleep(400 * time.Millisecond)
		}
		return nil
	}
}

func localAsset(t *testing.T, id string, data string) string {
	p := filepath.Join(t.TempDir(), id+".jpg")
	os.WriteFile(p, []byte(data), 0o600)
	raw, _ := json.Marshal(map[string]any{"id": id, "name": id + ".jpg", "path": p, "size": len(data),
		"taken": "2026-11-30T10:00:00Z", "kind": "image", "folder": "Camera"})
	return string(raw)
}

func TestCancel(t *testing.T) {
	c, drive := newCore(t, "https://cancel.example")
	slowDrive(drive)
	errc := make(chan error, 1)
	go func() { _, err := c.Backup("b1", localAsset(t, "a", "data"), nil); errc <- err }()
	time.Sleep(100 * time.Millisecond)
	c.Cancel("b1")
	if err := <-errc; codeOf(t, err) != "cancelled" {
		t.Fatalf("err = %v", err)
	}
	if fs := drive.Files(); len(fs) != 0 {
		t.Fatalf("left %v", fs)
	}
	// The op can be used again afterwards.
	drive.Before = nil
	if _, err := c.Backup("b1", localAsset(t, "a", "data"), nil); err != nil {
		t.Fatal(err)
	}
}

func TestSameOpTwice(t *testing.T) {
	c, drive := newCore(t, "https://twice.example")
	slowDrive(drive)
	done := make(chan struct{})
	go func() { c.Backup("same", localAsset(t, "a", "data"), nil); close(done) }()
	time.Sleep(100 * time.Millisecond)
	if _, err := c.Backup("same", localAsset(t, "b", "other"), nil); codeOf(t, err) != "exists" {
		t.Fatalf("err = %v", err)
	}
	<-done
}

func TestMissingSecretIsNil(t *testing.T) {
	c, _ := newCore(t, "https://missing.example")
	raw, err := c.Server()
	if err != nil || !strings.Contains(raw, `"url":"https://missing.example"`) {
		t.Fatalf("Server = %s %v", raw, err)
	}
	// Listing opens the account, which asks for secrets that are not there (a token): nil, nil works.
	if _, err := c.Timeline("t", "[]"); err != nil {
		t.Fatal(err)
	}
}

type progressRecorder struct {
	mu    sync.Mutex
	calls int
}

func (p *progressRecorder) Update(stage string, done, total int64) {
	p.mu.Lock()
	p.calls++
	p.mu.Unlock()
}

type goSource struct {
	dir string
}

func (g goSource) List() (string, error) {
	return `[{"id":"g1","name":"g1.jpg","size":4,"taken":"2026-11-30T10:00:00Z","kind":"image","folder":"Camera"}]`, nil
}

func (g goSource) Open(id string) (string, error) {
	p := filepath.Join(g.dir, id)
	if err := os.WriteFile(p, []byte("data"), 0o600); err != nil {
		return "", err
	}
	return fmt.Sprintf(`{"id":%q,"name":"g1.jpg","path":%q,"size":4,"taken":"2026-11-30T10:00:00Z","kind":"image","folder":"Camera"}`, id, p), nil
}

func (g goSource) Release(id string) { os.Remove(filepath.Join(g.dir, id)) }

func TestBackgroundSyncNeedsNoDart(t *testing.T) {
	c, drive := newCore(t, "https://background.example")
	if err := c.SetSettings(`{"enabled": true}`); err != nil {
		t.Fatal(err)
	}
	p := &progressRecorder{}
	raw, err := c.Sync("sync", goSource{t.TempDir()}, 60, p)
	if err != nil {
		t.Fatal(err)
	}
	var st struct {
		Uploaded int
		Stopped  string
	}
	json.Unmarshal([]byte(raw), &st)
	if st.Uploaded != 1 || st.Stopped != "" || p.calls == 0 {
		t.Fatalf("status = %s, progress calls %d", raw, p.calls)
	}
	if string(drive.Data("/Photos/ogram/2026/11/g1.jpg")) != "data" {
		t.Fatal("not on the server")
	}
	if saved, _ := c.SyncStatus(); saved != raw {
		t.Fatalf("saved %s, returned %s", saved, raw)
	}
}

func golden(t *testing.T, name string, got []byte) {
	t.Helper()
	p := filepath.Join("testdata", name)
	var pretty []byte
	var v any
	if err := json.Unmarshal(got, &v); err != nil {
		t.Fatalf("%s is not JSON: %s", name, got)
	}
	pretty, _ = json.MarshalIndent(v, "", "  ")
	pretty = append(pretty, '\n')
	if *update {
		os.WriteFile(p, pretty, 0o644)
	}
	want, err := os.ReadFile(p)
	if err != nil {
		t.Fatalf("%v (run with -update to create it)", err)
	}
	if string(want) != string(pretty) {
		t.Errorf("%s changed:\n%s\nwant:\n%s", name, pretty, want)
	}
}

func TestJSONShapes(t *testing.T) {
	t0 := time.Date(2026, 11, 30, 10, 0, 0, 0, time.UTC)
	a := photo.Asset{ID: "A", Name: "IMG_1.jpg", Folder: "Camera", Size: 10, Taken: t0, Kind: photo.Image}
	f := photo.File{Path: "/Pictures/IMG_1.jpg", Name: "IMG_1.jpg", Mime: "image/jpeg", ETag: "e1", Size: 10, ModTime: t0, Kind: photo.Image, Favorite: true}
	ar := photo.Archived{ID: "01J", Name: "old.jpg", OriginalPath: "/Pictures/old.jpg", SHA256: "ab", Size: 5, Taken: t0, Kind: photo.Image}
	es := []timeline.Entry{
		{State: timeline.Both, Phone: &a, Server: &f, Confirmed: true, SHA256: "ab"},
		{State: timeline.Archived, Archive: &ar, SHA256: "ab"},
	}
	golden(t, "timeline.json", mustJSON(t, encodeTimeline(es, true)))
	golden(t, "backup.json", mustJSON(t, encodeBackup(backup.Result{ServerPath: "/Photos/ogram/2026/11/IMG_1.jpg", SHA256: "ab", ETag: "e1", Size: 10, Renamed: true})))
	golden(t, "server.json", mustJSON(t, encodeServer(connect.Server{Adapter: "nextcloud", URL: "https://cloud.example.org", Method: "app-password", DriveID: "personal", OwnerID: "alice", Config: map[string]string{"username": "alice"}})))
	golden(t, "status.json", mustJSON(t, encodeStatus(index.Status{Started: t0, Ended: t0.Add(time.Minute), Uploaded: 2, Skipped: 1, Failed: 1, Left: 3, Stopped: "budget"})))
	golden(t, "settings.json", mustJSON(t, autosync.Defaults()))
	golden(t, "trash.json", mustJSON(t, encodeTrash([]trash.Item{{ID: "0123456789abcdef0123456789abcdef", Name: "IMG_1.jpg", Folder: "Camera", SHA256: "ab", Size: 10, Taken: t0, Deleted: t0.Add(time.Hour), Kind: photo.Image}})))
	restoredAt := t0.Add(time.Hour)
	recs := []archive.Record{{ID: "01J", SHA256: "ab", Size: 5, Mime: "image/jpeg", OriginalPath: "/Pictures/old.jpg", ModTime: t0, TakenAt: &t0, Width: 4, Height: 3, ArchivedAt: t0.Add(time.Hour),
		Restored: &archive.Restored{Path: "/Pictures/old.jpg", Size: 5, ModTime: restoredAt}}}
	golden(t, "folders.json", mustJSON(t, encodeFolders([]files.Entry{{Name: "Alps", Path: "/Photos/Alps", IsDir: true}, {Name: "Trips", Path: "/Photos/Trips", IsDir: true}})))
	golden(t, "archive.json", mustJSON(t, encodeArchive(recs, map[string]bool{"01J": true}, false, 0)))
}

func mustJSON(t *testing.T, v any) []byte {
	raw, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func TestPendingLoginScrubsOnlyItsSecrets(t *testing.T) {
	r := &redactor{}
	r.addBlob([]byte(`{"adapter":"opencloud","server":"https://cloud.example.org","clientId":"ogram",
		"session":{"provider":{"issuer":"https://idp.example.org"},"state":"STATE-abc-123","verifier":"VERIFIER-xyz-789"}}`))
	r.addBlob([]byte(`{"started":"2026-12-02T10:00:00Z","flow":{"login_url":"https://cloud.example.org/login","token":"POLLTOKEN-42","server_url":"https://cloud.example.org"}}`))
	msg := r.scrub("Get https://cloud.example.org/x (opencloud, ogram): state STATE-abc-123 verifier VERIFIER-xyz-789 token POLLTOKEN-42")
	for _, s := range []string{"STATE-abc-123", "VERIFIER-xyz-789", "POLLTOKEN-42"} {
		if strings.Contains(msg, s) {
			t.Errorf("%q kept: %s", s, msg)
		}
	}
	for _, s := range []string{"https://cloud.example.org/x", "opencloud", "ogram"} {
		if !strings.Contains(msg, s) {
			t.Errorf("%q scrubbed though it is no secret: %s", s, msg)
		}
	}
}

func TestBadAssetIsSkipped(t *testing.T) {
	c, _ := newCore(t, "https://badasset.example")
	raw, err := c.Timeline("t", `[{"id":"a","name":"a.jpg","size":1,"taken":"2026-11-30T10:00:00Z","kind":"image"},
		{"id":"b","name":"b.mp3","size":1,"taken":"2026-11-30T10:00:00Z","kind":"audio"},
		{"id":"","name":"c.jpg","size":1,"kind":"image"}]`)
	if err != nil {
		t.Fatal(err)
	}
	var tl timelineJSON
	json.Unmarshal([]byte(raw), &tl)
	if len(tl.Entries) != 1 || tl.Entries[0].Phone.ID != "a" {
		t.Fatalf("entries = %s", raw)
	}
}

func TestOneCorePerDataFolder(t *testing.T) {
	data, cache := t.TempDir(), t.TempDir()
	testdav.New("https://shared.example")
	first, err := New(data, cache, newSecrets())
	if err != nil {
		t.Fatal(err)
	}
	vals := `{"url": "https://shared.example", "username": "alice", "password": "right"}`
	if _, err := first.ConnectForm("c", testdav.Name, "basic", vals); err != nil {
		t.Fatal(err)
	}
	second, err := New(data, cache, newSecrets()) // the background worker, in the same process
	if err != nil {
		t.Fatalf("a second New in the same process: %v", err)
	}
	if err := first.Close(); err != nil {
		t.Fatal(err)
	}
	if raw, err := second.Server(); err != nil || !strings.Contains(raw, "shared.example") {
		t.Fatalf("the second core stopped working: %s %v", raw, err)
	}
	if err := second.Close(); err != nil {
		t.Fatal(err)
	}
	third, err := New(data, cache, newSecrets()) // all closed: opens again
	if err != nil {
		t.Fatal(err)
	}
	third.Close()
}

func TestCancelledSyncIsCancelled(t *testing.T) {
	c, drive := newCore(t, "https://cancelsync.example")
	slowDrive(drive)
	errc := make(chan error, 1)
	go func() { _, err := c.Sync("s", goSource{t.TempDir()}, 0, nil); errc <- err }()
	time.Sleep(100 * time.Millisecond)
	c.Cancel("s")
	if err := <-errc; codeOf(t, err) != "cancelled" {
		t.Fatalf("err = %v", err)
	}
}

func TestCloseWaitsForRunningCalls(t *testing.T) {
	c, drive := newCore(t, "https://close.example")
	slowDrive(drive)
	errc := make(chan error, 1)
	go func() { _, err := c.Backup("b", localAsset(t, "a", "data"), nil); errc <- err }()
	time.Sleep(100 * time.Millisecond)
	if err := c.Close(); err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-errc:
		if codeOf(t, err) != "cancelled" {
			t.Fatalf("the running call ended with %v", err)
		}
	default:
		t.Fatal("Close returned while a call was still running")
	}
}
