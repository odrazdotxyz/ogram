// Package index is the phone's record of which phone picture is which server
// file: a small bbolt database. It is a cache: a damaged file, or one from
// another schema version, is set aside and replaced by an empty index, which
// only costs a rescan.
package index

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"sort"
	"strconv"
	"time"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"go.etcd.io/bbolt"
	berrors "go.etcd.io/bbolt/errors"
)

// Pair links a phone asset to the server file it was uploaded as.
type Pair struct {
	AssetID, ServerPath, SHA256, ETag string
	Size                              int64
	SyncedAt                          time.Time
}

const schema = "1"

// lockWait is how long Open waits for a file another process holds.
const lockWait = 2 * time.Second

var (
	bMeta   = []byte("meta")
	bAssets = []byte("assets")
	bPaths  = []byte("paths")
	bFails  = []byte("failures")
	bDecl   = []byte("declined")
	kStatus = []byte("syncStatus")
	kGen    = []byte("generation")
	kSchema = []byte("schema")
)

// Index is safe for use by several goroutines. A file damaged after Open
// gives errors (matching none of the SDK's sentinels), never a panic; opening
// it again starts empty.
type Index struct{ db *bbolt.DB }

// Open opens the index at path, creating it if missing. A damaged file, or one
// with another schema, is renamed to path+".bad" (best effort) and replaced by
// an empty index. A file held by another process gives an error after about
// two seconds.
func Open(path string) (*Index, error) {
	db, err := openDB(path)
	if err == nil {
		if err = prepare(db); err == nil {
			return &Index{db: db}, nil
		}
		db.Close()
	}
	if errors.Is(err, berrors.ErrTimeout) {
		return nil, fmt.Errorf("index: %s is in use by another process: %w", path, err)
	}
	if !errors.Is(err, errForeign) && !damaged(err) {
		return nil, fmt.Errorf("index: open: %w", err)
	}
	// Set the old file aside; if that fails, remove it so a fresh one can be made.
	if rerr := os.Rename(path, path+".bad"); rerr != nil {
		_ = os.Remove(path)
	}
	db, err = openDB(path)
	if err != nil {
		return nil, fmt.Errorf("index: open: %w", err)
	}
	if err := prepare(db); err != nil {
		db.Close()
		return nil, fmt.Errorf("index: open: %w", err)
	}
	return &Index{db: db}, nil
}

// errForeign means the file is a bbolt database but not one of this schema.
var errForeign = errors.New("index: another schema")

// errDamaged wraps a panic or a format error from bbolt.
var errDamaged = errors.New("index: damaged file")

func damaged(err error) bool {
	return errors.Is(err, errDamaged) || errors.Is(err, berrors.ErrInvalid) ||
		errors.Is(err, berrors.ErrVersionMismatch) || errors.Is(err, berrors.ErrChecksum)
}

func openDB(path string) (db *bbolt.DB, err error) {
	defer func() {
		if r := recover(); r != nil { // bbolt can panic on a damaged file
			db, err = nil, fmt.Errorf("%w: %v", errDamaged, r)
		}
	}()
	return bbolt.Open(path, 0o600, &bbolt.Options{Timeout: lockWait})
}

// prepare stamps a new database and checks an existing one's schema.
func prepare(db *bbolt.DB) (err error) {
	defer func() {
		if r := recover(); r != nil {
			err = fmt.Errorf("%w: %v", errDamaged, r)
		}
	}()
	// bbolt.Open checks only the meta pages: walk every page once, so that a
	// damaged data page is found here and not later as a panic.
	if err := db.View(func(tx *bbolt.Tx) error {
		for cerr := range tx.Check() {
			return fmt.Errorf("%w: %v", errDamaged, cerr)
		}
		return nil
	}); err != nil {
		return err
	}
	return db.Update(func(tx *bbolt.Tx) error {
		meta := tx.Bucket(bMeta)
		if meta == nil {
			empty := true
			_ = tx.ForEach(func([]byte, *bbolt.Bucket) error { empty = false; return nil })
			if !empty {
				return errForeign
			}
			var err error
			if meta, err = tx.CreateBucket(bMeta); err != nil {
				return err
			}
			if err := meta.Put(kSchema, []byte(schema)); err != nil {
				return err
			}
		} else if string(meta.Get(kSchema)) != schema {
			return errForeign
		}
		for _, name := range [][]byte{bAssets, bPaths, bFails, bDecl} {
			if _, err := tx.CreateBucketIfNotExists(name); err != nil {
				return err
			}
		}
		return nil
	})
}

// guard turns a panic of bbolt (a file damaged after Open) into an error.
func guard(err *error) {
	if r := recover(); r != nil {
		*err = fmt.Errorf("%w: %v", errDamaged, r)
	}
}

// Close closes the database.
func (ix *Index) Close() error { return ix.db.Close() }

// Put stores p, replacing any pair with the same AssetID or the same ServerPath
// (a server file belongs to one asset).
func (ix *Index) Put(p Pair) (err error) {
	defer guard(&err)
	if p.AssetID == "" || p.ServerPath == "" {
		return fmt.Errorf("index: a pair needs an asset id and a server path: %w", odraz.ErrInvalidPath)
	}
	return ix.put(p, nil)
}

// PutAt is Put, unless the index was Reset since Generation returned gen
// (the server was removed meanwhile): then nothing is stored (ErrChanged).
func (ix *Index) PutAt(gen uint64, p Pair) (err error) {
	defer guard(&err)
	return ix.put(p, &gen)
}

// Generation changes each time the index is Reset.
func (ix *Index) Generation() (gen uint64, err error) {
	defer guard(&err)
	err = ix.db.View(func(tx *bbolt.Tx) error { gen = generation(tx.Bucket(bMeta)); return nil })
	return gen, err
}

func generation(meta *bbolt.Bucket) uint64 {
	n, _ := strconv.ParseUint(string(meta.Get(kGen)), 10, 64)
	return n
}

func (ix *Index) put(p Pair, gen *uint64) error {
	if p.AssetID == "" || p.ServerPath == "" {
		return fmt.Errorf("index: a pair needs an asset id and a server path: %w", odraz.ErrInvalidPath)
	}
	val, err := json.Marshal(p)
	if err != nil {
		return err
	}
	return ix.db.Update(func(tx *bbolt.Tx) error {
		if gen != nil && generation(tx.Bucket(bMeta)) != *gen {
			return fmt.Errorf("index: the server changed meanwhile: %w", odraz.ErrChanged)
		}
		if err := tx.Bucket(bDecl).Delete([]byte(p.AssetID)); err != nil {
			return err
		}
		assets, paths := tx.Bucket(bAssets), tx.Bucket(bPaths)
		if old, ok, err := get(assets, p.AssetID); err != nil {
			return err
		} else if ok {
			if err := paths.Delete([]byte(old.ServerPath)); err != nil {
				return err
			}
		}
		if other := paths.Get([]byte(p.ServerPath)); other != nil {
			if err := assets.Delete(other); err != nil {
				return err
			}
		}
		if err := assets.Put([]byte(p.AssetID), val); err != nil {
			return err
		}
		return paths.Put([]byte(p.ServerPath), []byte(p.AssetID))
	})
}

// ByAsset returns the pair of a phone asset.
func (ix *Index) ByAsset(id string) (p Pair, ok bool, err error) {
	defer guard(&err)
	err = ix.db.View(func(tx *bbolt.Tx) error {
		p, ok, err = get(tx.Bucket(bAssets), id)
		return err
	})
	return p, ok, err
}

// ByServerPath returns the pair of a server file.
func (ix *Index) ByServerPath(path string) (p Pair, ok bool, err error) {
	defer guard(&err)
	err = ix.db.View(func(tx *bbolt.Tx) error {
		id := tx.Bucket(bPaths).Get([]byte(path))
		if id == nil {
			return nil
		}
		p, ok, err = get(tx.Bucket(bAssets), string(id))
		return err
	})
	return p, ok, err
}

// Delete removes the pair of a phone asset; a missing one is not an error.
func (ix *Index) Delete(assetID string) (err error) {
	defer guard(&err)
	return ix.db.Update(func(tx *bbolt.Tx) error {
		assets := tx.Bucket(bAssets)
		old, ok, err := get(assets, assetID)
		if err != nil || !ok {
			return err
		}
		if err := tx.Bucket(bPaths).Delete([]byte(old.ServerPath)); err != nil {
			return err
		}
		return assets.Delete([]byte(assetID))
	})
}

// Reset removes every pair, failure and the sync status.
func (ix *Index) Reset() (err error) {
	defer guard(&err)
	return ix.db.Update(func(tx *bbolt.Tx) error {
		for _, name := range [][]byte{bAssets, bPaths, bFails, bDecl} {
			if err := tx.DeleteBucket(name); err != nil {
				return err
			}
			if _, err := tx.CreateBucket(name); err != nil {
				return err
			}
		}
		meta := tx.Bucket(bMeta)
		if err := meta.Put(kGen, []byte(strconv.FormatUint(generation(meta)+1, 10))); err != nil {
			return err
		}
		return meta.Delete(kStatus)
	})
}

// Decline records that the user removed the server copy of a phone picture:
// automatic sync leaves it alone until a pair is stored again (a manual
// backup).
func (ix *Index) Decline(assetID string) (err error) {
	defer guard(&err)
	return ix.db.Update(func(tx *bbolt.Tx) error { return tx.Bucket(bDecl).Put([]byte(assetID), []byte{1}) })
}

// Declined reports whether the asset was declined.
func (ix *Index) Declined(assetID string) (d bool, err error) {
	defer guard(&err)
	err = ix.db.View(func(tx *bbolt.Tx) error { d = tx.Bucket(bDecl).Get([]byte(assetID)) != nil; return nil })
	return d, err
}

// Failure is an asset whose backup failed: how often, the last error's code,
// and when to try again.
type Failure struct {
	AssetID, Code string
	Count         int
	Next          time.Time
}

// backoff is the wait after the n-th failure in a row; the last one repeats.
var backoff = []time.Duration{time.Minute, 5 * time.Minute, 30 * time.Minute, 2 * time.Hour, 12 * time.Hour, 24 * time.Hour}

// Fail records one more failure of the asset and when to try again.
func (ix *Index) Fail(assetID, code string, now time.Time) (f Failure, err error) {
	defer guard(&err)
	err = ix.db.Update(func(tx *bbolt.Tx) error {
		b := tx.Bucket(bFails)
		if v := b.Get([]byte(assetID)); v != nil {
			_ = json.Unmarshal(v, &f)
		}
		f.AssetID, f.Code = assetID, code
		f.Count = max(f.Count, 0) + 1
		f.Next = now.Add(backoff[min(f.Count, len(backoff))-1])
		v, err := json.Marshal(f)
		if err != nil {
			return err
		}
		return b.Put([]byte(assetID), v)
	})
	return f, err
}

// Failures returns every recorded failure, by asset ID.
func (ix *Index) Failures() (out []Failure, err error) {
	defer guard(&err)
	err = ix.db.View(func(tx *bbolt.Tx) error {
		return tx.Bucket(bFails).ForEach(func(k, v []byte) error {
			var f Failure
			if json.Unmarshal(v, &f) == nil && f.AssetID == string(k) {
				out = append(out, f)
			}
			return nil
		})
	})
	return out, err
}

// ClearFailure forgets the failures of the asset.
func (ix *Index) ClearFailure(assetID string) (err error) {
	defer guard(&err)
	return ix.db.Update(func(tx *bbolt.Tx) error { return tx.Bucket(bFails).Delete([]byte(assetID)) })
}

// Status is the outcome of the last sync run. Stopped says why it ended early:
// "" (it did not), "budget", "offline", "auth", "cancelled", "no_server" (none
// connected, or removed during the run), "source" (the phone's pictures could
// not be listed), or another error code of package errcode.
type Status struct {
	Started, Ended                  time.Time
	Uploaded, Skipped, Failed, Left int
	Stopped                         string
}

// SetStatus saves the last run's status.
func (ix *Index) SetStatus(s Status) (err error) {
	defer guard(&err)
	v, err := json.Marshal(s)
	if err != nil {
		return err
	}
	return ix.db.Update(func(tx *bbolt.Tx) error { return tx.Bucket(bMeta).Put(kStatus, v) })
}

// Status returns the last run's status; none is the zero Status.
func (ix *Index) Status() (s Status, err error) {
	defer guard(&err)
	err = ix.db.View(func(tx *bbolt.Tx) error {
		if v := tx.Bucket(bMeta).Get(kStatus); v != nil {
			_ = json.Unmarshal(v, &s)
		}
		return nil
	})
	return s, err
}

// All returns every pair, sorted by AssetID. A value that cannot be read is
// skipped.
func (ix *Index) All() (out []Pair, err error) {
	defer guard(&err)
	err = ix.db.View(func(tx *bbolt.Tx) error {
		return tx.Bucket(bAssets).ForEach(func(k, v []byte) error {
			var p Pair
			if json.Unmarshal(v, &p) == nil && p.AssetID == string(k) {
				out = append(out, p)
			}
			return nil
		})
	})
	if err != nil {
		return nil, err
	}
	sort.Slice(out, func(i, j int) bool { return out[i].AssetID < out[j].AssetID })
	return out, nil
}

func get(b *bbolt.Bucket, id string) (Pair, bool, error) {
	v := b.Get([]byte(id))
	if v == nil {
		return Pair{}, false, nil
	}
	var p Pair
	if err := json.Unmarshal(v, &p); err != nil || p.AssetID != id {
		return Pair{}, false, nil // an unreadable value counts as missing
	}
	return p, true, nil
}
