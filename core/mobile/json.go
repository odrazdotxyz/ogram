package mobile

import (
	"encoding/json"
	"fmt"
	"time"

	archive "github.com/odrazdotxyz/archive-companion"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/ogram/core/backup"
	"github.com/odrazdotxyz/ogram/core/connect"
	"github.com/odrazdotxyz/ogram/core/index"
	"github.com/odrazdotxyz/ogram/core/photo"
	"github.com/odrazdotxyz/ogram/core/timeline"
	"github.com/odrazdotxyz/ogram/core/trash"
)

// The JSON contract with the app: camelCase names, times in RFC 3339 UTC ("" when
// unknown), sizes in bytes.

func ts(t time.Time) string {
	if t.IsZero() {
		return ""
	}
	return t.UTC().Format(time.RFC3339)
}

func parseTime(s string) (time.Time, error) {
	if s == "" {
		return time.Time{}, nil
	}
	return time.Parse(time.RFC3339, s)
}

type assetJSON struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Path   string `json:"path,omitempty"`
	Folder string `json:"folder"`
	Size   int64  `json:"size"`
	Taken  string `json:"taken"`
	Kind   string `json:"kind"`
}

func (a assetJSON) asset() (photo.Asset, error) {
	taken, err := parseTime(a.Taken)
	if err != nil {
		return photo.Asset{}, fmt.Errorf("mobile: asset %q: bad time %q: %w", a.ID, a.Taken, odraz.ErrInvalidPath)
	}
	kind := photo.Kind(a.Kind)
	if kind != photo.Image && kind != photo.Video {
		return photo.Asset{}, fmt.Errorf("mobile: asset %q: kind %q: %w", a.ID, a.Kind, odraz.ErrInvalidPath)
	}
	if a.ID == "" || a.Size < 0 {
		return photo.Asset{}, fmt.Errorf("mobile: an asset needs an id and a size: %w", odraz.ErrInvalidPath)
	}
	return photo.Asset{ID: a.ID, Name: a.Name, Path: a.Path, Folder: a.Folder, Size: a.Size, Taken: taken, Kind: kind}, nil
}

func encodeAsset(a photo.Asset) assetJSON {
	return assetJSON{ID: a.ID, Name: a.Name, Path: a.Path, Folder: a.Folder, Size: a.Size, Taken: ts(a.Taken), Kind: string(a.Kind)}
}

func decodeAsset(raw string) (photo.Asset, error) {
	var a assetJSON
	if err := json.Unmarshal([]byte(raw), &a); err != nil {
		return photo.Asset{}, fmt.Errorf("mobile: bad asset JSON: %w", odraz.ErrInvalidPath)
	}
	return a.asset()
}

func decodeAssets(raw string) ([]photo.Asset, error) {
	var in []assetJSON
	if err := json.Unmarshal([]byte(raw), &in); err != nil {
		return nil, fmt.Errorf("mobile: bad asset list JSON: %w", odraz.ErrInvalidPath)
	}
	out := make([]photo.Asset, 0, len(in))
	for _, a := range in {
		if x, err := a.asset(); err == nil { // a bad item is skipped, not fatal
			out = append(out, x)
		}
	}
	return out, nil
}

type fileJSON struct {
	Path     string `json:"path"`
	Name     string `json:"name"`
	Mime     string `json:"mime"`
	ETag     string `json:"etag"`
	Size     int64  `json:"size"`
	ModTime  string `json:"modTime"`
	Kind     string `json:"kind"`
	Favorite bool   `json:"favorite"`
}

type archivedJSON struct {
	ID           string `json:"id"`
	Name         string `json:"name"`
	OriginalPath string `json:"originalPath"`
	RestoredPath string `json:"restoredPath"`
	SHA256       string `json:"sha256"`
	Size         int64  `json:"size"`
	Taken        string `json:"taken"`
	Kind         string `json:"kind"`
	Favorite     bool   `json:"favorite"`
}

type entryJSON struct {
	State     string        `json:"state"`
	Phone     *assetJSON    `json:"phone"`
	Server    *fileJSON     `json:"server"`
	Archive   *archivedJSON `json:"archive"`
	Confirmed bool          `json:"confirmed"`
	SHA256    string        `json:"sha256"`
}

type timelineJSON struct {
	Entries []entryJSON `json:"entries"`
	Partial bool        `json:"partial"`
}

func encodeTimeline(es []timeline.Entry, partial bool) timelineJSON {
	out := timelineJSON{Entries: make([]entryJSON, 0, len(es)), Partial: partial}
	for _, e := range es {
		j := entryJSON{State: string(e.State), Confirmed: e.Confirmed, SHA256: e.SHA256}
		if e.Phone != nil {
			a := encodeAsset(*e.Phone)
			j.Phone = &a
		}
		if f := e.Server; f != nil {
			j.Server = &fileJSON{Path: f.Path, Name: f.Name, Mime: f.Mime, ETag: f.ETag, Size: f.Size,
				ModTime: ts(f.ModTime), Kind: string(f.Kind), Favorite: f.Favorite}
		}
		if a := e.Archive; a != nil {
			j.Archive = &archivedJSON{ID: a.ID, Name: a.Name, OriginalPath: a.OriginalPath, RestoredPath: a.RestoredPath,
				SHA256: a.SHA256, Size: a.Size, Taken: ts(a.Taken), Kind: string(a.Kind), Favorite: a.Favorite}
		}
		out.Entries = append(out.Entries, j)
	}
	return out
}

type backupJSON struct {
	ServerPath string `json:"serverPath"`
	SHA256     string `json:"sha256"`
	ETag       string `json:"etag"`
	Size       int64  `json:"size"`
	Skipped    bool   `json:"skipped"`
	Renamed    bool   `json:"renamed"`
}

func encodeBackup(r backup.Result) backupJSON {
	return backupJSON{ServerPath: r.ServerPath, SHA256: r.SHA256, ETag: r.ETag, Size: r.Size, Skipped: r.Skipped, Renamed: r.Renamed}
}

// serverJSON leaves out the account's configuration (it is the core's).
type serverJSON struct {
	Adapter string `json:"adapter"`
	URL     string `json:"url"`
	Label   string `json:"label"`
	Method  string `json:"method"`
	DriveID string `json:"driveId"`
	OwnerID string `json:"ownerId"`
}

func encodeServer(s connect.Server) serverJSON {
	return serverJSON{Adapter: s.Adapter, URL: s.URL, Label: s.Label, Method: s.Method, DriveID: s.DriveID, OwnerID: s.OwnerID}
}

type statusJSON struct {
	Started  string `json:"started"`
	Ended    string `json:"ended"`
	Uploaded int    `json:"uploaded"`
	Skipped  int    `json:"skipped"`
	Failed   int    `json:"failed"`
	Left     int    `json:"left"`
	Stopped  string `json:"stopped"`
}

func encodeStatus(s index.Status) statusJSON {
	return statusJSON{Started: ts(s.Started), Ended: ts(s.Ended), Uploaded: s.Uploaded, Skipped: s.Skipped,
		Failed: s.Failed, Left: s.Left, Stopped: s.Stopped}
}

type trashJSON struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Folder  string `json:"folder"`
	SHA256  string `json:"sha256"`
	Size    int64  `json:"size"`
	Taken   string `json:"taken"`
	Deleted string `json:"deleted"`
	Kind    string `json:"kind"`
}

func encodeTrashItem(it trash.Item) trashJSON {
	return trashJSON{ID: it.ID, Name: it.Name, Folder: it.Folder, SHA256: it.SHA256, Size: it.Size,
		Taken: ts(it.Taken), Deleted: ts(it.Deleted), Kind: string(it.Kind)}
}

func encodeTrash(items []trash.Item) []trashJSON {
	out := make([]trashJSON, 0, len(items))
	for _, it := range items {
		out = append(out, encodeTrashItem(it))
	}
	return out
}

type recordJSON struct {
	ID           string `json:"id"`
	Name         string `json:"name"`
	OriginalPath string `json:"originalPath"`
	Size         int64  `json:"size"`
	Mime         string `json:"mime"`
	SHA256       string `json:"sha256"`
	Taken        string `json:"taken"`
	ModTime      string `json:"modTime"`
	ArchivedAt   string `json:"archivedAt"`
	Width        int    `json:"width"`
	Height       int    `json:"height"`
	RestoredPath string `json:"restoredPath"`
	OnDrive      bool   `json:"onDrive"`
}

type archiveJSON struct {
	Items     []recordJSON `json:"items"`
	Truncated bool         `json:"truncated"`
	Problems  int          `json:"problems"`
}

func encodeRecord(r archive.Record, onDrive bool) recordJSON {
	j := recordJSON{ID: r.ID, Name: baseName(r.OriginalPath), OriginalPath: r.OriginalPath, Size: r.Size, Mime: r.Mime,
		SHA256: r.SHA256, ModTime: ts(r.ModTime), ArchivedAt: ts(r.ArchivedAt), Width: r.Width, Height: r.Height, OnDrive: onDrive}
	if r.TakenAt != nil {
		j.Taken = ts(*r.TakenAt)
	}
	if r.Restored != nil {
		j.RestoredPath = r.Restored.Path
	}
	return j
}

func encodeArchive(recs []archive.Record, onDrive map[string]bool, truncated bool, problems int) archiveJSON {
	out := archiveJSON{Items: make([]recordJSON, 0, len(recs)), Truncated: truncated, Problems: problems}
	for _, r := range recs {
		out.Items = append(out.Items, encodeRecord(r, onDrive[r.ID]))
	}
	return out
}

type folderJSON struct {
	Name string `json:"name"`
	Path string `json:"path"`
}

func encodeFolders(es []files.Entry) []folderJSON {
	out := make([]folderJSON, 0, len(es))
	for _, e := range es {
		out = append(out, folderJSON{Name: e.Name, Path: e.Path})
	}
	return out
}

func baseName(p string) string {
	for i := len(p) - 1; i >= 0; i-- {
		if p[i] == '/' {
			return p[i+1:]
		}
	}
	return p
}

func toJSON(v any) (string, error) {
	raw, err := json.Marshal(v)
	return string(raw), err
}
