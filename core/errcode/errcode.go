// Package errcode names what went wrong with one short code, for the app (and
// for the sync's failure records): the app shows a message per code.
package errcode

import (
	"context"
	"errors"
	"net"
	"net/url"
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
		// The SDK wraps a token refresh that failed for want of a network in
		// ErrAuth too: that is not a sign-in to redo.
		if transport(err) {
			return Offline
		}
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
	if transport(err) && sentinel(err) == "" {
		return Offline
	}
	if c := sentinel(err); c != "" {
		return c
	}
	return Other
}

// transport reports a network failure in err's chain: a net.OpError, a DNS
// error, a url.Error. A bare syscall.Errno also has the methods of net.Error,
// and is not one.
func transport(err error) bool {
	var op *net.OpError
	var dns *net.DNSError
	var ue *url.Error
	if errors.As(err, &op) || errors.As(err, &dns) {
		return true
	}
	if errors.As(err, &ue) {
		var errno syscall.Errno
		return !errors.As(ue.Err, &errno) || errors.Is(ue.Err, syscall.ECONNREFUSED)
	}
	var ne net.Error
	var errno syscall.Errno
	return errors.As(err, &ne) && !errors.As(err, &errno)
}

func sentinel(err error) string {
	for _, s := range sentinels {
		if errors.Is(err, s.err) {
			return s.code
		}
	}
	return ""
}
