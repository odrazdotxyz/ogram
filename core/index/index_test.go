package index

import (
	"crypto/rand"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"go.etcd.io/bbolt"
)

func open(t *testing.T, path string) *Index {
	t.Helper()
	ix, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ix.Close() })
	return ix
}

func pair(asset, path string) Pair {
	return Pair{AssetID: asset, ServerPath: path, SHA256: "ab", ETag: "e1", Size: 3, SyncedAt: time.Unix(100, 0).UTC()}
}

func TestRoundTrip(t *testing.T) {
	ix := open(t, filepath.Join(t.TempDir(), "i.db"))
	p := pair("A", "/x.jpg")
	if err := ix.Put(p); err != nil {
		t.Fatal(err)
	}
	if got, ok, err := ix.ByAsset("A"); err != nil || !ok || got != p {
		t.Fatalf("ByAsset = %+v %v %v", got, ok, err)
	}
	if got, ok, err := ix.ByServerPath("/x.jpg"); err != nil || !ok || got != p {
		t.Fatalf("ByServerPath = %+v %v %v", got, ok, err)
	}
	if all, err := ix.All(); err != nil || len(all) != 1 || all[0] != p {
		t.Fatalf("All = %+v %v", all, err)
	}
	if err := ix.Delete("A"); err != nil {
		t.Fatal(err)
	}
	if _, ok, _ := ix.ByAsset("A"); ok {
		t.Fatal("still there by asset")
	}
	if _, ok, _ := ix.ByServerPath("/x.jpg"); ok {
		t.Fatal("still there by path")
	}
}

func TestPutReplacesBothKeys(t *testing.T) {
	ix := open(t, filepath.Join(t.TempDir(), "i.db"))
	must(t, ix.Put(pair("A", "/x")))
	must(t, ix.Put(pair("A", "/y")))
	if _, ok, _ := ix.ByServerPath("/x"); ok {
		t.Fatal("/x still paired")
	}
	must(t, ix.Put(pair("B", "/y")))
	if _, ok, _ := ix.ByAsset("A"); ok {
		t.Fatal("A still paired: a server file belongs to one asset")
	}
	if p, ok, _ := ix.ByServerPath("/y"); !ok || p.AssetID != "B" {
		t.Fatalf("/y = %+v %v", p, ok)
	}
	if all, _ := ix.All(); len(all) != 1 {
		t.Fatalf("All = %+v", all)
	}
}

func TestAllIsSortedByAsset(t *testing.T) {
	ix := open(t, filepath.Join(t.TempDir(), "i.db"))
	for _, a := range []string{"c", "a", "b"} {
		must(t, ix.Put(pair(a, "/"+a)))
	}
	all, err := ix.All()
	must(t, err)
	if len(all) != 3 || all[0].AssetID != "a" || all[1].AssetID != "b" || all[2].AssetID != "c" {
		t.Fatalf("All = %+v", all)
	}
}

func TestSurvivesReopen(t *testing.T) {
	path := filepath.Join(t.TempDir(), "i.db")
	ix, err := Open(path)
	must(t, err)
	must(t, ix.Put(pair("A", "/x")))
	must(t, ix.Close())
	ix = open(t, path)
	if p, ok, err := ix.ByAsset("A"); err != nil || !ok || p != pair("A", "/x") {
		t.Fatalf("after reopen: %+v %v %v", p, ok, err)
	}
}

func TestDamagedOrNewerFileStartsEmpty(t *testing.T) {
	t.Run("random bytes", func(t *testing.T) {
		path := filepath.Join(t.TempDir(), "i.db")
		junk := make([]byte, 64<<10)
		rand.Read(junk)
		must(t, os.WriteFile(path, junk, 0o600))
		checkEmptyAndUsable(t, path)
	})
	t.Run("short file", func(t *testing.T) {
		path := filepath.Join(t.TempDir(), "i.db")
		must(t, os.WriteFile(path, []byte("not a db"), 0o600))
		checkEmptyAndUsable(t, path)
	})
	t.Run("newer schema", func(t *testing.T) {
		path := filepath.Join(t.TempDir(), "i.db")
		db, err := bbolt.Open(path, 0o600, nil)
		must(t, err)
		must(t, db.Update(func(tx *bbolt.Tx) error {
			b, err := tx.CreateBucketIfNotExists([]byte("meta"))
			if err != nil {
				return err
			}
			if err := b.Put([]byte("schema"), []byte("99")); err != nil {
				return err
			}
			a, err := tx.CreateBucketIfNotExists([]byte("assets"))
			if err != nil {
				return err
			}
			return a.Put([]byte("A"), []byte(`{"AssetID":"A","ServerPath":"/x"}`))
		}))
		must(t, db.Close())
		checkEmptyAndUsable(t, path)
	})
}

func checkEmptyAndUsable(t *testing.T, path string) {
	t.Helper()
	ix := open(t, path)
	all, err := ix.All()
	if err != nil || len(all) != 0 {
		t.Fatalf("All = %+v %v, want empty", all, err)
	}
	must(t, ix.Put(pair("A", "/x")))
	if _, ok, _ := ix.ByAsset("A"); !ok {
		t.Fatal("not usable after starting empty")
	}
}

func TestLockedFileFailsFast(t *testing.T) {
	path := filepath.Join(t.TempDir(), "i.db")
	first := open(t, path)
	must(t, first.Put(pair("A", "/x")))
	start := time.Now()
	second, err := Open(path)
	if err == nil {
		second.Close()
		t.Fatal("second Open of a locked file succeeded")
	}
	if d := time.Since(start); d > 5*time.Second {
		t.Fatalf("took %v", d)
	}
	// A locked file is not damaged: the first one's data is still there.
	if _, ok, _ := first.ByAsset("A"); !ok {
		t.Fatal("the locked index lost its data")
	}
	if _, err := os.Stat(path + ".bad"); err == nil {
		t.Fatal("a locked file was set aside as damaged")
	}
}

func TestConcurrentPuts(t *testing.T) {
	ix := open(t, filepath.Join(t.TempDir(), "i.db"))
	var wg sync.WaitGroup
	for g := range 20 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := range 50 {
				id := fmt.Sprintf("%02d-%02d", g, i)
				if err := ix.Put(pair(id, "/"+id)); err != nil {
					t.Error(err)
				}
			}
		}()
	}
	wg.Wait()
	all, err := ix.All()
	must(t, err)
	if len(all) != 1000 {
		t.Fatalf("%d pairs, want 1000", len(all))
	}
}

func must(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

func TestDamagedDataPageStartsEmpty(t *testing.T) {
	path := filepath.Join(t.TempDir(), "i.db")
	ix, err := Open(path)
	must(t, err)
	for i := range 3000 {
		id := fmt.Sprintf("asset-%05d", i)
		must(t, ix.Put(pair(id, "/Photos/some/longer/folder/"+id+".jpg")))
	}
	must(t, ix.Close())
	f, err := os.OpenFile(path, os.O_RDWR, 0)
	must(t, err)
	st, err := f.Stat()
	must(t, err)
	junk := make([]byte, 8<<10)
	for i := range junk {
		junk[i] = 0xA5
	}
	_, err = f.WriteAt(junk, st.Size()/2)
	must(t, err)
	must(t, f.Close())

	defer func() {
		if r := recover(); r != nil {
			t.Fatalf("panic: %v", r)
		}
	}()
	ix = open(t, path)
	all, err := ix.All()
	if err != nil || len(all) != 0 {
		t.Fatalf("All = %d pairs, %v; want a fresh, empty index", len(all), err)
	}
	must(t, ix.Put(pair("A", "/x")))
}

func TestReset(t *testing.T) {
	ix := open(t, filepath.Join(t.TempDir(), "i.db"))
	must(t, ix.Put(pair("A", "/x")))
	must(t, ix.Put(pair("B", "/y")))
	must(t, ix.Reset())
	if all, _ := ix.All(); len(all) != 0 {
		t.Fatalf("All = %+v", all)
	}
	if _, ok, _ := ix.ByServerPath("/x"); ok {
		t.Fatal("path kept")
	}
	must(t, ix.Put(pair("A", "/x")))
}

func TestBackoffSchedule(t *testing.T) {
	ix := open(t, filepath.Join(t.TempDir(), "i.db"))
	now := time.Date(2026, 12, 1, 12, 0, 0, 0, time.UTC)
	want := []time.Duration{time.Minute, 5 * time.Minute, 30 * time.Minute, 2 * time.Hour, 12 * time.Hour, 24 * time.Hour, 24 * time.Hour}
	for i, d := range want {
		f, err := ix.Fail("A", "offline", now)
		must(t, err)
		if f.Count != i+1 || !f.Next.Equal(now.Add(d)) || f.Code != "offline" {
			t.Fatalf("failure %d = %+v, want next in %v", i+1, f, d)
		}
	}
	must(t, ix.ClearFailure("A"))
	if fs, _ := ix.Failures(); len(fs) != 0 {
		t.Fatalf("Failures = %+v", fs)
	}
}

func TestFailuresSurviveReopen(t *testing.T) {
	path := filepath.Join(t.TempDir(), "i.db")
	ix, err := Open(path)
	must(t, err)
	_, err = ix.Fail("A", "checksum", time.Unix(1000, 0).UTC())
	must(t, err)
	must(t, ix.Close())
	ix = open(t, path)
	fs, err := ix.Failures()
	if err != nil || len(fs) != 1 || fs[0].AssetID != "A" || fs[0].Count != 1 {
		t.Fatalf("Failures = %+v %v", fs, err)
	}
}

func TestStatusRoundTrip(t *testing.T) {
	ix := open(t, filepath.Join(t.TempDir(), "i.db"))
	if s, err := ix.Status(); err != nil || s != (Status{}) {
		t.Fatalf("empty status = %+v %v", s, err)
	}
	s := Status{Started: time.Unix(10, 0).UTC(), Ended: time.Unix(20, 0).UTC(), Uploaded: 3, Skipped: 1, Failed: 2, Left: 4, Stopped: "budget"}
	must(t, ix.SetStatus(s))
	if got, err := ix.Status(); err != nil || got != s {
		t.Fatalf("Status = %+v %v", got, err)
	}
}

func TestResetClearsSyncRecords(t *testing.T) {
	ix := open(t, filepath.Join(t.TempDir(), "i.db"))
	_, err := ix.Fail("A", "x", time.Now())
	must(t, err)
	must(t, ix.SetStatus(Status{Uploaded: 1}))
	must(t, ix.Reset())
	if fs, _ := ix.Failures(); len(fs) != 0 {
		t.Fatal("failures kept")
	}
	if s, _ := ix.Status(); s != (Status{}) {
		t.Fatal("status kept")
	}
}

func TestPutAtRefusesAnOlderGeneration(t *testing.T) {
	ix := open(t, filepath.Join(t.TempDir(), "i.db"))
	gen, err := ix.Generation()
	must(t, err)
	must(t, ix.PutAt(gen, pair("A", "/a")))
	must(t, ix.Reset()) // the server was removed meanwhile
	if err := ix.PutAt(gen, pair("B", "/b")); !errors.Is(err, odraz.ErrChanged) {
		t.Fatalf("err = %v", err)
	}
	if all, _ := ix.All(); len(all) != 0 {
		t.Fatalf("a pair of the old server was stored: %+v", all)
	}
	gen2, _ := ix.Generation()
	if gen2 == gen {
		t.Fatal("Reset did not change the generation")
	}
	must(t, ix.PutAt(gen2, pair("B", "/b")))
}

func TestDeclined(t *testing.T) {
	ix := open(t, filepath.Join(t.TempDir(), "i.db"))
	if d, _ := ix.Declined("A"); d {
		t.Fatal("declined from the start")
	}
	must(t, ix.Decline("A"))
	if d, _ := ix.Declined("A"); !d {
		t.Fatal("not declined")
	}
	must(t, ix.Put(pair("A", "/a"))) // a manual backup clears it
	if d, _ := ix.Declined("A"); d {
		t.Fatal("still declined after a pair was stored")
	}
	must(t, ix.Decline("B"))
	must(t, ix.Reset())
	if d, _ := ix.Declined("B"); d {
		t.Fatal("Reset kept a declined record")
	}
}
