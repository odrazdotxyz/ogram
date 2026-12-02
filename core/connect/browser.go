package connect

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	odraz "github.com/odrazdotxyz/odraz-go-sdk"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts"
	"github.com/odrazdotxyz/odraz-go-sdk/accounts/oidc"
	"github.com/odrazdotxyz/odraz-go-sdk/vendors/nextcloud"
)

// PendingID is the SecretStore account of a login in progress; its keys are
// "oidc" and "nextcloud". A pending login is a secret: whoever holds it can
// finish the login.
const PendingID = "pending"

const (
	keyOIDC      = "oidc"
	keyNextcloud = "nextcloud"
	// flowLifetime is how long Nextcloud keeps a login flow open.
	flowLifetime = 20 * time.Minute
)

// Test hooks.
var (
	now              = time.Now
	nextcloudAdapter = "nextcloud"
	nextcloudMethod  = "app-password"
)

type pendingOIDC struct {
	Adapter  string          `json:"adapter"`
	Server   string          `json:"server"`
	ClientID string          `json:"clientId"`
	Session  json.RawMessage `json:"session"`
}

type pendingFlow struct {
	Started time.Time       `json:"started"`
	Flow    json.RawMessage `json:"flow"`
}

// BeginOIDC starts a browser login to the server at serverURL for the adapter
// (OpenCloud: "opencloud"). The session is kept in store before the URL is
// returned, so the login survives the app being stopped while the user is in
// the browser; a second call replaces it.
func BeginOIDC(ctx context.Context, store accounts.SecretStore, adapter, serverURL, clientID, redirectURI string) (string, error) {
	serverURL, err := CleanURL(serverURL)
	if err != nil {
		return "", err
	}
	sess, err := oidc.Begin(ctx, nil, serverURL, oidc.Config{ClientID: clientID, RedirectURI: redirectURI})
	if err != nil {
		return "", err
	}
	raw, err := sess.Marshal()
	if err != nil {
		return "", err
	}
	p, err := json.Marshal(pendingOIDC{Adapter: adapter, Server: serverURL, ClientID: clientID, Session: raw})
	if err != nil {
		return "", err
	}
	if err := store.Put(ctx, PendingID, keyOIDC, p); err != nil {
		return "", err
	}
	return sess.AuthorizationURL, nil
}

// CompleteOIDC finishes the pending browser login with the address the
// browser returned. A callback of another attempt is ErrAuth and the pending
// session stays for the right one. A server already connected is ErrExists.
func CompleteOIDC(ctx context.Context, b *Book, store accounts.SecretStore, callbackURL string) (srv Server, err error) {
	raw, err := store.Get(ctx, PendingID, keyOIDC)
	if err != nil {
		return Server{}, fmt.Errorf("connect: no browser login is in progress: %w", odraz.ErrNotFound)
	}
	var p pendingOIDC
	if err := json.Unmarshal(raw, &p); err != nil {
		_ = deleteKey(ctx, store, keyOIDC)
		return Server{}, fmt.Errorf("connect: the pending login is damaged: %w", odraz.ErrNotFound)
	}
	sess, err := oidc.Resume(p.Session, nil)
	if err != nil {
		_ = deleteKey(ctx, store, keyOIDC)
		return Server{}, fmt.Errorf("connect: the pending login is damaged: %w", odraz.ErrNotFound)
	}
	if _, ok := b.Server(); ok {
		return Server{}, fmt.Errorf("connect: a server is already connected: %w", odraz.ErrExists)
	}
	tokens, err := sess.Complete(ctx, callbackURL)
	if err != nil {
		return Server{}, err
	}
	defer func() {
		if err != nil {
			_ = store.Delete(context.WithoutCancel(ctx), ServerID)
		}
	}()
	if err := oidc.Save(ctx, store, ServerID, tokens); err != nil {
		return Server{}, err
	}
	acc := accounts.Account{ID: ServerID, Adapter: p.Adapter,
		Config: map[string]string{"url": p.Server, accounts.ConfigOIDCClientID: p.ClientID}}
	srv, err = finish(ctx, b, store, acc, "oidc")
	if err != nil {
		return Server{}, err
	}
	_ = deleteKey(ctx, store, keyOIDC)
	return srv, nil
}

// BeginNextcloud starts a Nextcloud Login Flow v2 and returns the address to
// open in the browser. The flow is kept in store.
func BeginNextcloud(ctx context.Context, store accounts.SecretStore, serverURL, appName string) (string, error) {
	f, err := nextcloud.BeginLogin(ctx, nil, serverURL, appName)
	if err != nil {
		return "", err
	}
	raw, err := f.Marshal()
	if err != nil {
		return "", err
	}
	p, err := json.Marshal(pendingFlow{Started: now().UTC(), Flow: raw})
	if err != nil {
		return "", err
	}
	if err := store.Put(ctx, PendingID, keyNextcloud, p); err != nil {
		return "", err
	}
	return f.LoginURL, nil
}

// PollNextcloud asks once whether the user has finished the Nextcloud login.
// When they have, the server is connected with the app password and the flow
// is forgotten. A flow older than twenty minutes is dropped (ErrNotFound).
func PollNextcloud(ctx context.Context, b *Book, store accounts.SecretStore) (bool, Server, error) {
	raw, err := store.Get(ctx, PendingID, keyNextcloud)
	if err != nil {
		return false, Server{}, fmt.Errorf("connect: no Nextcloud login is in progress: %w", odraz.ErrNotFound)
	}
	var p pendingFlow
	if json.Unmarshal(raw, &p) != nil || now().Sub(p.Started) > flowLifetime {
		_ = deleteKey(ctx, store, keyNextcloud)
		return false, Server{}, fmt.Errorf("connect: the Nextcloud login has expired: %w", odraz.ErrNotFound)
	}
	f, err := nextcloud.ResumeLogin(p.Flow, nil)
	if err != nil {
		_ = deleteKey(ctx, store, keyNextcloud)
		return false, Server{}, fmt.Errorf("connect: the pending login is damaged: %w", odraz.ErrNotFound)
	}
	res, ok, err := f.Poll(ctx)
	if err != nil || !ok {
		return false, Server{}, err
	}
	srv, err := ConnectForm(ctx, b, store, nextcloudAdapter, nextcloudMethod, map[string]string{
		"url": res.Server, accounts.SecretUsername: res.LoginName, accounts.SecretPassword: res.AppPassword})
	if err != nil {
		// Nextcloud hands the app password out once: the flow is over, and
		// polling again would wait for nothing.
		_ = deleteKey(ctx, store, keyNextcloud)
		return false, Server{}, err
	}
	_ = deleteKey(ctx, store, keyNextcloud)
	return true, srv, nil
}

// CancelLogin forgets any login in progress.
func CancelLogin(ctx context.Context, store accounts.SecretStore) error {
	return store.Delete(ctx, PendingID)
}

// deleteKey removes one pending login and keeps the other: the SecretStore
// deletes by account, so the other one is put back.
func deleteKey(ctx context.Context, store accounts.SecretStore, key string) error {
	other := keyNextcloud
	if key == keyNextcloud {
		other = keyOIDC
	}
	keep, err := store.Get(ctx, PendingID, other)
	if err != nil && !errors.Is(err, odraz.ErrNotFound) {
		return err
	}
	if err := store.Delete(ctx, PendingID); err != nil {
		return err
	}
	if keep != nil {
		return store.Put(ctx, PendingID, other, keep)
	}
	return nil
}
