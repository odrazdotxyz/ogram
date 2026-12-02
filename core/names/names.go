// Package names makes file names safe for a server and numbers them when the
// name is taken: "name (2).ext".
package names

import (
	"fmt"
	"path"
	"strings"
	"unicode"
	"unicode/utf8"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
)

const (
	// MaxName is the most bytes of a file name on the server.
	MaxName = 200
	// MaxNumber is the highest "name (N).ext" a caller should try.
	MaxNumber = 99
	maxExt    = 16 // a longer "extension" is part of the name
)

// Safe returns the base name of name without control characters, split
// into stem and extension. Empty, "." and ".." are ErrInvalidPath.
func Safe(name string) (stem, ext string, err error) {
	if i := strings.LastIndexAny(name, `/\`); i >= 0 {
		name = name[i+1:]
	}
	name = strings.ToValidUTF8(name, "")
	name = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return -1
		}
		return r
	}, name)
	name = strings.TrimSpace(name)
	if name == "" || name == "." || name == ".." {
		return "", "", fmt.Errorf("names: %q is not a usable file name: %w", name, odraz.ErrInvalidPath)
	}
	ext = path.Ext(name)
	if ext == name || len(ext) > maxExt {
		ext = ""
	}
	return strings.TrimSuffix(name, ext), ext, nil
}

// Numbered is stem+ext for n == 1 and "stem (n)ext" after, cut to MaxName
// bytes by shortening the stem on a character boundary.
func Numbered(stem, ext string, n int) string {
	suffix := ext
	if n > 1 {
		suffix = fmt.Sprintf(" (%d)%s", n, ext)
	}
	room := MaxName - len(suffix)
	for len(stem) > room {
		_, size := utf8.DecodeLastRuneInString(stem)
		stem = stem[:len(stem)-size]
	}
	return stem + suffix
}
