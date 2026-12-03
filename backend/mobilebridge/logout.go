package mobilebridge

import (
	"context"
	"fmt"
	"net/http"
	"strings"
	"time"

	"TDrive/backend/auth"
)

// LogoutBackend signs the user out. mode is "soft" or "full"; the bridge
// validates it before calling here. Implementations must close any open media
// and image sessions before clearing user data.
type LogoutBackend interface {
	Logout(ctx context.Context, mode string) error
}

type logoutRequest struct {
	Mode string `json:"mode"`
}

// NewLogoutMux serves POST /v1/auth/logout. An empty or unknown mode is a 400;
// a backend failure is a 500 with a generic message (the underlying error can
// carry a session token or a filesystem path).
func NewLogoutMux(b LogoutBackend) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/auth/logout", func(w http.ResponseWriter, req *http.Request) {
		var body logoutRequest
		if !decodeAuthJSON(w, req, &body) {
			return
		}
		mode := auth.LogoutMode(strings.TrimSpace(body.Mode))
		if mode != auth.LogoutSoft && mode != auth.LogoutFull {
			writeAPIError(w, http.StatusBadRequest, "mode must be \"soft\" or \"full\"", "bad_request")
			return
		}
		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()
		if err := b.Logout(ctx, string(mode)); err != nil {
			writeAPIError(w, http.StatusInternalServerError, "could not log out", "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
	})
	return mux
}

// Logout closes media and image sessions, best-effort revokes the Telegram
// session for a full logout, then clears the on-disk user data. The process
// must be restarted afterwards; the client shows a "close and reopen" screen.
func (c *coreEngine) Logout(ctx context.Context, mode string) error {
	m := auth.LogoutMode(mode)
	if m != auth.LogoutSoft && m != auth.LogoutFull {
		return fmt.Errorf("logout: unknown mode %q", mode)
	}
	// Close live streams first so no goroutine keeps touching a session file
	// that the clear step is about to remove.
	if c.Engine != nil {
		c.Engine.CloseMediaSessions()
	}
	if c.images != nil {
		c.images.Revoke()
	}
	if m == auth.LogoutFull {
		revokeTelegramSession(ctx)
	}
	return auth.ClearUserData(m)
}

// revokeTelegramSession is best-effort: the user already chose to log out, so a
// network failure must not block the local cleanup. Mirrors the daemon's
// implementation, which is reusable without the desktop App type.
func revokeTelegramSession(ctx context.Context) {
	client, err := auth.Connect()
	if err != nil {
		return
	}
	runCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	if err := client.Run(runCtx, func(ctx context.Context) error {
		_, err := client.API().AuthLogOut(ctx)
		return err
	}); err != nil {
		fmt.Printf("logout: revoke telegram session: %v\n", err)
	}
}
