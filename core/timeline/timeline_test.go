package timeline

import (
	"fmt"
	"math/rand"
	"reflect"
	"testing"
	"time"

	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/favorites"
	"github.com/odrazdotxyz/ogram/core/index"
	"github.com/odrazdotxyz/ogram/core/photo"
)

var t0 = time.Date(2026, 11, 30, 10, 0, 0, 0, time.UTC)

func asset(id, name string, size int64, taken time.Time) photo.Asset {
	return photo.Asset{ID: id, Name: name, Path: "/local/" + id, Size: size, Taken: taken, Kind: photo.Image}
}

func file(path string, size int64, mod time.Time, etag string) photo.File {
	name := path[len(path)-len(baseName(path)):]
	return photo.File{Path: path, Name: name, Size: size, ModTime: mod, ETag: etag, Kind: photo.Image}
}

func baseName(p string) string {
	for i := len(p) - 1; i >= 0; i-- {
		if p[i] == '/' {
			return p[i+1:]
		}
	}
	return p
}

// find returns the entry holding the asset id or the server path.
func find(t *testing.T, es []Entry, key string) Entry {
	t.Helper()
	for _, e := range es {
		if (e.Phone != nil && e.Phone.ID == key) || (e.Server != nil && e.Server.Path == key) {
			return e
		}
	}
	t.Fatalf("%s not in %+v", key, es)
	return Entry{}
}

func TestKnownPairIsBothAndConfirmed(t *testing.T) {
	es := Merge(
		[]photo.Asset{asset("A", "IMG_1.jpg", 10, t0)},
		[]photo.File{file("/Photos/renamed.jpg", 10, t0.Add(time.Hour), "e1")},
		[]index.Pair{{AssetID: "A", ServerPath: "/Photos/renamed.jpg", SHA256: "ab12", ETag: "e1", Size: 10}},
	)
	if len(es) != 1 {
		t.Fatalf("%d entries: %+v", len(es), es)
	}
	e := es[0]
	if e.State != Both || !e.Confirmed || e.SHA256 != "ab12" || e.Phone.ID != "A" || e.Server.Path != "/Photos/renamed.jpg" {
		t.Fatalf("entry = %+v", e)
	}
}

func TestStalePairIsDropped(t *testing.T) {
	// The server file changed (other ETag and size): the sides are unpaired.
	es := Merge(
		[]photo.Asset{asset("A", "IMG_1.jpg", 10, t0)},
		[]photo.File{file("/Photos/IMG_1.jpg", 11, t0, "e2")},
		[]index.Pair{{AssetID: "A", ServerPath: "/Photos/IMG_1.jpg", SHA256: "ab12", ETag: "e1", Size: 10}},
	)
	if len(es) != 2 || find(t, es, "A").State != PhoneOnly || find(t, es, "/Photos/IMG_1.jpg").State != ServerOnly {
		t.Fatalf("entries = %+v", es)
	}
	// Only the ETag changed, the size is the same: rule 2 still guesses them a pair.
	es = Merge(
		[]photo.Asset{asset("A", "IMG_1.jpg", 10, t0)},
		[]photo.File{file("/Photos/IMG_1.jpg", 10, t0, "e2")},
		[]index.Pair{{AssetID: "A", ServerPath: "/Photos/IMG_1.jpg", SHA256: "ab12", ETag: "e1", Size: 10}},
	)
	if len(es) != 1 || es[0].State != Both || es[0].Confirmed || es[0].SHA256 != "" {
		t.Fatalf("entries = %+v", es)
	}
}

func TestSameNameAndSizeIsAGuess(t *testing.T) {
	es := Merge(
		[]photo.Asset{asset("A", "img_1.JPG", 10, t0), asset("B", "IMG_2.jpg", 10, t0)},
		[]photo.File{file("/P/IMG_1.jpg", 10, t0, "e"), file("/P/IMG_2.jpg", 20, t0, "e")},
		nil,
	)
	if e := find(t, es, "A"); e.State != Both || e.Confirmed || e.Server == nil || e.Server.Path != "/P/IMG_1.jpg" {
		t.Fatalf("A = %+v", e)
	}
	if e := find(t, es, "B"); e.State != PhoneOnly {
		t.Fatalf("B (other size) = %+v", e)
	}
	if e := find(t, es, "/P/IMG_2.jpg"); e.State != ServerOnly {
		t.Fatalf("server IMG_2 = %+v", e)
	}
	if len(es) != 3 {
		t.Fatalf("%d entries", len(es))
	}
}

func TestBurstPairsOneToOne(t *testing.T) {
	phone := []photo.Asset{asset("A", "IMG_1.jpg", 10, t0), asset("B", "IMG_1.jpg", 10, t0.Add(5*time.Minute))}
	es := Merge(phone, []photo.File{file("/P/IMG_1.jpg", 10, t0.Add(5*time.Minute), "e")}, nil)
	if e := find(t, es, "B"); e.State != Both || e.Server.Path != "/P/IMG_1.jpg" {
		t.Fatalf("B = %+v", e)
	}
	if e := find(t, es, "A"); e.State != PhoneOnly {
		t.Fatalf("A = %+v", e)
	}
	es = Merge(phone, []photo.File{
		file("/P/IMG_1.jpg", 10, t0.Add(5*time.Minute), "e"),
		file("/Q/IMG_1.jpg", 10, t0.Add(time.Minute), "e"),
	}, nil)
	a, b := find(t, es, "A"), find(t, es, "B")
	if a.State != Both || b.State != Both || a.Server.Path == b.Server.Path {
		t.Fatalf("A = %+v, B = %+v", a, b)
	}
	if b.Server.Path != "/P/IMG_1.jpg" || a.Server.Path != "/Q/IMG_1.jpg" {
		t.Fatalf("closest time first: A -> %s, B -> %s", a.Server.Path, b.Server.Path)
	}
	if len(es) != 2 {
		t.Fatalf("%d entries", len(es))
	}
}

func TestKnownPairWinsOverAGuess(t *testing.T) {
	// The server file is A's by the index; B has the same name and size and must not take it.
	es := Merge(
		[]photo.Asset{asset("A", "IMG_1.jpg", 10, t0), asset("B", "IMG_1.jpg", 10, t0.Add(time.Second))},
		[]photo.File{file("/P/IMG_1.jpg", 10, t0.Add(time.Second), "e")},
		[]index.Pair{{AssetID: "A", ServerPath: "/P/IMG_1.jpg", ETag: "e", Size: 10}},
	)
	if a := find(t, es, "A"); a.State != Both || !a.Confirmed {
		t.Fatalf("A = %+v", a)
	}
	if b := find(t, es, "B"); b.State != PhoneOnly {
		t.Fatalf("B = %+v", b)
	}
}

func TestPairForAMissingAssetIsIgnored(t *testing.T) {
	es := Merge(nil,
		[]photo.File{file("/P/IMG_1.jpg", 10, t0, "e")},
		[]index.Pair{{AssetID: "gone", ServerPath: "/P/IMG_1.jpg", ETag: "e", Size: 10}},
	)
	if len(es) != 1 || es[0].State != ServerOnly || es[0].Phone != nil || es[0].Confirmed {
		t.Fatalf("entries = %+v", es)
	}
}

func randomInput(r *rand.Rand) ([]photo.Asset, []photo.File, []index.Pair) {
	var phone []photo.Asset
	var server []photo.File
	var pairs []index.Pair
	for i := range 200 {
		name := fmt.Sprintf("IMG_%d.jpg", r.Intn(15))
		size := int64(r.Intn(3))
		when := t0.Add(time.Duration(r.Intn(40)) * time.Minute)
		switch r.Intn(3) {
		case 0:
			phone = append(phone, asset(fmt.Sprint("a", i), name, size, when))
		case 1:
			server = append(server, file(fmt.Sprintf("/d%d/%s", i, name), size, when, "e"))
		default:
			a := asset(fmt.Sprint("a", i), name, size, when)
			f := file(fmt.Sprintf("/d%d/%s", i, name), size, when, "e")
			phone, server = append(phone, a), append(server, f)
			if r.Intn(2) == 0 {
				pairs = append(pairs, index.Pair{AssetID: a.ID, ServerPath: f.Path, ETag: "e", Size: size, SHA256: "h"})
			}
		}
	}
	return phone, server, pairs
}

func TestOrderAndDeterminism(t *testing.T) {
	r := rand.New(rand.NewSource(1))
	phone, server, pairs := randomInput(r)
	want := Merge(phone, server, pairs)
	for i := 1; i < len(want); i++ {
		if when(want[i]).After(when(want[i-1])) {
			t.Fatalf("entry %d is newer than entry %d", i, i-1)
		}
	}
	seenServer := map[string]bool{}
	n := 0
	for _, e := range want {
		if e.Server != nil {
			if seenServer[e.Server.Path] {
				t.Fatalf("server file %s used twice", e.Server.Path)
			}
			seenServer[e.Server.Path] = true
		}
		if e.Phone != nil {
			n++
		}
	}
	if n != len(phone) || len(seenServer) != len(server) {
		t.Fatalf("lost pictures: %d/%d phone, %d/%d server", n, len(phone), len(seenServer), len(server))
	}
	for range 5 {
		r.Shuffle(len(phone), func(i, j int) { phone[i], phone[j] = phone[j], phone[i] })
		r.Shuffle(len(server), func(i, j int) { server[i], server[j] = server[j], server[i] })
		r.Shuffle(len(pairs), func(i, j int) { pairs[i], pairs[j] = pairs[j], pairs[i] })
		if got := Merge(phone, server, pairs); !reflect.DeepEqual(got, want) {
			t.Fatal("the result depends on the order of the input")
		}
	}
}

func when(e Entry) time.Time {
	switch {
	case e.Phone != nil:
		return e.Phone.Taken
	case e.Server != nil:
		return e.Server.ModTime
	}
	return e.Archive.Taken
}

func archived(id, sha string, taken time.Time) photo.Archived {
	return photo.Archived{ID: id, Name: id + ".jpg", OriginalPath: "/P/" + id + ".jpg", SHA256: sha, Size: 10, Taken: taken, Kind: photo.Image}
}

func findArchived(t *testing.T, es []Entry, id string) Entry {
	t.Helper()
	for _, e := range es {
		if e.Archive != nil && e.Archive.ID == id {
			return e
		}
	}
	t.Fatalf("archived %s not in %+v", id, es)
	return Entry{}
}

func TestArchivedAndStillOnThePhone(t *testing.T) {
	// A was uploaded (pair with its hash), then archived: the server file is gone.
	es := MergeAll(
		[]photo.Asset{asset("A", "IMG_1.jpg", 10, t0)},
		nil,
		[]photo.Archived{archived("r1", "aaa", t0)},
		[]index.Pair{{AssetID: "A", ServerPath: "/P/IMG_1.jpg", SHA256: "aaa", Size: 10}},
	)
	if len(es) != 1 {
		t.Fatalf("entries = %+v", es)
	}
	if e := es[0]; e.State != PhoneOnly || e.Phone.ID != "A" || e.Archive == nil || e.Archive.ID != "r1" {
		t.Fatalf("entry = %+v", e)
	}
}

func TestArchivedOnly(t *testing.T) {
	es := MergeAll([]photo.Asset{asset("A", "x.jpg", 1, t0.Add(time.Hour))}, nil,
		[]photo.Archived{archived("r1", "aaa", t0)}, nil)
	if len(es) != 2 || es[0].Phone == nil || es[1].State != Archived || es[1].Archive.ID != "r1" || es[1].Phone != nil || es[1].Server != nil {
		t.Fatalf("entries = %+v", es)
	}
}

func TestArchivedItemBackOnTheServerIsNotRepeated(t *testing.T) {
	// By hash: the server file is a known pair with the same hash.
	es := MergeAll(
		[]photo.Asset{asset("A", "IMG_1.jpg", 10, t0)},
		[]photo.File{file("/P/IMG_1.jpg", 10, t0, "e")},
		[]photo.Archived{archived("r1", "aaa", t0)},
		[]index.Pair{{AssetID: "A", ServerPath: "/P/IMG_1.jpg", SHA256: "aaa", ETag: "e", Size: 10}},
	)
	if len(es) != 1 || es[0].State != Both {
		t.Fatalf("by hash: %+v", es)
	}
	// By the restored path: the record says where it was restored and the file is there.
	r := archived("r2", "bbb", t0)
	r.RestoredPath = "/P/back.jpg"
	es = MergeAll(nil, []photo.File{file("/P/back.jpg", 10, t0, "e")}, []photo.Archived{r}, nil)
	if len(es) != 1 || es[0].State != ServerOnly {
		t.Fatalf("by path: %+v", es)
	}
	// Restored but the file is gone again: shown as archived.
	es = MergeAll(nil, nil, []photo.Archived{r}, nil)
	if len(es) != 1 || es[0].State != Archived {
		t.Fatalf("restored and gone: %+v", es)
	}
}

func TestMergeAllIsOrderIndependent(t *testing.T) {
	r := rand.New(rand.NewSource(2))
	phone, server, pairs := randomInput(r)
	var arch []photo.Archived
	for i := range 60 {
		sha := fmt.Sprint("h", r.Intn(30))
		arch = append(arch, archived(fmt.Sprint("r", i), sha, t0.Add(time.Duration(r.Intn(40))*time.Minute)))
	}
	for i := range pairs {
		pairs[i].SHA256 = fmt.Sprint("h", r.Intn(30))
	}
	want := MergeAll(phone, server, arch, pairs)
	for i := 1; i < len(want); i++ {
		if when(want[i]).After(when(want[i-1])) {
			t.Fatalf("entry %d is newer than entry %d", i, i-1)
		}
	}
	for range 5 {
		r.Shuffle(len(arch), func(i, j int) { arch[i], arch[j] = arch[j], arch[i] })
		r.Shuffle(len(phone), func(i, j int) { phone[i], phone[j] = phone[j], phone[i] })
		r.Shuffle(len(pairs), func(i, j int) { pairs[i], pairs[j] = pairs[j], pairs[i] })
		if got := MergeAll(phone, server, arch, pairs); !reflect.DeepEqual(got, want) {
			t.Fatal("the result depends on the order of the input")
		}
	}
	if !reflect.DeepEqual(MergeAll(phone, server, nil, pairs), Merge(phone, server, pairs)) {
		t.Fatal("MergeAll without an archive is not Merge")
	}
}

func TestMarkFavoritesByPathAndByHash(t *testing.T) {
	es := MergeAll(
		[]photo.Asset{asset("A", "IMG_1.jpg", 10, t0)},
		[]photo.File{file("/P/IMG_1.jpg", 10, t0, "e"), file("/P/other.jpg", 5, t0, "e"), file("/P/moved.jpg", 7, t0, "e")},
		[]photo.Archived{archived("r1", "ccc", t0)},
		[]index.Pair{{AssetID: "A", ServerPath: "/P/IMG_1.jpg", SHA256: "aaa", ETag: "e", Size: 10}},
	)
	marks := []favorites.Marker{
		{SHA256: "aaa", Path: "/Old/IMG_1.jpg", Size: 10}, // by hash, though it moved
		{SHA256: "bbb", Path: "/P/moved.jpg", Size: 7},    // by path and size
		{SHA256: "ccc", Path: "/P/r1.jpg", Size: 10},      // an archived item
	}
	MarkFavorites(es, marks)
	if !find(t, es, "A").Server.Favorite {
		t.Error("the paired picture (by hash) is not starred")
	}
	if !find(t, es, "/P/moved.jpg").Server.Favorite || find(t, es, "/P/other.jpg").Server.Favorite {
		t.Error("by path and size")
	}
	if !findArchived(t, es, "r1").Archive.Favorite {
		t.Error("the archived item is not starred")
	}
}
