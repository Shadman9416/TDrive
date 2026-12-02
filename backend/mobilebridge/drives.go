package mobilebridge

import (
	"context"
	"errors"
	"net/http"
	"time"
)

const (
	driveShortTimeout = 10 * time.Second
	driveLongTimeout  = 60 * time.Second
)

// DriveState describes the personal drive readiness status returned by GET /v1/drives/personal.
type DriveState struct {
	Status          string `json:"status"` // "ready" | "selection_required"
	ActiveChannelID int64  `json:"active_channel_id"`
}

// DriveCandidate describes a Telegram channel candidate for personal drive selection.
type DriveCandidate struct {
	ID          int64  `json:"id"`
	Title       string `json:"title"`
	CreatedAt   int64  `json:"created_at"`
	HasActivity bool   `json:"has_activity"`
	Recommended bool   `json:"recommended"`
}

// DriveInfo describes an available drive channel returned by GET /v1/drives.
type DriveInfo struct {
	ID       int64  `json:"id"`
	Title    string `json:"title"`
	Kind     string `json:"kind"`
	IsActive bool   `json:"is_active"`
}

// ErrBackendNotReady indicates the drive backend is not initialized or logged in yet.
var ErrBackendNotReady = errors.New("backend not ready")

// DriveBackend defines the drive management operations needed by the mobile
// bridge HTTP handlers.
type DriveBackend interface {
	Prepare(ctx context.Context) (DriveState, error)
	Discover(ctx context.Context) ([]DriveCandidate, error)
	Select(ctx context.Context, channelID int64) error
	Create(ctx context.Context) error
	ListChannels() ([]DriveInfo, error)
	SetActive(channelID int64) error
}

type drivesResponse struct {
	Drives []DriveInfo `json:"drives"`
}

type candidatesResponse struct {
	Candidates []DriveCandidate `json:"candidates"`
}

type channelSelectRequest struct {
	ChannelID int64 `json:"channel_id"`
}

// NewDriveMux returns an HTTP handler serving /v1/drives* routes.
func NewDriveMux(b DriveBackend) http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("GET /v1/drives", func(w http.ResponseWriter, req *http.Request) {
		_, cancel := context.WithTimeout(req.Context(), driveShortTimeout)
		defer cancel()

		drives, err := b.ListChannels()
		if err != nil {
			writeDriveError(w, err)
			return
		}
		if drives == nil {
			drives = []DriveInfo{}
		}
		writeEncodedJSON(w, http.StatusOK, drivesResponse{Drives: drives})
	})

	mux.HandleFunc("GET /v1/drives/personal", func(w http.ResponseWriter, req *http.Request) {
		ctx, cancel := context.WithTimeout(req.Context(), driveShortTimeout)
		defer cancel()

		state, err := b.Prepare(ctx)
		if err != nil {
			writeDriveError(w, err)
			return
		}
		writeEncodedJSON(w, http.StatusOK, state)
	})

	mux.HandleFunc("GET /v1/drives/candidates", func(w http.ResponseWriter, req *http.Request) {
		ctx, cancel := context.WithTimeout(req.Context(), driveLongTimeout)
		defer cancel()

		candidates, err := b.Discover(ctx)
		if err != nil {
			writeDriveError(w, err)
			return
		}
		if candidates == nil {
			candidates = []DriveCandidate{}
		}
		writeEncodedJSON(w, http.StatusOK, candidatesResponse{Candidates: candidates})
	})

	mux.HandleFunc("POST /v1/drives/personal/select", func(w http.ResponseWriter, req *http.Request) {
		channelID, ok := decodeChannelID(w, req)
		if !ok {
			return
		}

		if sb, ok := b.(setupBackend); ok {
			if err := sb.StartSelect(channelID); err != nil {
				writeDriveError(w, err)
				return
			}
			writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
			return
		}

		ctx, cancel := context.WithTimeout(req.Context(), driveLongTimeout)
		defer cancel()

		if err := b.Select(ctx, channelID); err != nil {
			writeDriveError(w, err)
			return
		}
		writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
	})

	mux.HandleFunc("POST /v1/drives/personal/create", func(w http.ResponseWriter, req *http.Request) {
		if sb, ok := b.(setupBackend); ok {
			if err := sb.StartCreate(); err != nil {
				writeDriveError(w, err)
				return
			}
			writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
			return
		}
		ctx, cancel := context.WithTimeout(req.Context(), driveLongTimeout)
		defer cancel()

		if err := b.Create(ctx); err != nil {
			writeDriveError(w, err)
			return
		}
		writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
	})

	// Progress of the background first-time setup. Cheap: never touches Telegram.
	mux.HandleFunc("GET /v1/drives/personal/setup", func(w http.ResponseWriter, req *http.Request) {
		sb, ok := b.(setupBackend)
		if !ok {
			writeEncodedJSON(w, http.StatusOK, SetupStatus{State: "idle"})
			return
		}
		writeEncodedJSON(w, http.StatusOK, sb.Setup())
	})

	mux.HandleFunc("POST /v1/drives/active", func(w http.ResponseWriter, req *http.Request) {
		_, cancel := context.WithTimeout(req.Context(), driveShortTimeout)
		defer cancel()

		channelID, ok := decodeChannelID(w, req)
		if !ok {
			return
		}

		if err := b.SetActive(channelID); err != nil {
			writeDriveError(w, err)
			return
		}
		writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
	})

	return http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		iw := &statusInterceptWriter{ResponseWriter: w}
		mux.ServeHTTP(iw, req)
		switch iw.intercepted {
		case http.StatusNotFound:
			writeAPIError(w, http.StatusNotFound, "not found", "not_found")
		case http.StatusMethodNotAllowed:
			writeAPIError(w, http.StatusMethodNotAllowed, "method not allowed", "method_not_allowed")
		}
	})
}

func decodeChannelID(w http.ResponseWriter, req *http.Request) (int64, bool) {
	var body channelSelectRequest
	if !decodeAuthJSON(w, req, &body) {
		return 0, false
	}
	if body.ChannelID <= 0 {
		writeAPIError(w, http.StatusBadRequest, "channel_id must be positive", "bad_request")
		return 0, false
	}
	return body.ChannelID, true
}

func writeDriveError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrBackendNotReady):
		writeAPIError(w, http.StatusServiceUnavailable, err.Error(), "unavailable")
	case errors.Is(err, context.DeadlineExceeded):
		writeAPIError(w, http.StatusGatewayTimeout, err.Error(), "timeout")
	default:
		writeAPIError(w, http.StatusInternalServerError, err.Error(), "internal")
	}
}
