// Package vault is the phone's side of the archive: the S3 storage connection
// and archive-companion's operations on the connected server's drive. The
// records and thumbnails live on the drive, named by the same drive key as the
// web UI's, so both clients show the same archive.
package vault

import (
	"context"
	"fmt"
	"io"
	"sort"
	"strings"

	archive "github.com/odrazdotxyz/archive-companion"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/drivers/s3"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/ogram/core/connect"
)

// MaxItems is the most items List returns, as on the web.
const MaxItems = 5000

// maxThumb bounds a thumbnail read from the drive.
const maxThumb = 2 << 20

// maxItems is MaxItems; tests lower it.
var maxItems = MaxItems

// OpenTarget opens the S3 storage's bucket. Tests replace it with an
// in-memory one.
var (
	OpenTarget = func(ctx context.Context, acc accounts.Account, store accounts.SecretStore) (files.FS, error) {
		h, err := accounts.Open(ctx, acc, store)
		if err != nil {
			return nil, err
		}
		cl, err := files.ForAccount(ctx, h)
		if err != nil {
			return nil, err
		}
		return cl.OpenDrive(ctx, s3.DriveID)
	}
)

// DriveKey names the server's drive in the archive, the same on every device
// and in the web UI.
func DriveKey(srv connect.Server) string {
	return archive.DriveKey(srv.URL, srv.OwnerID, srv.DriveID)
}

// SuggestTarget returns the S3 storage the web UI remembered on the drive (no
// keys), to fill in the form.
func SuggestTarget(ctx context.Context, drive files.FS) (archive.TargetDescriptor, bool, error) {
	return archive.ReadTarget(ctx, drive)
}

// ConnectS3 connects the S3 storage. The keys are tried first without being
// stored, so a failing set never replaces a working one; then they go to the
// store and the storage is remembered on the drive (without keys), as the web
// UI does.
func ConnectS3(ctx context.Context, b *connect.Book, store accounts.SecretStore, drive files.FS, endpoint, region, bucket, prefix, keyID, secret string) error {
	desc, err := archive.NewTargetDescriptor(endpoint, bucket, prefix)
	if err != nil {
		return err
	}
	values := map[string]string{"endpoint": desc.Endpoint, "bucket": desc.Bucket, "prefix": desc.Prefix,
		"region": strings.TrimSpace(region), accounts.SecretUsername: keyID, accounts.SecretPassword: secret}
	configure := func(st accounts.SecretStore) (accounts.Account, files.FS, error) {
		acc, err := accounts.Configure(ctx, st, accounts.Account{ID: connect.ArchiveID, Label: "Archive", Adapter: s3.Name}, "access-key", values)
		if err != nil {
			return acc, nil, err
		}
		fs, err := OpenTarget(ctx, acc, st)
		return acc, fs, err
	}
	_, fs, err := configure(accounts.NewMemoryStore())
	if err == nil {
		err = archive.CheckTarget(ctx, fs)
	}
	if err != nil {
		return err
	}
	acc, _, err := configure(store)
	if err == nil {
		err = b.SetArchive(acc)
	}
	if err != nil {
		_ = store.Delete(context.WithoutCancel(ctx), connect.ArchiveID)
		return err
	}
	// Remembering it on the drive helps the next device and the web UI; a
	// drive that refuses (an unreadable manifest is never written) changes
	// nothing for this phone.
	_ = archive.SetTarget(ctx, drive, desc)
	return nil
}

// RemoveS3 forgets the S3 storage and its keys. The archive stays where it is.
func RemoveS3(ctx context.Context, b *connect.Book, store accounts.SecretStore) error {
	if err := store.Delete(ctx, connect.ArchiveID); err != nil {
		return err
	}
	return b.ClearArchive()
}

// Vault is the archive of the server's drive.
type Vault struct {
	browser *archive.Browser
	arch    *archive.Archive // nil without S3 storage
}

// Open opens the archive of the drive of srv. Without an S3 storage it can be
// browsed, and the operations that need the storage are ErrUnsupported.
func Open(ctx context.Context, b *connect.Book, store accounts.SecretStore, drive files.FS, srv connect.Server) (*Vault, error) {
	src := archive.Source{FS: drive, DriveKey: DriveKey(srv)}
	br, err := archive.NewBrowser(src)
	if err != nil {
		return nil, err
	}
	v := &Vault{browser: br}
	acc, ok := b.Archive()
	if !ok {
		return v, nil
	}
	desc, err := archive.NewTargetDescriptor(acc.Config["endpoint"], acc.Config["bucket"], acc.Config["prefix"])
	if err != nil {
		return nil, err
	}
	fs, err := OpenTarget(ctx, acc, store)
	if err != nil {
		return nil, err
	}
	if v.arch, err = archive.New(src, archive.Target{FS: fs, Descriptor: desc}, archive.Options{}); err != nil {
		return nil, err
	}
	v.browser = v.arch.Browser
	return v, nil
}

func (v *Vault) needsS3() error {
	if v.arch == nil {
		return fmt.Errorf("vault: no S3 storage is connected: %w", odraz.ErrUnsupported)
	}
	return nil
}

// List returns the archived items, newest first, at most MaxItems
// (truncated), which of them are back on the drive, and how many records or
// folders could not be read.
func (v *Vault) List(ctx context.Context) (items []archive.Record, onDrive map[string]bool, truncated bool, problems int, err error) {
	recs, probs, err := v.browser.List(ctx)
	if err != nil {
		return nil, nil, false, 0, err
	}
	sort.SliceStable(recs, func(i, j int) bool {
		if !recs[i].ArchivedAt.Equal(recs[j].ArchivedAt) {
			return recs[i].ArchivedAt.After(recs[j].ArchivedAt)
		}
		return recs[i].ID > recs[j].ID
	})
	if len(recs) > maxItems {
		recs, truncated = recs[:maxItems], true
	}
	found, probs2 := v.browser.OnDrive(ctx, recs)
	onDrive = make(map[string]bool, len(found))
	for id := range found {
		onDrive[id] = true
	}
	return recs, onDrive, truncated, len(probs) + len(probs2), nil
}

// Thumbnail returns the JPEG thumbnail of the item id.
func (v *Vault) Thumbnail(ctx context.Context, id string) ([]byte, error) {
	rc, err := v.browser.Thumbnail(ctx, id)
	if err != nil {
		return nil, err
	}
	defer rc.Close()
	data, err := io.ReadAll(io.LimitReader(rc, maxThumb+1))
	if err != nil {
		return nil, err
	}
	if len(data) > maxThumb {
		return nil, fmt.Errorf("vault: the thumbnail of %s is too big: %w", id, odraz.ErrUnsupported)
	}
	return data, nil
}

func stageProgress(progress func(stage string, done, total int64)) func(archive.Stage, int64, int64) {
	if progress == nil {
		return nil
	}
	return func(s archive.Stage, done, total int64) { progress(string(s), done, total) }
}

// Archive moves the server file at path to the S3 storage. thumb is an
// optional picture made by the app (a video frame).
func (v *Vault) Archive(ctx context.Context, path string, thumb []byte, progress func(stage string, done, total int64)) (archive.Record, error) {
	if err := v.needsS3(); err != nil {
		return archive.Record{}, err
	}
	return v.arch.Archive(ctx, path, archive.ArchiveInput{Thumbnail: thumb, Progress: stageProgress(progress)})
}

// Restore brings the item back to the drive and returns where; the S3 copy
// stays.
func (v *Vault) Restore(ctx context.Context, id string, progress func(stage string, done, total int64)) (string, error) {
	if err := v.needsS3(); err != nil {
		return "", err
	}
	res, err := v.arch.Restore(ctx, id, archive.RestoreInput{Progress: stageProgress(progress)})
	return res.Path, err
}

// Delete removes the item from the archive for good; a restored file on the
// drive is never touched. keepsFile says the user was told it stays.
func (v *Vault) Delete(ctx context.Context, id string, keepsFile bool) error {
	if err := v.needsS3(); err != nil {
		return err
	}
	return v.arch.Delete(ctx, id, archive.DeleteInput{KeepsFile: keepsFile})
}

// Rescan rebuilds missing records from the S3 storage's copies.
func (v *Vault) Rescan(ctx context.Context) (rebuilt, orphans int, err error) {
	if err := v.needsS3(); err != nil {
		return 0, 0, err
	}
	res, err := v.arch.Rescan(ctx)
	return len(res.Rebuilt), len(res.Orphans), err
}
