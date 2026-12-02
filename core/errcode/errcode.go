// Package errcode names what went wrong with one short code, for the app (and
// for the sync's failure records): the app shows a message per code.
package errcode

import (
	"context"
	"errors"
	"net"
	"syscall"

	archive "github.com/odrazdotxyz/archive-companion"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/scaffold/manifest"
	"github.com/odrazdotxyz/ogram/core/library"
)

// Codes.
const (
	Cancelled   = "cancelled"
	Auth        = "auth"
	Proxy       = "proxy"
	Offline     = "offline"
	NoSpace     = "no_space"
	NotFound    = "not_found"
	Exists      = "exists"
	Changed     = "changed"
	Checksum    = "checksum"
	Invalid     = "invalid"
	Permission  = "permission"
	Unsupported = "unsupported"
	Manifest    = "manifest"
	Partial     = "partial"
	Other       = "other"
)

var sentinels = []struct {
	err  error
	code string
}{
	{odraz.ErrNotFound, NotFound},
	{odraz.ErrExists, Exists},
	{odraz.ErrChanged, Changed},
	{odraz.ErrChecksum, Checksum},
	{odraz.ErrInvalidPath, Invalid},
	{odraz.ErrPermission, Permission},
	{odraz.ErrUnsupported, Unsupported},
	{manifest.ErrUnreadable, Manifest},
	{archive.ErrManifest, Manifest},
	{library.ErrPartial, Partial},
	{odraz.ErrNotEmpty, Exists},
}

// Of returns the code of err ("" for nil). The first that matches wins:
// cancelled, auth, proxy, offline (a network error that carries none of the
// SDK's sentinels), no_space, then the sentinels, else other.
func Of(err error) string {
	switch {
	case err == nil:
		return ""
	case errors.Is(err, context.Canceled), errors.Is(err, context.DeadlineExceeded):
		return Cancelled
	case errors.Is(err, odraz.ErrAuth):
		return Auth
	case errors.Is(err, odraz.ErrBlockedByProxy):
		return Proxy
	}
	if errors.Is(err, syscall.ENOSPC) {
		return NoSpace
	}
	if errors.Is(err, syscall.ECONNREFUSED) || errors.Is(err, syscall.ENETUNREACH) || errors.Is(err, syscall.EHOSTUNREACH) ||
		errors.Is(err, syscall.ECONNRESET) || errors.Is(err, syscall.ETIMEDOUT) {
		return Offline
	}
	// A network error (net.OpError, url.Error, DNS); a bare syscall.Errno also
	// has the methods of net.Error, and is not one.
	var ne net.Error
	var errno syscall.Errno
	if errors.As(err, &ne) && !errors.As(err, &errno) && sentinel(err) == "" {
		return Offline
	}
	if c := sentinel(err); c != "" {
		return c
	}
	return Other
}

func sentinel(err error) string {
	for _, s := range sentinels {
		if errors.Is(err, s.err) {
			return s.code
		}
	}
	return ""
}
