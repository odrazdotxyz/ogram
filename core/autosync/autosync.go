// Package autosync backs up the phone's new pictures to the server in one
// run: newest first, within a time budget, never retrying a picture in the same
// run, stopping at the first sign of no network or a rejected sign-in, and
// waiting longer after each failure of a picture. When to run (Wi-Fi, charging)
// is the app's scheduler's decision; the core keeps those settings for it.
package autosync

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"sync"
	"time"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/ogram/core/backup"
	"github.com/odrazdotxyz/ogram/core/errcode"
	"github.com/odrazdotxyz/ogram/core/index"
	"github.com/odrazdotxyz/ogram/core/library"
	"github.com/odrazdotxyz/ogram/core/photo"
	"github.com/odrazdotxyz/ogram/core/serverops"
	"github.com/odrazdotxyz/ogram/core/timeline"
)

const settingsFile = "settings.json"

// Settings of automatic sync and of the trash. Folders empty means every
// folder. WifiOnly and ChargingOnly are for the app's scheduler.
type Settings struct {
	Enabled      bool     `json:"enabled"`
	Videos       bool     `json:"videos"`
	WifiOnly     bool     `json:"wifiOnly"`
	ChargingOnly bool     `json:"chargingOnly"`
	Folders      []string `json:"folders"`
	Base         string   `json:"base"`
	TrashDays    int      `json:"trashDays"`
}

// Defaults are the settings before the user changed any.
func Defaults() Settings {
	return Settings{WifiOnly: true, Folders: []string{}, Base: backup.DefaultBase, TrashDays: 30}
}

// LoadSettings reads <dir>/settings.json; missing fields, a missing file and a
// damaged one give the defaults.
func LoadSettings(dir string) (Settings, error) {
	s := Defaults()
	raw, err := os.ReadFile(filepath.Join(dir, settingsFile))
	if errors.Is(err, os.ErrNotExist) {
		return s, nil
	}
	if err != nil {
		return s, err
	}
	if json.Unmarshal(raw, &s) != nil {
		return Defaults(), nil
	}
	if s.Base == "" {
		s.Base = backup.DefaultBase
	}
	if s.Folders == nil {
		s.Folders = []string{}
	}
	if s.TrashDays < 1 {
		s.TrashDays = 30
	}
	return s, nil
}

// SaveSettings writes the settings, keeping fields of the file this version
// does not know.
func SaveSettings(dir string, s Settings) error {
	p := filepath.Join(dir, settingsFile)
	all := map[string]json.RawMessage{}
	if raw, err := os.ReadFile(p); err == nil {
		_ = json.Unmarshal(raw, &all)
		if all == nil {
			all = map[string]json.RawMessage{}
		}
	}
	known, err := json.Marshal(s)
	if err != nil {
		return err
	}
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(known, &fields); err != nil {
		return err
	}
	for k, v := range fields {
		all[k] = v
	}
	data, err := json.MarshalIndent(all, "", "  ")
	if err != nil {
		return err
	}
	tmp := p + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, p)
}

// Source is the app's view of the phone's pictures. List gives them without
// Path; Open exports one to a readable file; Release lets the app remove that
// export.
type Source interface {
	List(ctx context.Context) ([]photo.Asset, error)
	Open(ctx context.Context, id string) (photo.Asset, error)
	Release(id string)
}

// Deps is what a run works with.
type Deps struct {
	FS     files.FS // the server's drive; nil: no server
	Index  *index.Index
	Source Source
	Now    func() time.Time
}

var running sync.Mutex

// Run backs up the candidates (see the package doc) and returns the run's
// status, also saved in the index. budget <= 0 means no limit. A second run
// while one is going is ErrExists. Pictures whose server copy the user
// removed (index.Decline) are left alone. Run does not look at
// Settings.Enabled: "Sync now" runs whatever it says, and the app's scheduler
// starts automatic runs only when it is on.
func Run(ctx context.Context, d Deps, s Settings, budget time.Duration, progress func(done, total int)) (st index.Status, err error) {
	if !running.TryLock() {
		return index.Status{}, fmt.Errorf("autosync: a run is going: %w", odraz.ErrExists)
	}
	defer running.Unlock()
	if d.Now == nil {
		d.Now = time.Now
	}
	st = index.Status{Started: d.Now().UTC()}
	defer func() {
		st.Ended = d.Now().UTC()
		_ = d.Index.SetStatus(st)
	}()
	if d.FS == nil {
		st.Stopped = "no_server"
		return st, nil
	}
	runCtx := ctx
	if budget > 0 {
		var cancel context.CancelFunc
		runCtx, cancel = context.WithTimeout(ctx, budget)
		defer cancel()
	}
	stopNow := func() bool {
		switch {
		case ctx.Err() != nil:
			st.Stopped = "cancelled"
		case runCtx.Err() != nil:
			st.Stopped = "budget"
		default:
			return false
		}
		return true
	}

	gen, err := d.Index.Generation()
	if err != nil {
		return st, err
	}
	assets, err := d.Source.List(runCtx)
	if err != nil {
		if !stopNow() {
			st.Stopped = "source" // the phone's pictures could not be listed
			return st, err
		}
		return st, nil
	}
	pruneFailures(d.Index, assets)
	cands, err := candidates(d, s, assets)
	if err != nil {
		return st, err
	}
	server, _, lerr := library.ListPhotos(runCtx, d.FS)
	if lerr != nil && !errors.Is(lerr, library.ErrPartial) {
		switch errcode.Of(lerr) {
		case errcode.Offline, errcode.Auth:
			st.Stopped, st.Left = errcode.Of(lerr), len(cands)
			return st, nil
		}
		server = nil // no Photos folder to compare with: nothing is a guess
	}
	guesses := map[string]string{}
	for _, e := range timeline.Merge(cands, server, nil) {
		if e.State == timeline.Both && !e.Confirmed {
			guesses[e.Phone.ID] = e.Server.Path
		}
	}

	for i, a := range cands {
		if stopNow() {
			st.Left = len(cands) - i
			return st, nil
		}
		code := d.one(runCtx, s, gen, a, guesses[a.ID], &st)
		if code == "no_server" {
			st.Stopped, st.Left = code, len(cands)-i
			return st, nil
		}
		if code != "" && runCtx.Err() != nil {
			stopNow()
			st.Left = len(cands) - i
			return st, nil
		}
		switch code {
		case "":
		case errcode.Auth:
			st.Stopped, st.Left = code, len(cands)-i
			return st, nil
		case errcode.Offline:
			_, _ = d.Index.Fail(a.ID, code, d.Now())
			st.Failed++
			st.Stopped, st.Left = code, len(cands)-i-1
			return st, nil
		default:
			_, _ = d.Index.Fail(a.ID, code, d.Now())
			st.Failed++
		}
		if progress != nil {
			progress(i+1, len(cands))
		}
	}
	return st, nil
}

// pruneFailures forgets the failures of pictures no longer on the phone.
func pruneFailures(ix *index.Index, assets []photo.Asset) {
	fails, err := ix.Failures()
	if err != nil {
		return
	}
	here := make(map[string]bool, len(assets))
	for _, a := range assets {
		here[a.ID] = true
	}
	for _, f := range fails {
		if !here[f.AssetID] {
			_ = ix.ClearFailure(f.AssetID)
		}
	}
}

// candidates are the assets to back up, newest first.
func candidates(d Deps, s Settings, assets []photo.Asset) ([]photo.Asset, error) {
	folders := map[string]bool{}
	for _, f := range s.Folders {
		folders[f] = true
	}
	fails, err := d.Index.Failures()
	if err != nil {
		return nil, err
	}
	waiting := map[string]bool{}
	now := d.Now()
	for _, f := range fails {
		if f.Next.After(now) {
			waiting[f.AssetID] = true
		}
	}
	var out []photo.Asset
	seen := map[string]bool{}
	for _, a := range assets {
		if a.ID == "" || seen[a.ID] || waiting[a.ID] || (len(folders) > 0 && !folders[a.Folder]) {
			continue
		}
		if a.Kind == photo.Video && !s.Videos {
			continue
		}
		if a.Kind != photo.Image && a.Kind != photo.Video {
			continue
		}
		if _, ok, err := d.Index.ByAsset(a.ID); err != nil {
			return nil, err
		} else if ok {
			continue
		}
		if declined, err := d.Index.Declined(a.ID); err != nil {
			return nil, err
		} else if declined {
			continue // the user removed its server copy
		}
		seen[a.ID] = true
		out = append(out, a)
	}
	sort.SliceStable(out, func(i, j int) bool {
		if !out[i].Taken.Equal(out[j].Taken) {
			return out[i].Taken.After(out[j].Taken)
		}
		return out[i].ID < out[j].ID
	})
	return out, nil
}

// one backs up one asset and returns the code of its failure, "" if none.
func (d Deps) one(ctx context.Context, s Settings, gen uint64, a photo.Asset, guess string, st *index.Status) string {
	opened, err := d.Source.Open(ctx, a.ID)
	if err != nil {
		return errcode.Of(err)
	}
	defer d.Source.Release(a.ID)
	if opened.ID != a.ID || opened.Path == "" {
		return errcode.Invalid
	}
	if guess != "" {
		ok, err := serverops.Confirm(ctx, d.FS, d.Index, opened, guess)
		if err != nil {
			return errcode.Of(err)
		}
		if ok {
			st.Skipped++
			_ = d.Index.ClearFailure(a.ID)
			return ""
		}
	}
	res, err := backup.Upload(ctx, d.FS, s.Base, opened, nil)
	if err != nil {
		return errcode.Of(err)
	}
	if err := d.Index.PutAt(gen, index.Pair{AssetID: a.ID, ServerPath: res.ServerPath, SHA256: res.SHA256,
		ETag: res.ETag, Size: res.Size, SyncedAt: d.Now().UTC()}); err != nil {
		if errors.Is(err, odraz.ErrChanged) {
			return "no_server" // the server was removed during the run
		}
		return errcode.Of(err)
	}
	_ = d.Index.ClearFailure(a.ID)
	if res.Skipped {
		st.Skipped++
	} else {
		st.Uploaded++
	}
	return ""
}
