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
// library. Path is a local file the core can read.
type Asset struct {
	ID, Name, Path string
	Size           int64
	Taken          time.Time
	Kind           Kind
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
