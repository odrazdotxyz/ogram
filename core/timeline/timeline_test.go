package timeline

import (
	"fmt"
	"math/rand"
	"reflect"
	"testing"
	"time"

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
	if e.Phone != nil {
		return e.Phone.Taken
	}
	return e.Server.ModTime
}
