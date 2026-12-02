// Package photo holds the plain types the core's packages share: a picture on
// the phone (Asset) and a picture on the server (File).
package photo

import "time"

// Kind says whether a picture is a still image or a video.
type Kind string

const (
	Image Kind = "image"
	Video Kind = "video"
)

// Asset is a picture on the phone, as the app read it from the phone's media
// library. Path is a local file the core can read (empty in a list, before the
// app exported it). Folder is its album or folder on the phone.
type Asset struct {
	ID, Name, Path, Folder string
	Size                   int64
	Taken                  time.Time
	Kind                   Kind
}

// File is a picture on the server. Favorite is not read from the server
// listing: the caller sets it from the drive's favorite markers
// (scaffold/favorites).
type File struct {
	Path, Name, Mime, ETag string
	Size                   int64
	ModTime                time.Time
	Kind                   Kind
	Favorite               bool
}

// Archived is an item of the archive (in S3, from the drive's record). Taken
// is when the picture was taken, else when the file was last changed.
// RestoredPath is where it was restored to, if it was. Favorite is set from
// the drive's markers.
type Archived struct {
	ID, Name, OriginalPath, SHA256, RestoredPath string
	Size                                         int64
	Taken                                        time.Time
	Kind                                         Kind
	Favorite                                     bool
}
