//go:build integration

package mobile

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"

	archive "github.com/odrazdotxyz/archive-companion"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/manifest"
)

// TestEndToEnd drives the bridge against the throwaway servers of
// archive-companion/testenv (eval "$(testenv/seed.sh)").
func TestEndToEnd(t *testing.T) {
	s3 := need(t, "ODRAZ_TEST_S3_ENDPOINT", "ODRAZ_TEST_S3_BUCKET", "ODRAZ_TEST_S3_KEY", "ODRAZ_TEST_S3_SECRET")
	t.Run("nextcloud", func(t *testing.T) {
		v := need(t, "ODRAZ_TEST_NEXTCLOUD_URL", "ODRAZ_TEST_NEXTCLOUD_USER", "ODRAZ_TEST_NEXTCLOUD_PASSWORD")
		endToEnd(t, "nextcloud", "app-password", map[string]string{"url": v[0], "username": v[1], "password": v[2]}, s3)
	})
	t.Run("opencloud", func(t *testing.T) {
		v := need(t, "ODRAZ_TEST_OPENCLOUD_URL", "ODRAZ_TEST_OPENCLOUD_USER", "ODRAZ_TEST_OPENCLOUD_TOKEN")
		endToEnd(t, "opencloud", "app-token", map[string]string{"url": v[0], "username": v[1], "password": v[2],
			accounts.ConfigInsecure: "true"}, s3)
	})
}

func need(t *testing.T, names ...string) []string {
	var out []string
	for _, n := range names {
		v := os.Getenv(n)
		if v == "" {
			t.Skipf("%s is not set (eval \"$(../archive-companion/testenv/seed.sh)\")", n)
		}
		out = append(out, v)
	}
	return out
}

func randomName() string {
	var b [6]byte
	rand.Read(b[:])
	return "ogram-e2e-" + hex.EncodeToString(b[:])
}

func picture(t *testing.T, id string, shade uint8) string {
	img := image.NewRGBA(image.Rect(0, 0, 64, 48))
	for x := range 64 {
		for y := range 48 {
			img.Set(x, y, color.RGBA{R: shade, G: uint8(x), B: uint8(y), A: 255})
		}
	}
	var buf bytes.Buffer
	png.Encode(&buf, img)
	p := filepath.Join(t.TempDir(), id+".png")
	if err := os.WriteFile(p, buf.Bytes(), 0o600); err != nil {
		t.Fatal(err)
	}
	raw, _ := json.Marshal(assetJSON{ID: id, Name: id + ".png", Path: p, Folder: "Camera", Size: int64(buf.Len()),
		Taken: "2026-11-30T10:00:00Z", Kind: "image"})
	return string(raw)
}

func entryOf(t *testing.T, raw, id, path string) entryJSON {
	t.Helper()
	var tl timelineJSON
	if err := json.Unmarshal([]byte(raw), &tl); err != nil {
		t.Fatal(err)
	}
	for _, e := range tl.Entries {
		if (id != "" && e.Phone != nil && e.Phone.ID == id) || (path != "" && e.Server != nil && e.Server.Path == path) {
			return e
		}
	}
	t.Fatalf("no entry for %q %q in %s", id, path, raw)
	return entryJSON{}
}

// openDirect opens an account with the SDK alone, for cleaning up.
func openDirect(t *testing.T, adapter, method string, values map[string]string, pick func(files.Drive) bool) files.FS {
	ctx := context.Background()
	store := accounts.NewMemoryStore()
	acc, err := accounts.Configure(ctx, store, accounts.Account{ID: "cleanup", Adapter: adapter}, method, values)
	if err != nil {
		t.Fatal(err)
	}
	h, err := accounts.Open(ctx, acc, store)
	if err != nil {
		t.Fatal(err)
	}
	cl, err := files.ForAccount(ctx, h)
	if err != nil {
		t.Fatal(err)
	}
	drives, err := cl.Drives(ctx)
	if err != nil {
		t.Fatal(err)
	}
	for _, d := range drives {
		if pick(d) {
			fsys, err := cl.OpenDrive(ctx, d.ID)
			if err != nil {
				t.Fatal(err)
			}
			return fsys
		}
	}
	t.Fatal("no drive")
	return nil
}

func endToEnd(t *testing.T, adapter, method string, values map[string]string, s3 []string) {
	ctx := context.Background()
	dir := "/" + randomName()
	prefix := randomName()
	drive := openDirect(t, adapter, method, values, func(d files.Drive) bool { return d.Kind == files.DrivePersonal && !d.ReadOnly })
	t.Cleanup(func() {
		_ = drive.Delete(ctx, dir, true)
		_ = manifest.RemoveSection(ctx, drive, manifest.Photos)
		_ = archive.RemoveTarget(ctx, drive)
		bucket := openDirect(t, "s3", "access-key", map[string]string{"endpoint": s3[0], "bucket": s3[1], "prefix": prefix,
			"username": s3[2], "password": s3[3]}, func(files.Drive) bool { return true })
		_ = bucket.Delete(ctx, "/odraz", true)
	})

	data := t.TempDir()
	c, err := New(data, t.TempDir(), newSecrets())
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	vals, _ := json.Marshal(values)
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	_, err = c.ConnectForm("connect", adapter, method, string(vals))
	must(err)
	_, err = c.Mkdir("mkdir", "/", strings.TrimPrefix(dir, "/"))
	must(err)
	must(c.SetPhotosFolder("folder", dir))
	must(c.SetSettings(fmt.Sprintf(`{"base": %q}`, dir+"/backup")))

	a, b := picture(t, "A", 10), picture(t, "B", 200)
	var ra, rb backupJSON
	out, err := c.Backup("ba", a, nil)
	must(err)
	json.Unmarshal([]byte(out), &ra)
	out, err = c.Backup("bb", b, nil)
	must(err)
	json.Unmarshal([]byte(out), &rb)

	tl, err := c.Timeline("t1", "["+a+","+b+"]")
	must(err)
	if e := entryOf(t, tl, "A", ""); e.State != "both" || !e.Confirmed {
		t.Fatalf("A after backup: %+v", e)
	}

	must(c.ConnectS3("s3", s3[0], "", s3[1], prefix, s3[2], s3[3]))
	out, err = c.Archive("archive", ra.ServerPath, nil, nil)
	must(err)
	var rec recordJSON
	json.Unmarshal([]byte(out), &rec)
	tl, err = c.Timeline("t2", "["+a+","+b+"]")
	must(err)
	if e := entryOf(t, tl, "A", ""); e.State != "phone" || e.Archive == nil || e.Archive.ID != rec.ID {
		t.Fatalf("A after archiving: %+v", e)
	}
	restored, err := c.Restore("restore", rec.ID, nil)
	must(err)
	must(c.ArchiveDelete("delete", rec.ID, true))

	sha, err := c.Star("star", rb.ServerPath)
	must(err)
	tl, err = c.Timeline("t3", "["+b+"]")
	must(err)
	if e := entryOf(t, tl, "B", ""); e.Server == nil || !e.Server.Favorite {
		t.Fatalf("B after starring: %+v", e)
	}
	must(c.Unstar("unstar", sha))

	moved, err := c.Mkdir("mkdir2", dir, "moved")
	must(err)
	newPath, err := c.Move("move", rb.ServerPath, moved)
	must(err)
	tl, err = c.Timeline("t4", "[]")
	must(err)
	for _, p := range []string{newPath, restored} {
		e := entryOf(t, tl, "", p)
		must(c.DeleteServer("del", p, e.Server.ETag))
	}

	must(c.RemoveS3("rs3"))
	must(c.RemoveServer("rserver"))
	if raw, _ := c.Server(); raw != "null" {
		t.Fatalf("server after removal: %s", raw)
	}
	secrets := []string{values["password"], s3[3]}
	filepath.WalkDir(data, func(p string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			content, _ := os.ReadFile(p)
			for _, s := range secrets {
				if bytes.Contains(content, []byte(s)) {
					t.Errorf("%s holds a secret", p)
				}
			}
		}
		return nil
	})
}
