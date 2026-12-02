package connect

import (
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/odrazdotxyz/archive-companion/fakefs"
	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/files"
	"github.com/odrazdotxyz/ogram/core/internal/testdav"
)

// fakeIdP is an OIDC provider that issues "tok-1" for a code whose PKCE
// verifier matches.
type fakeIdP struct {
	srv       *httptest.Server
	mu        sync.Mutex
	challenge map[string]string // code -> challenge
}

func newIdP(t *testing.T) *fakeIdP {
	f := &fakeIdP{challenge: map[string]string{}}
	mux := http.NewServeMux()
	mux.HandleFunc("/.well-known/openid-configuration", func(w http.ResponseWriter, r *http.Request) {
		json.NewEncoder(w).Encode(map[string]string{"issuer": f.srv.URL,
			"authorization_endpoint": f.srv.URL + "/authorize", "token_endpoint": f.srv.URL + "/token"})
	})
	mux.HandleFunc("/token", func(w http.ResponseWriter, r *http.Request) {
		r.ParseForm()
		f.mu.Lock()
		want := f.challenge[r.Form.Get("code")]
		f.mu.Unlock()
		sum := sha256.Sum256([]byte(r.Form.Get("code_verifier")))
		if want == "" || base64.RawURLEncoding.EncodeToString(sum[:]) != want {
			w.WriteHeader(http.StatusBadRequest)
			json.NewEncoder(w).Encode(map[string]string{"error": "invalid_grant"})
			return
		}
		json.NewEncoder(w).Encode(map[string]any{"access_token": "tok-1", "refresh_token": "ref-1", "expires_in": 3600, "token_type": "Bearer"})
	})
	f.srv = httptest.NewServer(mux)
	t.Cleanup(f.srv.Close)
	testdav.Add(&testdav.Server{URL: f.srv.URL, Token: "tok-1",
		Drives: []files.Drive{{ID: "home", Kind: files.DrivePersonal, OwnerID: "alice"}}, FS: map[string]files.FS{"home": fakefs.New()}})
	return f
}

// login plays the browser: it signs in and returns the redirect with a code.
func (f *fakeIdP) login(t *testing.T, authURL string) string {
	u, err := url.Parse(authURL)
	if err != nil {
		t.Fatal(err)
	}
	q := u.Query()
	code := "code-" + q.Get("state")[:6]
	f.mu.Lock()
	f.challenge[code] = q.Get("code_challenge")
	f.mu.Unlock()
	return q.Get("redirect_uri") + "?code=" + code + "&state=" + url.QueryEscape(q.Get("state"))
}

const redirect = "xyz.odraz.test:/oauth2redirect"

func TestOIDCSurvivesARestart(t *testing.T) {
	idp := newIdP(t)
	dir := t.TempDir()
	store := accounts.NewMemoryStore()
	authURL, err := BeginOIDC(ctx, store, testdav.Name, idp.srv.URL, "ogram-test", redirect)
	if err != nil {
		t.Fatal(err)
	}
	callback := idp.login(t, authURL)
	b, err := Load(dir) // the app was killed and started again
	if err != nil {
		t.Fatal(err)
	}
	srv, err := CompleteOIDC(ctx, b, store, callback)
	if err != nil {
		t.Fatal(err)
	}
	if srv.URL != idp.srv.URL || srv.Config[accounts.ConfigOIDCClientID] != "ogram-test" || srv.Method != "oidc" {
		t.Fatalf("server = %+v", srv)
	}
	if tok, err := store.Get(ctx, ServerID, accounts.SecretAccessToken); err != nil || string(tok) != "tok-1" {
		t.Fatalf("token: %q %v", tok, err)
	}
	if _, err := store.Get(ctx, PendingID, "oidc"); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatal("the pending session stayed")
	}
	if _, _, err := OpenServer(ctx, b, store); err != nil {
		t.Fatalf("OpenServer: %v", err)
	}
	assertNoSecretFiles(t, dir, "tok-1", "ref-1")
}

func TestOIDCWrongStateIsRefused(t *testing.T) {
	idp := newIdP(t)
	b, store, _ := setup(t, "https://unused-oidc.example")
	authURL, err := BeginOIDC(ctx, store, testdav.Name, idp.srv.URL, "ogram-test", redirect)
	if err != nil {
		t.Fatal(err)
	}
	good := idp.login(t, authURL)
	bad := strings.Replace(good, "state=", "state=x", 1)
	if _, err := CompleteOIDC(ctx, b, store, bad); !errors.Is(err, odraz.ErrAuth) {
		t.Fatalf("err = %v", err)
	}
	if _, err := CompleteOIDC(ctx, b, store, good); err != nil {
		t.Fatalf("the right callback after a wrong one: %v", err)
	}
}

func TestOIDCSecondBeginReplacesTheFirst(t *testing.T) {
	idp := newIdP(t)
	b, store, _ := setup(t, "https://unused-oidc2.example")
	first, _ := BeginOIDC(ctx, store, testdav.Name, idp.srv.URL, "ogram-test", redirect)
	second, err := BeginOIDC(ctx, store, testdav.Name, idp.srv.URL, "ogram-test", redirect)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := CompleteOIDC(ctx, b, store, idp.login(t, first)); !errors.Is(err, odraz.ErrAuth) {
		t.Fatalf("first session's callback: %v", err)
	}
	if _, err := CompleteOIDC(ctx, b, store, idp.login(t, second)); err != nil {
		t.Fatal(err)
	}
}

func TestBeginWithAServerIsRefused(t *testing.T) {
	idp := newIdP(t)
	b, store, _ := setup(t, "https://f.example")
	if _, err := ConnectForm(ctx, b, store, testdav.Name, "basic", values("https://f.example", "right")); err != nil {
		t.Fatal(err)
	}
	authURL, err := BeginOIDC(ctx, store, testdav.Name, idp.srv.URL, "ogram-test", redirect)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := CompleteOIDC(ctx, b, store, idp.login(t, authURL)); !errors.Is(err, odraz.ErrExists) {
		t.Fatalf("err = %v", err)
	}
	if pw, _ := store.Get(ctx, ServerID, accounts.SecretPassword); string(pw) != "right" {
		t.Fatal("the connected server's secrets were touched")
	}
}

// fakeNextcloud answers 404 to the first polls and then hands over an app password.
func fakeNextcloud(t *testing.T, pending int) *httptest.Server {
	var srv *httptest.Server
	var mu sync.Mutex
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/index.php/login/v2":
			json.NewEncoder(w).Encode(map[string]any{"login": srv.URL + "/login/v2/flow/abc",
				"poll": map[string]string{"token": "poll-token-123", "endpoint": srv.URL + "/login/v2/poll"}})
		case "/login/v2/poll":
			mu.Lock()
			defer mu.Unlock()
			if pending > 0 {
				pending--
				w.WriteHeader(http.StatusNotFound)
				return
			}
			json.NewEncoder(w).Encode(map[string]string{"server": srv.URL, "loginName": "alice", "appPassword": "app-pw-xyz"})
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	t.Cleanup(srv.Close)
	testdav.Add(&testdav.Server{URL: srv.URL, Password: "app-pw-xyz",
		Drives: []files.Drive{{ID: "home", Kind: files.DrivePersonal, OwnerID: "alice"}}, FS: map[string]files.FS{}})
	return srv
}

func useTestdavForNextcloud(t *testing.T) {
	a, m := nextcloudAdapter, nextcloudMethod
	nextcloudAdapter, nextcloudMethod = testdav.Name, "basic"
	t.Cleanup(func() { nextcloudAdapter, nextcloudMethod = a, m })
}

func TestNextcloudFlowPollsToTheEnd(t *testing.T) {
	useTestdavForNextcloud(t)
	nc := fakeNextcloud(t, 2)
	b, store, dir := setup(t, "https://unused-nc.example")
	loginURL, err := BeginNextcloud(ctx, store, nc.URL, "ogram test")
	if err != nil || !strings.HasPrefix(loginURL, nc.URL) {
		t.Fatalf("Begin: %q %v", loginURL, err)
	}
	for i := 0; i < 2; i++ {
		if done, _, err := PollNextcloud(ctx, b, store); done || err != nil {
			t.Fatalf("poll %d: %v %v", i, done, err)
		}
	}
	done, srv, err := PollNextcloud(ctx, b, store)
	if !done || err != nil || srv.URL != nc.URL {
		t.Fatalf("last poll: %v %+v %v", done, srv, err)
	}
	if _, err := store.Get(ctx, PendingID, "nextcloud"); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatal("the pending flow stayed")
	}
	assertNoSecretFiles(t, dir, "app-pw-xyz", "poll-token-123")
}

func TestNextcloudFlowExpires(t *testing.T) {
	useTestdavForNextcloud(t)
	nc := fakeNextcloud(t, 100)
	b, store, _ := setup(t, "https://unused-nc2.example")
	if _, err := BeginNextcloud(ctx, store, nc.URL, "ogram test"); err != nil {
		t.Fatal(err)
	}
	old := now
	now = func() time.Time { return time.Now().Add(21 * time.Minute) }
	t.Cleanup(func() { now = old })
	if _, _, err := PollNextcloud(ctx, b, store); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatalf("err = %v", err)
	}
	if _, err := store.Get(ctx, PendingID, "nextcloud"); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatal("the expired flow stayed")
	}
}

func TestCancelLogin(t *testing.T) {
	useTestdavForNextcloud(t)
	idp, nc := newIdP(t), fakeNextcloud(t, 0)
	store := accounts.NewMemoryStore()
	BeginOIDC(ctx, store, testdav.Name, idp.srv.URL, "ogram-test", redirect)
	BeginNextcloud(ctx, store, nc.URL, "ogram test")
	if err := CancelLogin(ctx, store); err != nil {
		t.Fatal(err)
	}
	for _, k := range []string{"oidc", "nextcloud"} {
		if _, err := store.Get(ctx, PendingID, k); !errors.Is(err, odraz.ErrNotFound) {
			t.Errorf("%s stayed", k)
		}
	}
}

func TestNextcloudConnectFailureEndsTheLogin(t *testing.T) {
	useTestdavForNextcloud(t)
	nc := fakeNextcloud(t, 0)
	srv := &testdav.Server{URL: nc.URL, Password: "something-else", // the app password will not work
		Drives: []files.Drive{{ID: "home", Kind: files.DrivePersonal, OwnerID: "alice"}}, FS: map[string]files.FS{}}
	testdav.Add(srv)
	b, store, _ := setup(t, "https://unused-nc3.example")
	if _, err := BeginNextcloud(ctx, store, nc.URL, "ogram test"); err != nil {
		t.Fatal(err)
	}
	if _, _, err := PollNextcloud(ctx, b, store); !errors.Is(err, odraz.ErrAuth) {
		t.Fatalf("first poll: %v", err)
	}
	if _, _, err := PollNextcloud(ctx, b, store); !errors.Is(err, odraz.ErrNotFound) {
		t.Fatalf("the failed login still waits: %v", err)
	}
}

func TestOIDCServerURLIsCleaned(t *testing.T) {
	idp := newIdP(t)
	store := accounts.NewMemoryStore()
	b, err := Load(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	authURL, err := BeginOIDC(ctx, store, testdav.Name, "  "+idp.srv.URL+"/  ", "ogram-test", redirect)
	if err != nil {
		t.Fatal(err)
	}
	srv, err := CompleteOIDC(ctx, b, store, idp.login(t, authURL))
	if err != nil || srv.URL != idp.srv.URL {
		t.Fatalf("server = %+v %v", srv, err)
	}
	for _, bad := range []string{"cloud.example.org", "ftp://cloud.example.org", "https://alice:pw@cloud.example.org", "https://"} {
		if _, err := BeginOIDC(ctx, store, testdav.Name, bad, "ogram-test", redirect); !errors.Is(err, odraz.ErrInvalidPath) {
			t.Errorf("%q: %v", bad, err)
		}
	}
}
