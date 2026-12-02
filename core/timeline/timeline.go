// Package timeline merges the phone's pictures and the server's into one list,
// newest first, saying for each whether it is on the phone, the server or both.
// It is a pure function: no I/O.
package timeline

import (
	"sort"
	"strings"
	"time"

	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/favorites"
	"github.com/odrazdotxyz/ogram/core/index"
	"github.com/odrazdotxyz/ogram/core/photo"
)

// State says where a picture lives.
type State string

const (
	PhoneOnly  State = "phone"
	ServerOnly State = "server"
	Both       State = "both"
	// Archived is in the archive only. A phone picture that is also archived
	// stays PhoneOnly with Archive set.
	Archived State = "archived"
)

// Entry is one picture of the timeline. Confirmed is true when the pair is
// known from an upload (the index) and false when it is a guess from name and
// size. SHA256 is set when known.
type Entry struct {
	State     State
	Phone     *photo.Asset
	Server    *photo.File
	Archive   *photo.Archived
	Confirmed bool
	SHA256    string
}

// Merge builds the timeline:
//
//  1. A known pair whose asset is on the phone and whose server file is listed
//     with the pair's size (and ETag, when both have one) is Both and Confirmed.
//     A pair that fails this is stale and ignored.
//  2. Of the rest, a phone asset and a server file with the same name (letters
//     compared without case) and size are Both, not Confirmed. Several
//     candidates pair one to one, closest time first; a server file at most once.
//  3. Everything left is PhoneOnly or ServerOnly.
//
// The result is newest first (a phone picture or pair by Taken, a server-only
// one by ModTime), ties by name then path, and does not depend on the order of
// the inputs. Duplicate asset IDs or server paths keep one of each.
func Merge(phone []photo.Asset, server []photo.File, pairs []index.Pair) []Entry {
	assets := canonicalAssets(phone)
	files := canonicalFiles(server)
	known := append([]index.Pair(nil), pairs...)
	sort.Slice(known, func(i, j int) bool { return lessPair(known[i], known[j]) })

	assetByID := make(map[string]int, len(assets))
	for i, a := range assets {
		assetByID[a.ID] = i
	}
	fileByPath := make(map[string]int, len(files))
	for i, f := range files {
		fileByPath[f.Path] = i
	}
	usedAsset := make([]bool, len(assets))
	usedFile := make([]bool, len(files))
	var out []Entry

	// Rule 1: known pairs.
	for _, p := range known {
		ai, ok := assetByID[p.AssetID]
		if !ok || usedAsset[ai] {
			continue
		}
		fi, ok := fileByPath[p.ServerPath]
		if !ok || usedFile[fi] {
			continue
		}
		if !pairHolds(p, files[fi]) {
			continue // stale
		}
		usedAsset[ai], usedFile[fi] = true, true
		out = append(out, Entry{State: Both, Phone: &assets[ai], Server: &files[fi], Confirmed: true, SHA256: p.SHA256})
	}

	// Rule 2: same name and size, closest time first.
	type key struct {
		name string
		size int64
	}
	phoneGroups := map[key][]int{}
	for i, a := range assets {
		if !usedAsset[i] {
			k := key{strings.ToLower(a.Name), a.Size}
			phoneGroups[k] = append(phoneGroups[k], i)
		}
	}
	type cand struct {
		ai, fi int
		dist   time.Duration
	}
	var cands []cand
	for fi, f := range files {
		if usedFile[fi] {
			continue
		}
		for _, ai := range phoneGroups[key{strings.ToLower(f.Name), f.Size}] {
			cands = append(cands, cand{ai, fi, absDur(assets[ai].Taken.Sub(f.ModTime))})
		}
	}
	sort.Slice(cands, func(i, j int) bool {
		a, b := cands[i], cands[j]
		if a.dist != b.dist {
			return a.dist < b.dist
		}
		if a.ai != b.ai {
			return a.ai < b.ai // indexes into the canonically sorted lists
		}
		return a.fi < b.fi
	})
	for _, c := range cands {
		if usedAsset[c.ai] || usedFile[c.fi] {
			continue
		}
		usedAsset[c.ai], usedFile[c.fi] = true, true
		out = append(out, Entry{State: Both, Phone: &assets[c.ai], Server: &files[c.fi]})
	}

	// Rule 3: the rest.
	for i := range assets {
		if !usedAsset[i] {
			out = append(out, Entry{State: PhoneOnly, Phone: &assets[i]})
		}
	}
	for i := range files {
		if !usedFile[i] {
			out = append(out, Entry{State: ServerOnly, Server: &files[i]})
		}
	}

	sort.Slice(out, func(i, j int) bool { return lessEntry(out[i], out[j]) })
	return out
}

// pairHolds reports whether the server file is still the one the pair names.
func pairHolds(p index.Pair, f photo.File) bool {
	return f.Size == p.Size && (f.ETag == "" || p.ETag == "" || f.ETag == p.ETag)
}

// MergeAll is Merge with the archive's items:
//
//   - an item whose hash is that of a server file of the timeline (a valid
//     pair's), or whose restored path is a server file, is not repeated;
//   - an item whose hash is that of a phone picture's pair, the picture being
//     PhoneOnly, is attached to it (on the phone and archived);
//   - the rest are Archived entries.
//
// The result does not depend on the order of the inputs.
func MergeAll(phone []photo.Asset, server []photo.File, archived []photo.Archived, pairs []index.Pair) []Entry {
	out := Merge(phone, server, pairs)
	if len(archived) == 0 {
		return out
	}
	arch := canonicalArchived(archived)

	serverFiles := make(map[string]photo.File, len(server))
	for _, f := range server {
		serverFiles[f.Path] = f
	}
	onServer := map[string]bool{}
	for _, e := range out {
		if e.Server != nil && e.SHA256 != "" {
			onServer[e.SHA256] = true
		}
	}
	assetSHA := map[string]string{}
	for _, p := range pairs {
		if p.SHA256 == "" {
			continue
		}
		if f, ok := serverFiles[p.ServerPath]; ok && pairHolds(p, f) {
			onServer[p.SHA256] = true
		}
		if old, ok := assetSHA[p.AssetID]; !ok || p.SHA256 < old {
			assetSHA[p.AssetID] = p.SHA256
		}
	}
	// PhoneOnly entries by their pair's hash, lowest asset ID first.
	phoneBySHA := map[string][]int{}
	for i, e := range out {
		if e.State == PhoneOnly {
			if sha := assetSHA[e.Phone.ID]; sha != "" {
				phoneBySHA[sha] = append(phoneBySHA[sha], i)
			}
		}
	}
	for _, idx := range phoneBySHA {
		sort.Slice(idx, func(i, j int) bool { return out[idx[i]].Phone.ID < out[idx[j]].Phone.ID })
	}

	for i := range arch {
		a := &arch[i]
		if onServer[a.SHA256] && a.SHA256 != "" {
			continue
		}
		if _, ok := serverFiles[a.RestoredPath]; ok && a.RestoredPath != "" {
			continue
		}
		if idx := phoneBySHA[a.SHA256]; a.SHA256 != "" && len(idx) > 0 {
			out[idx[0]].Archive = a
			phoneBySHA[a.SHA256] = idx[1:]
			continue
		}
		out = append(out, Entry{State: Archived, Archive: a, SHA256: a.SHA256})
	}
	sort.Slice(out, func(i, j int) bool { return lessEntry(out[i], out[j]) })
	return out
}

// MarkFavorites sets Favorite on the server files and archived items of the
// timeline that the drive's markers name: by hash when it is known, else by
// path and size.
func MarkFavorites(es []Entry, marks []favorites.Marker) {
	for _, e := range es {
		if e.Server != nil {
			e.Server.Favorite = favorites.Starred(marks, e.Server.Path, e.Server.Size, e.SHA256)
		}
		if a := e.Archive; a != nil {
			a.Favorite = favorites.Starred(marks, a.OriginalPath, a.Size, a.SHA256)
		}
	}
}

// canonicalArchived copies the items sorted by ID, one per ID.
func canonicalArchived(in []photo.Archived) []photo.Archived {
	out := append([]photo.Archived(nil), in...)
	sort.Slice(out, func(i, j int) bool {
		a, b := out[i], out[j]
		switch {
		case a.ID != b.ID:
			return a.ID < b.ID
		case a.SHA256 != b.SHA256:
			return a.SHA256 < b.SHA256
		case a.OriginalPath != b.OriginalPath:
			return a.OriginalPath < b.OriginalPath
		case a.RestoredPath != b.RestoredPath:
			return a.RestoredPath < b.RestoredPath
		case a.Name != b.Name:
			return a.Name < b.Name
		case a.Size != b.Size:
			return a.Size < b.Size
		case !a.Taken.Equal(b.Taken):
			return a.Taken.Before(b.Taken)
		case a.Kind != b.Kind:
			return a.Kind < b.Kind
		}
		return !a.Favorite && b.Favorite
	})
	n := 0
	for i, a := range out {
		if i == 0 || a.ID != out[n-1].ID {
			out[n] = a
			n++
		}
	}
	return out[:n]
}

func absDur(d time.Duration) time.Duration {
	if d < 0 {
		return -d
	}
	return d
}

// canonicalAssets copies the assets sorted by ID, keeping the first of each ID
// by a total order, so that the result does not depend on the input's order.
func canonicalAssets(in []photo.Asset) []photo.Asset {
	out := append([]photo.Asset(nil), in...)
	sort.Slice(out, func(i, j int) bool {
		a, b := out[i], out[j]
		switch {
		case a.ID != b.ID:
			return a.ID < b.ID
		case a.Name != b.Name:
			return a.Name < b.Name
		case a.Path != b.Path:
			return a.Path < b.Path
		case a.Size != b.Size:
			return a.Size < b.Size
		case !a.Taken.Equal(b.Taken):
			return a.Taken.Before(b.Taken)
		}
		return a.Kind < b.Kind
	})
	n := 0
	for i, a := range out {
		if i == 0 || a.ID != out[n-1].ID {
			out[n] = a
			n++
		}
	}
	return out[:n]
}

// canonicalFiles is canonicalAssets for server files, by Path.
func canonicalFiles(in []photo.File) []photo.File {
	out := append([]photo.File(nil), in...)
	sort.Slice(out, func(i, j int) bool {
		a, b := out[i], out[j]
		switch {
		case a.Path != b.Path:
			return a.Path < b.Path
		case a.Name != b.Name:
			return a.Name < b.Name
		case a.Size != b.Size:
			return a.Size < b.Size
		case !a.ModTime.Equal(b.ModTime):
			return a.ModTime.Before(b.ModTime)
		case a.ETag != b.ETag:
			return a.ETag < b.ETag
		case a.Mime != b.Mime:
			return a.Mime < b.Mime
		case a.Kind != b.Kind:
			return a.Kind < b.Kind
		}
		return !a.Favorite && b.Favorite
	})
	n := 0
	for i, f := range out {
		if i == 0 || f.Path != out[n-1].Path {
			out[n] = f
			n++
		}
	}
	return out[:n]
}

func lessPair(a, b index.Pair) bool {
	switch {
	case a.AssetID != b.AssetID:
		return a.AssetID < b.AssetID
	case a.ServerPath != b.ServerPath:
		return a.ServerPath < b.ServerPath
	case a.Size != b.Size:
		return a.Size < b.Size
	case a.ETag != b.ETag:
		return a.ETag < b.ETag
	case a.SHA256 != b.SHA256:
		return a.SHA256 < b.SHA256
	}
	return a.SyncedAt.Before(b.SyncedAt)
}

func sortKey(e Entry) (when time.Time, name, path, id string) {
	if e.Phone != nil {
		when, name, id = e.Phone.Taken, e.Phone.Name, e.Phone.ID
	}
	if e.Server != nil {
		path = e.Server.Path
		if e.Phone == nil {
			when, name = e.Server.ModTime, e.Server.Name
		}
	}
	if e.Phone == nil && e.Server == nil && e.Archive != nil {
		when, name, path, id = e.Archive.Taken, e.Archive.Name, e.Archive.OriginalPath, e.Archive.ID
	}
	return
}

// lessEntry orders newest first, then by name, server path and asset ID.
func lessEntry(a, b Entry) bool {
	at, an, ap, aid := sortKey(a)
	bt, bn, bp, bid := sortKey(b)
	switch {
	case !at.Equal(bt):
		return at.After(bt)
	case an != bn:
		return an < bn
	case ap != bp:
		return ap < bp
	}
	return aid < bid
}
