package mobilebridge

import (
	"context"
	"net/http"
	"time"
)

// syncRequestTimeout bounds one on-demand pull from Telegram.
const syncRequestTimeout = 90 * time.Second

// SyncBackend keeps the local library current. The mobile bridge never ran
// the desktop's live sync, so new uploads and albums only appeared after a
// full re-setup.
type SyncBackend interface {
	// ResumeLiveSync (re)starts background syncing; it is idempotent.
	ResumeLiveSync()
	// PauseLiveSync stops background syncing (app in the background).
	PauseLiveSync()
	// SyncChannel pulls new messages now; 0 means the active drive.
	SyncChannel(ctx context.Context, channelID int64) error
}

// syncProvider is implemented by engines that can sync (the core engine).
type syncProvider interface{ SyncBackend }

// NewSyncMux serves:
//
//	POST /v1/sync        start live sync and pull new items now (blocks)
//	POST /v1/sync/pause  stop live sync (app backgrounded)
func NewSyncMux(b SyncBackend, activeChannel func() int64) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/sync", func(w http.ResponseWriter, req *http.Request) {
		channelID := activeChannel()
		if channelID <= 0 {
			writeAPIError(w, http.StatusConflict, "no active drive", "no_drive")
			return
		}
		b.ResumeLiveSync()
		ctx, cancel := context.WithTimeout(req.Context(), syncRequestTimeout)
		defer cancel()
		if err := b.SyncChannel(ctx, channelID); err != nil {
			writeAPIError(w, http.StatusBadGateway, "could not sync", "sync_failed")
			return
		}
		writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
	})
	mux.HandleFunc("POST /v1/sync/pause", func(w http.ResponseWriter, _ *http.Request) {
		b.PauseLiveSync()
		writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
	})
	return mux
}
var _ syncProvider = (*coreEngine)(nil)
