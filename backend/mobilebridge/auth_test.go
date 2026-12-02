package mobilebridge

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
)

type fakeAuthBackend struct {
	mu              sync.Mutex
	systemStatus    string
	saveSetupResult string
	startLoginErr   error
	loggedIn        bool

	setupCalls      []setupRequest
	startLoginCalls []string
	submitCodeCalls []string
	submitPassCalls []string
	isLoggedInCalls int
}

func newFakeAuthBackend() *fakeAuthBackend {
	return &fakeAuthBackend{
		systemStatus:    "READY_FOR_LOGIN",
		saveSetupResult: "Success",
	}
}

func (f *fakeAuthBackend) SystemStatus() string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.systemStatus
}

func (f *fakeAuthBackend) SaveSetup(apiID int, apiHash string) string {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.setupCalls = append(f.setupCalls, setupRequest{APIID: apiID, APIHash: apiHash})
	return f.saveSetupResult
}

func (f *fakeAuthBackend) StartLogin(_ context.Context, phone string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.startLoginCalls = append(f.startLoginCalls, phone)
	return f.startLoginErr
}

func (f *fakeAuthBackend) SubmitCode(code string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.submitCodeCalls = append(f.submitCodeCalls, code)
}

func (f *fakeAuthBackend) SubmitPassword(password string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.submitPassCalls = append(f.submitPassCalls, password)
}

func (f *fakeAuthBackend) IsLoggedIn(_ context.Context) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.isLoggedInCalls++
	return f.loggedIn
}

func doAuthRequest(h http.Handler, method, target, body string) *httptest.ResponseRecorder {
	var req *http.Request
	if body == "" && method == http.MethodGet {
		req = httptest.NewRequest(method, target, nil)
	} else {
		req = httptest.NewRequest(method, target, strings.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestTrackerMapsEvents(t *testing.T) {
	tracker := NewLoginTracker()

	if got := tracker.Snapshot(); got.Stage != "idle" {
		t.Fatalf("initial stage = %q, want idle", got.Stage)
	}

	tracker.Emit("login-code-required")
	if got := tracker.Snapshot(); got.Stage != "waiting_code" {
		t.Fatalf("stage = %q, want waiting_code", got.Stage)
	}

	tracker.Emit("login-password-required")
	tracker.Emit("gothint", "pet")
	got := tracker.Snapshot()
	if got.Stage != "waiting_password" || got.Hint != "pet" {
		t.Fatalf("got stage=%q hint=%q, want waiting_password/pet", got.Stage, got.Hint)
	}

	tracker.Emit("login-error", "boom")
	got = tracker.Snapshot()
	if got.Stage != "idle" || got.Error != "boom" {
		t.Fatalf("got stage=%q error=%q, want idle/boom", got.Stage, got.Error)
	}

	tracker.Emit("login-success", true)
	got = tracker.Snapshot()
	if got.Stage != "idle" || !got.SignedIn || got.Error != "" {
		t.Fatalf("got stage=%q signed_in=%v error=%q, want idle/true/empty", got.Stage, got.SignedIn, got.Error)
	}
}

func TestCodeRejectedFlag(t *testing.T) {
	tracker := NewLoginTracker()

	tracker.Emit("login-code-required")
	tracker.Emit("login-code-invalid")
	got := tracker.Snapshot()
	if !got.CodeRejected || got.Stage != "waiting_code" {
		t.Fatalf("got code_rejected=%v stage=%q, want true/waiting_code", got.CodeRejected, got.Stage)
	}

	tracker.Emit("login-code-required")
	got = tracker.Snapshot()
	if got.CodeRejected || got.Stage != "waiting_code" {
		t.Fatalf("got code_rejected=%v stage=%q, want false/waiting_code", got.CodeRejected, got.Stage)
	}
}

func TestSetupStatus(t *testing.T) {
	fake := newFakeAuthBackend()
	fake.systemStatus = "NEEDS_SETUP"
	h := NewAuthMux(context.Background(), fake, NewLoginTracker())

	rec := doAuthRequest(h, http.MethodGet, "/v1/auth/status", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	var state AuthState
	if err := json.Unmarshal(rec.Body.Bytes(), &state); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if state.Setup != "needs_setup" {
		t.Fatalf("setup = %q, want needs_setup", state.Setup)
	}

	fake.mu.Lock()
	fake.systemStatus = "READY_FOR_LOGIN"
	fake.mu.Unlock()

	rec = doAuthRequest(h, http.MethodGet, "/v1/auth/status", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &state); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if state.Setup != "ready" {
		t.Fatalf("setup = %q, want ready", state.Setup)
	}
}

func TestSetupSaveValidation(t *testing.T) {
	fake := newFakeAuthBackend()
	h := NewAuthMux(context.Background(), fake, NewLoginTracker())

	rec := doAuthRequest(h, http.MethodPost, "/v1/auth/setup", `{"api_id":0,"api_hash":"abc"}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("api_id=0 status = %d, want 400", rec.Code)
	}

	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/setup", `{"api_id":123,"api_hash":"  "}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("empty hash status = %d, want 400", rec.Code)
	}

	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/setup", `{"api_id":123,"api_hash":"abc"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("valid setup status = %d, want 200", rec.Code)
	}
	if strings.TrimSpace(rec.Body.String()) != `{"ok":true}` {
		t.Fatalf("body = %q, want {\"ok\":true}", rec.Body.String())
	}

	fake.mu.Lock()
	fake.saveSetupResult = "Error: nope"
	fake.mu.Unlock()

	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/setup", `{"api_id":123,"api_hash":"abc"}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("backend error status = %d, want 400", rec.Code)
	}
	if !strings.Contains(rec.Body.String(), "nope") {
		t.Fatalf("body = %q, want to contain nope", rec.Body.String())
	}
}

func TestPhoneStartsLoginOnce(t *testing.T) {
	fake := newFakeAuthBackend()
	tracker := NewLoginTracker()
	h := NewAuthMux(context.Background(), fake, tracker)

	rec := doAuthRequest(h, http.MethodPost, "/v1/auth/phone", `{"phone":"+15550001"}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("first phone status = %d, want 202", rec.Code)
	}

	fake.mu.Lock()
	calls := append([]string(nil), fake.startLoginCalls...)
	fake.mu.Unlock()
	if len(calls) != 1 || calls[0] != "+15550001" {
		t.Fatalf("startLoginCalls = %v, want [+15550001]", calls)
	}

	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/phone", `{"phone":"+15550002"}`)
	if rec.Code != http.StatusConflict {
		t.Fatalf("second phone status = %d, want 409", rec.Code)
	}

	fake.mu.Lock()
	count := len(fake.startLoginCalls)
	fake.mu.Unlock()
	if count != 1 {
		t.Fatalf("startLoginCalls count = %d, want 1", count)
	}
}

func TestPhoneStartErrorResetsStage(t *testing.T) {
	fake := newFakeAuthBackend()
	fake.startLoginErr = errors.New("offline")
	tracker := NewLoginTracker()
	h := NewAuthMux(context.Background(), fake, tracker)

	rec := doAuthRequest(h, http.MethodPost, "/v1/auth/phone", `{"phone":"+15550001"}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("phone status = %d, want 202", rec.Code)
	}

	statusRec := doAuthRequest(h, http.MethodGet, "/v1/auth/status", "")
	if statusRec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", statusRec.Code)
	}
	var state AuthState
	if err := json.Unmarshal(statusRec.Body.Bytes(), &state); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if state.Stage != "idle" || state.Error != "offline" {
		t.Fatalf("got stage=%q error=%q, want idle/offline", state.Stage, state.Error)
	}

	fake.mu.Lock()
	fake.startLoginErr = nil
	fake.mu.Unlock()

	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/phone", `{"phone":"+15550001"}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("retry phone status = %d, want 202", rec.Code)
	}
}

func TestCodeAndPasswordConflictWhenNotWaiting(t *testing.T) {
	fake := newFakeAuthBackend()
	tracker := NewLoginTracker()
	h := NewAuthMux(context.Background(), fake, tracker)

	rec := doAuthRequest(h, http.MethodPost, "/v1/auth/code", `{"code":"12345"}`)
	if rec.Code != http.StatusConflict {
		t.Fatalf("idle code status = %d, want 409", rec.Code)
	}

	tracker.Emit("login-code-required")
	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/code", `{"code":"12345"}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("waiting_code status = %d, want 202", rec.Code)
	}
	fake.mu.Lock()
	codeCalls := append([]string(nil), fake.submitCodeCalls...)
	fake.mu.Unlock()
	if len(codeCalls) != 1 || codeCalls[0] != "12345" {
		t.Fatalf("submitCodeCalls = %v, want [12345]", codeCalls)
	}

	tracker.Emit("login-error", "reset")
	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/password", `{"password":"secret"}`)
	if rec.Code != http.StatusConflict {
		t.Fatalf("idle password status = %d, want 409", rec.Code)
	}

	tracker.Emit("login-password-required")
	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/password", `{"password":"secret"}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("waiting_password status = %d, want 202", rec.Code)
	}
	fake.mu.Lock()
	passCalls := append([]string(nil), fake.submitPassCalls...)
	fake.mu.Unlock()
	if len(passCalls) != 1 || passCalls[0] != "secret" {
		t.Fatalf("submitPassCalls = %v, want [secret]", passCalls)
	}
}

func TestStatusSignedInFromBackend(t *testing.T) {
	fake := newFakeAuthBackend()
	fake.systemStatus = "NEEDS_SETUP"
	fake.loggedIn = true
	h := NewAuthMux(context.Background(), fake, NewLoginTracker())

	rec := doAuthRequest(h, http.MethodGet, "/v1/auth/status", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("needs_setup status = %d, want 200", rec.Code)
	}
	var state AuthState
	if err := json.Unmarshal(rec.Body.Bytes(), &state); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if state.SignedIn {
		t.Fatal("signed_in = true when needs_setup, want false")
	}
	fake.mu.Lock()
	calls := fake.isLoggedInCalls
	fake.mu.Unlock()
	if calls != 0 {
		t.Fatalf("isLoggedInCalls = %d, want 0 when needs_setup", calls)
	}

	fake.mu.Lock()
	fake.systemStatus = "READY_FOR_LOGIN"
	fake.mu.Unlock()

	rec = doAuthRequest(h, http.MethodGet, "/v1/auth/status", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("ready status = %d, want 200", rec.Code)
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &state); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if !state.SignedIn {
		t.Fatal("signed_in = false, want true")
	}
}

func TestBadJSON(t *testing.T) {
	h := NewAuthMux(context.Background(), newFakeAuthBackend(), NewLoginTracker())

	for _, path := range []string{"/v1/auth/setup", "/v1/auth/phone", "/v1/auth/code", "/v1/auth/password"} {
		rec := doAuthRequest(h, http.MethodPost, path, "{bad")
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("POST %s bad JSON status = %d, want 400", path, rec.Code)
		}
	}
}

func TestSecretsNotLogged(t *testing.T) {
	var logBuf bytes.Buffer
	prevLogger := slog.Default()
	slog.SetDefault(slog.New(slog.NewTextHandler(&logBuf, &slog.HandlerOptions{Level: slog.LevelDebug})))
	defer slog.SetDefault(prevLogger)

	fake := newFakeAuthBackend()
	tracker := NewLoginTracker()
	h := NewAuthMux(context.Background(), fake, tracker)

	var responses bytes.Buffer

	rec := doAuthRequest(h, http.MethodPost, "/v1/auth/setup", `{"api_id":123,"api_hash":"HASHSECRET"}`)
	responses.Write(rec.Body.Bytes())

	// Also exercise conflict/error paths with secrets to verify error responses do not echo them.
	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/code", `{"code":"CODESECRET"}`)
	responses.Write(rec.Body.Bytes())
	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/password", `{"password":"PWSECRET"}`)
	responses.Write(rec.Body.Bytes())

	tracker.Emit("login-code-required")
	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/code", `{"code":"CODESECRET"}`)
	responses.Write(rec.Body.Bytes())

	tracker.Emit("login-password-required")
	rec = doAuthRequest(h, http.MethodPost, "/v1/auth/password", `{"password":"PWSECRET"}`)
	responses.Write(rec.Body.Bytes())

	for _, secret := range []string{"HASHSECRET", "CODESECRET", "PWSECRET"} {
		if strings.Contains(logBuf.String(), secret) {
			t.Fatalf("slog output leaked secret %q", secret)
		}
		if strings.Contains(responses.String(), secret) {
			t.Fatalf("response body leaked secret %q", secret)
		}
	}
}

func TestGoldenAuthStatus(t *testing.T) {
	b, err := json.Marshal(AuthState{
		Setup:        "ready",
		Stage:        "waiting_password",
		SignedIn:     false,
		CodeRejected: true,
		Hint:         "first pet",
		Error:        "",
	})
	if err != nil {
		t.Fatalf("marshal auth status: %v", err)
	}
	assertGolden(t, "auth_status.json", b)
}
