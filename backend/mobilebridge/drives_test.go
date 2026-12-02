package mobilebridge

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
)

type fakeDriveBackend struct {
	mu           sync.Mutex
	state        DriveState
	prepareErr   error
	candidates   []DriveCandidate
	discoverErr  error
	selectErr    error
	createErr    error
	channels     []DriveInfo
	listErr      error
	setActiveErr error

	selectCalls    []int64
	createCalls    int
	setActiveCalls []int64
}

func (f *fakeDriveBackend) Prepare(_ context.Context) (DriveState, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.state, f.prepareErr
}

func (f *fakeDriveBackend) Discover(_ context.Context) ([]DriveCandidate, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.candidates, f.discoverErr
}

func (f *fakeDriveBackend) Select(_ context.Context, channelID int64) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.selectCalls = append(f.selectCalls, channelID)
	return f.selectErr
}

func (f *fakeDriveBackend) Create(_ context.Context) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.createCalls++
	return f.createErr
}

func (f *fakeDriveBackend) ListChannels() ([]DriveInfo, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.channels, f.listErr
}

func (f *fakeDriveBackend) SetActive(channelID int64) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.setActiveCalls = append(f.setActiveCalls, channelID)
	return f.setActiveErr
}

func doDriveRequest(h http.Handler, method, target, body string) *httptest.ResponseRecorder {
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

func TestListEmptyIsNonNilArray(t *testing.T) {
	h := NewDriveMux(&fakeDriveBackend{})
	rec := doDriveRequest(h, http.MethodGet, "/v1/drives", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	if !strings.Contains(rec.Body.String(), `"drives":[]`) {
		t.Fatalf("body = %s, want to contain \"drives\":[]", rec.Body.String())
	}
}

func TestCandidatesEmptyIsNonNilArray(t *testing.T) {
	h := NewDriveMux(&fakeDriveBackend{})
	rec := doDriveRequest(h, http.MethodGet, "/v1/drives/candidates", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	if !strings.Contains(rec.Body.String(), `"candidates":[]`) {
		t.Fatalf("body = %s, want to contain \"candidates\":[]", rec.Body.String())
	}
}

func TestPrepareBothStatuses(t *testing.T) {
	fake := &fakeDriveBackend{
		state: DriveState{Status: "selection_required", ActiveChannelID: 0},
	}
	h := NewDriveMux(fake)

	rec := doDriveRequest(h, http.MethodGet, "/v1/drives/personal", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	var got DriveState
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if got.Status != "selection_required" || got.ActiveChannelID != 0 {
		t.Fatalf("got %+v, want selection_required/0", got)
	}

	fake.mu.Lock()
	fake.state = DriveState{Status: "ready", ActiveChannelID: testChannelID}
	fake.mu.Unlock()

	rec = doDriveRequest(h, http.MethodGet, "/v1/drives/personal", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if got.Status != "ready" || got.ActiveChannelID != testChannelID {
		t.Fatalf("got %+v, want ready/%d", got, testChannelID)
	}
}

func TestSelectValidation(t *testing.T) {
	fake := &fakeDriveBackend{}
	h := NewDriveMux(fake)

	for _, body := range []string{
		`{"channel_id":0}`,
		`{"channel_id":-5}`,
		`{}`,
		`{not-json`,
	} {
		rec := doDriveRequest(h, http.MethodPost, "/v1/drives/personal/select", body)
		if rec.Code != http.StatusBadRequest {
			t.Errorf("body %s: status = %d, want 400", body, rec.Code)
		}
		var errResp apiError
		if err := json.Unmarshal(rec.Body.Bytes(), &errResp); err != nil {
			t.Fatalf("unmarshal error for %s: %v", body, err)
		}
		if errResp.Code != "bad_request" {
			t.Errorf("body %s: code = %q, want bad_request", body, errResp.Code)
		}
	}

	fake.mu.Lock()
	calls := len(fake.selectCalls)
	fake.mu.Unlock()
	if calls != 0 {
		t.Fatalf("selectCalls = %d, want 0", calls)
	}
}

func TestSelectForwardsBigID(t *testing.T) {
	fake := &fakeDriveBackend{}
	h := NewDriveMux(fake)

	rec := doDriveRequest(h, http.MethodPost, "/v1/drives/personal/select", `{"channel_id":1152921504606846976}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	if strings.TrimSpace(rec.Body.String()) != `{"ok":true}` {
		t.Fatalf("body = %q, want {\"ok\":true}", rec.Body.String())
	}

	fake.mu.Lock()
	calls := append([]int64(nil), fake.selectCalls...)
	fake.mu.Unlock()
	if len(calls) != 1 || calls[0] != testChannelID {
		t.Fatalf("selectCalls = %v, want [%d]", calls, testChannelID)
	}
}

func TestSelectErrorMapping(t *testing.T) {
	fake := &fakeDriveBackend{selectErr: ErrBackendNotReady}
	h := NewDriveMux(fake)

	rec := doDriveRequest(h, http.MethodPost, "/v1/drives/personal/select", `{"channel_id":42}`)
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("status = %d, want 503", rec.Code)
	}
	var errResp apiError
	if err := json.Unmarshal(rec.Body.Bytes(), &errResp); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if errResp.Code != "unavailable" {
		t.Fatalf("code = %q, want unavailable", errResp.Code)
	}

	fake.mu.Lock()
	fake.selectErr = errors.New("boom")
	fake.mu.Unlock()

	rec = doDriveRequest(h, http.MethodPost, "/v1/drives/personal/select", `{"channel_id":42}`)
	if rec.Code != http.StatusInternalServerError {
		t.Fatalf("status = %d, want 500", rec.Code)
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &errResp); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if errResp.Code != "internal" || errResp.Error != "boom" {
		t.Fatalf("got %+v, want internal/boom", errResp)
	}
}

func TestCreateForwards(t *testing.T) {
	fake := &fakeDriveBackend{}
	h := NewDriveMux(fake)

	rec := doDriveRequest(h, http.MethodPost, "/v1/drives/personal/create", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	if strings.TrimSpace(rec.Body.String()) != `{"ok":true}` {
		t.Fatalf("body = %q, want {\"ok\":true}", rec.Body.String())
	}

	fake.mu.Lock()
	calls := fake.createCalls
	fake.mu.Unlock()
	if calls != 1 {
		t.Fatalf("createCalls = %d, want 1", calls)
	}
}

func TestSetActiveValidationAndForward(t *testing.T) {
	fake := &fakeDriveBackend{}
	h := NewDriveMux(fake)

	for _, body := range []string{
		`{"channel_id":0}`,
		`{"channel_id":-1}`,
		`{}`,
		`{not-json`,
	} {
		rec := doDriveRequest(h, http.MethodPost, "/v1/drives/active", body)
		if rec.Code != http.StatusBadRequest {
			t.Errorf("body %s: status = %d, want 400", body, rec.Code)
		}
	}

	fake.mu.Lock()
	calls := len(fake.setActiveCalls)
	fake.mu.Unlock()
	if calls != 0 {
		t.Fatalf("setActiveCalls = %d, want 0", calls)
	}

	rec := doDriveRequest(h, http.MethodPost, "/v1/drives/active", `{"channel_id":1152921504606846976}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	if strings.TrimSpace(rec.Body.String()) != `{"ok":true}` {
		t.Fatalf("body = %q, want {\"ok\":true}", rec.Body.String())
	}

	fake.mu.Lock()
	gotCalls := append([]int64(nil), fake.setActiveCalls...)
	fake.mu.Unlock()
	if len(gotCalls) != 1 || gotCalls[0] != testChannelID {
		t.Fatalf("setActiveCalls = %v, want [%d]", gotCalls, testChannelID)
	}
}

func TestTimeoutMapping(t *testing.T) {
	fake := &fakeDriveBackend{
		prepareErr: context.DeadlineExceeded,
	}
	h := NewDriveMux(fake)

	rec := doDriveRequest(h, http.MethodGet, "/v1/drives/personal", "")
	if rec.Code != http.StatusGatewayTimeout {
		t.Fatalf("status = %d, want 504", rec.Code)
	}
	var errResp apiError
	if err := json.Unmarshal(rec.Body.Bytes(), &errResp); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if errResp.Code != "timeout" {
		t.Fatalf("code = %q, want timeout", errResp.Code)
	}
}

func TestGoldenDrives(t *testing.T) {
	payload := drivesResponse{
		Drives: []DriveInfo{
			{ID: testChannelID, Title: "Camera", Kind: "personal", IsActive: true},
			{ID: 42, Title: "Shared", Kind: "shared", IsActive: false},
		},
	}
	got, err := json.Marshal(payload)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	assertGolden(t, "drives.json", got)
}

func TestGoldenDriveState(t *testing.T) {
	payload := DriveState{
		Status:          "ready",
		ActiveChannelID: testChannelID,
	}
	got, err := json.Marshal(payload)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	assertGolden(t, "drive_state.json", got)
}

func TestGoldenCandidates(t *testing.T) {
	payload := candidatesResponse{
		Candidates: []DriveCandidate{
			{ID: testChannelID, Title: "TDrive", CreatedAt: 1793491200, HasActivity: true, Recommended: true},
			{ID: 42, Title: "Old", CreatedAt: 1700000000, HasActivity: false, Recommended: false},
		},
	}
	got, err := json.Marshal(payload)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	assertGolden(t, "candidates.json", got)
}
