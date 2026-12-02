package mobilebridge

import (
	"TDrive/backend/core"
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"sync"
	"time"
)

const (
	authStatusTimeout   = 5 * time.Second
	maxAuthRequestBytes = 4096
)

// AuthBackend defines the authentication operations needed by the mobile
// bridge HTTP handlers.
type AuthBackend interface {
	SystemStatus() string                       // "NEEDS_SETUP" or "READY_FOR_LOGIN"
	SaveSetup(apiID int, apiHash string) string // "Success" or "Error: ..."
	StartLogin(ctx context.Context, phone string) error
	SubmitCode(code string)
	SubmitPassword(password string)
	IsLoggedIn(ctx context.Context) bool
}

// AuthState represents the JSON payload returned by GET /v1/auth/status.
type AuthState struct {
	Setup        string `json:"setup"` // "needs_setup" | "ready"
	Stage        string `json:"stage"` // "idle" | "starting" | "waiting_code" | "waiting_password"
	SignedIn     bool   `json:"signed_in"`
	CodeRejected bool   `json:"code_rejected"`
	Hint         string `json:"hint"`
	Error        string `json:"error"`
}

// LoginTracker tracks the interactive login state across backend events in a
// goroutine-safe manner.
type LoginTracker struct {
	mu           sync.Mutex
	stage        string
	signedIn     bool
	codeRejected bool
	hint         string
	err          string
	scan         ScanProgress
}

// NewLoginTracker creates a LoginTracker initialized in the idle stage.
func NewLoginTracker() *LoginTracker {
	return &LoginTracker{stage: "idle"}
}

// Emit updates the tracked login state from an auth EventSink event.
func (t *LoginTracker) Emit(name string, args ...any) {
	t.mu.Lock()
	defer t.mu.Unlock()

	switch name {
	case core.DriveScanProgressEventName:
		if len(args) > 0 {
			if ev, ok := args[0].(core.DriveScanProgressEvent); ok {
				t.scan = ScanProgress{Phase: ev.Phase, PagesDone: ev.PagesDone, PagesTotal: ev.PagesTotal,
					MessagesDone: ev.MessagesDone, MessagesTotal: ev.MessagesTotal, WaitSeconds: ev.WaitSeconds}
			}
		}
	case "login-code-required":
		t.stage = "waiting_code"
		t.codeRejected = false
	case "login-password-required":
		t.stage = "waiting_password"
	case "gothint":
		if len(args) > 0 {
			if hint, ok := args[0].(string); ok {
				t.hint = hint
			}
		}
	case "login-code-invalid":
		t.codeRejected = true
	case "login-error":
		t.stage = "idle"
		if len(args) > 0 {
			if msg, ok := args[0].(string); ok {
				t.err = msg
				return
			}
		}
		t.err = ""
	case "login-success":
		t.stage = "idle"
		t.signedIn = true
		t.err = ""
	}
}

// Scan returns the latest drive history-read progress.
func (t *LoginTracker) Scan() ScanProgress {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.scan
}

// Snapshot returns a copy of the current tracked login state. Setup is left
// empty and Stage defaults to "idle".
func (t *LoginTracker) Snapshot() AuthState {
	t.mu.Lock()
	defer t.mu.Unlock()

	stage := t.stage
	if stage == "" {
		stage = "idle"
	}
	return AuthState{
		Stage:        stage,
		SignedIn:     t.signedIn,
		CodeRejected: t.codeRejected,
		Hint:         t.hint,
		Error:        t.err,
	}
}

// Begin atomically transitions from "idle" to "starting", clearing Error,
// CodeRejected, and Hint. It returns false if a login is already in progress.
func (t *LoginTracker) Begin() bool {
	t.mu.Lock()
	defer t.mu.Unlock()

	if t.stage != "" && t.stage != "idle" {
		return false
	}
	t.stage = "starting"
	t.err = ""
	t.codeRejected = false
	t.hint = ""
	return true
}

type okResponse struct {
	OK bool `json:"ok"`
}

type setupRequest struct {
	APIID   int    `json:"api_id"`
	APIHash string `json:"api_hash"`
}

type phoneRequest struct {
	Phone string `json:"phone"`
}

type codeRequest struct {
	Code string `json:"code"`
}

type passwordRequest struct {
	Password string `json:"password"`
}

// NewAuthMux returns an HTTP handler serving /v1/auth/* routes.
func NewAuthMux(ctx context.Context, b AuthBackend, t *LoginTracker) http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("GET /v1/auth/status", func(w http.ResponseWriter, req *http.Request) {
		state := t.Snapshot()
		if b.SystemStatus() == "NEEDS_SETUP" {
			state.Setup = "needs_setup"
		} else {
			state.Setup = "ready"
		}
		if state.Setup == "ready" && state.Stage == "idle" && !state.SignedIn {
			checkCtx, cancel := context.WithTimeout(req.Context(), authStatusTimeout)
			defer cancel()
			state.SignedIn = b.IsLoggedIn(checkCtx)
		}
		writeEncodedJSON(w, http.StatusOK, state)
	})

	mux.HandleFunc("POST /v1/auth/setup", func(w http.ResponseWriter, req *http.Request) {
		var body setupRequest
		if !decodeAuthJSON(w, req, &body) {
			return
		}
		if body.APIID <= 0 || strings.TrimSpace(body.APIHash) == "" {
			writeAPIError(w, http.StatusBadRequest, "api_id and api_hash are required", "bad_request")
			return
		}
		res := b.SaveSetup(body.APIID, body.APIHash)
		if strings.HasPrefix(res, "Error") {
			writeAPIError(w, http.StatusBadRequest, res, "bad_request")
			return
		}
		writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
	})

	mux.HandleFunc("POST /v1/auth/phone", func(w http.ResponseWriter, req *http.Request) {
		var body phoneRequest
		if !decodeAuthJSON(w, req, &body) {
			return
		}
		if strings.TrimSpace(body.Phone) == "" {
			writeAPIError(w, http.StatusBadRequest, "phone is required", "bad_request")
			return
		}
		if !t.Begin() {
			writeAPIError(w, http.StatusConflict, "login already in progress", "conflict")
			return
		}
		if err := b.StartLogin(ctx, body.Phone); err != nil {
			t.Emit("login-error", err.Error())
		}
		writeEncodedJSON(w, http.StatusAccepted, okResponse{OK: true})
	})

	mux.HandleFunc("POST /v1/auth/code", func(w http.ResponseWriter, req *http.Request) {
		var body codeRequest
		if !decodeAuthJSON(w, req, &body) {
			return
		}
		if strings.TrimSpace(body.Code) == "" {
			writeAPIError(w, http.StatusBadRequest, "code is required", "bad_request")
			return
		}
		stage := t.Snapshot().Stage
		if stage != "waiting_code" && stage != "starting" {
			writeAPIError(w, http.StatusConflict, "not waiting for a code", "conflict")
			return
		}
		b.SubmitCode(body.Code)
		writeEncodedJSON(w, http.StatusAccepted, okResponse{OK: true})
	})

	mux.HandleFunc("POST /v1/auth/password", func(w http.ResponseWriter, req *http.Request) {
		var body passwordRequest
		if !decodeAuthJSON(w, req, &body) {
			return
		}
		if strings.TrimSpace(body.Password) == "" {
			writeAPIError(w, http.StatusBadRequest, "password is required", "bad_request")
			return
		}
		if t.Snapshot().Stage != "waiting_password" {
			writeAPIError(w, http.StatusConflict, "not waiting for a password", "conflict")
			return
		}
		b.SubmitPassword(body.Password)
		writeEncodedJSON(w, http.StatusAccepted, okResponse{OK: true})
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

func decodeAuthJSON(w http.ResponseWriter, req *http.Request, dst any) bool {
	req.Body = http.MaxBytesReader(w, req.Body, maxAuthRequestBytes)
	if err := json.NewDecoder(req.Body).Decode(dst); err != nil {
		writeAPIError(w, http.StatusBadRequest, "invalid request body", "bad_request")
		return false
	}
	return true
}
