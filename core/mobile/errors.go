package mobile

import (
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
	"sync"

	"github.com/odrazdotxyz/ogram/core/errcode"
)

// Error is every error the bridge returns. Error() is JSON:
// {"code":"...","message":"..."}; the app shows a message per code. The
// message never holds a secret the core knows.
type Error struct {
	Code    string
	Message string
}

func (e *Error) Error() string {
	raw, _ := json.Marshal(map[string]string{"code": e.Code, "message": e.Message})
	return string(raw)
}

// minSecret is the shortest value treated as a secret: shorter ones would
// blank out ordinary words.
const minSecret = 4

// redactor remembers the secrets that pass through the core.
type redactor struct {
	mu   sync.Mutex
	vals map[string]bool
}

func (r *redactor) add(vals ...string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.vals == nil {
		r.vals = map[string]bool{}
	}
	for _, v := range vals {
		if len(v) >= minSecret {
			r.vals[v] = true
		}
	}
}

// addBlob remembers a secret value and, if it is JSON (a pending login), the
// strings inside it.
func (r *redactor) addBlob(v []byte) {
	r.add(string(v))
	var any interface{}
	if json.Unmarshal(v, &any) == nil {
		r.addLeaves(any)
	}
}

func (r *redactor) addLeaves(v interface{}) {
	switch t := v.(type) {
	case string:
		r.add(t)
		if inner := []byte(t); json.Valid(inner) {
			var any interface{}
			if json.Unmarshal(inner, &any) == nil {
				r.addLeaves(any)
			}
		}
	case map[string]interface{}:
		for _, x := range t {
			r.addLeaves(x)
		}
	case []interface{}:
		for _, x := range t {
			r.addLeaves(x)
		}
	}
}

var userInfo = regexp.MustCompile(`([A-Za-z][A-Za-z0-9+.-]*://)[^/@\s]*@`)

// scrub removes the known secrets and any user:password@ of a URL.
func (r *redactor) scrub(msg string) string {
	msg = userInfo.ReplaceAllString(msg, "$1")
	r.mu.Lock()
	vals := make([]string, 0, len(r.vals))
	for v := range r.vals {
		vals = append(vals, v)
	}
	r.mu.Unlock()
	sort.Slice(vals, func(i, j int) bool { return len(vals[i]) > len(vals[j]) }) // longest first
	for _, v := range vals {
		msg = strings.ReplaceAll(msg, v, "[secret]")
	}
	return msg
}

// wrap turns err into an *Error with a code and a scrubbed message.
func (c *Core) wrap(err error) error {
	if err == nil {
		return nil
	}
	var e *Error
	if errors.As(err, &e) {
		return &Error{Code: e.Code, Message: c.secrets().scrub(e.Message)}
	}
	return &Error{Code: errcode.Of(err), Message: c.secrets().scrub(err.Error())}
}

func (c *Core) secrets() *redactor {
	if c.red == nil {
		return &redactor{}
	}
	return c.red
}

// recover turns a panic into an error of code "other": a panic must never
// stop the app.
func (c *Core) recover(err *error) {
	if r := recover(); r != nil {
		*err = &Error{Code: errcode.Other, Message: c.secrets().scrub(fmt.Sprintf("internal error: %v", r))}
	}
}
