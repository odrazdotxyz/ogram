// Package core is the root of ogram's Go core: the phone app's logic (the
// index of which phone picture is which server file, the merged timeline,
// reading the server's photos and thumbnails, backing phone files up), built on
// the Odraz Go SDK and the archive-companion library. It is pure Go, so that
// gomobile can bind it. Nothing in this module reads the phone's media library:
// the app does that and passes lists and file paths in.
package core
