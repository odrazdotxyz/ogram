package errcode

import (
	"errors"
	"fmt"
	"net"
	"net/url"
	"os"
	"syscall"
	"testing"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
)

func TestOf(t *testing.T) {
	dial := &net.OpError{Op: "dial", Net: "tcp", Err: errors.New("no route to host")}
	cases := []struct {
		err  error
		want string
	}{
		{nil, ""},
		{fmt.Errorf("401: %w", odraz.ErrAuth), Auth},
		// A token refresh that failed for want of a network is wrapped in ErrAuth by the SDK: offline.
		{fmt.Errorf("%w: %w", odraz.ErrAuth, &url.Error{Op: "Post", URL: "https://idp/token", Err: dial}), Offline},
		{fmt.Errorf("%w: %w", odraz.ErrAuth, &net.DNSError{Err: "no such host", Name: "idp"}), Offline},
		{dial, Offline},
		{&os.PathError{Op: "write", Err: syscall.ENOSPC}, NoSpace},
		{fmt.Errorf("x: %w", syscall.ECONNREFUSED), Offline},
		{fmt.Errorf("x: %w", odraz.ErrNotFound), NotFound},
		{errors.New("?"), Other},
	}
	for _, c := range cases {
		if got := Of(c.err); got != c.want {
			t.Errorf("Of(%v) = %q, want %q", c.err, got, c.want)
		}
	}
}
