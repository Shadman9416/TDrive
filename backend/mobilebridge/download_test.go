package mobilebridge

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	fileservice "TDrive/backend/services/file"
)

type fakeDownloadService struct {
	mu        sync.Mutex
	started   chan struct{}
	release   chan struct{}
	listItems []fileservice.ResumableDownload
	discarded []string
	result    func(ctx context.Context, channelID int64, msgID int, dest string) fileservice.DownloadResult
}

func newFakeDownloadService() *fakeDownloadService {
	return &fakeDownloadService{
		started: make(chan struct{}, 4),
		release: make(chan struct{}),
	}
}

func (f *fakeDownloadService) StartResumableDownload(ctx context.Context, channelID int64, msgID, _ int, choose fileservice.ChooseSavePathFunc) fileservice.DownloadResult {
	dest, err := choose("report.pdf")
	if err != nil {
		return fileservice.DownloadResult{Status: "error", Message: "choose failed", Err: err}
	}
	select {
	case f.started <- struct{}{}:
	default:
	}

	if f.release != nil {
		select {
		case <-f.release:
		case <-ctx.Done():
			return fileservice.DownloadResult{Status: "canceled", Err: ctx.Err()}
		}
	}

	f.mu.Lock()
	fn := f.result
	f.mu.Unlock()
	if fn != nil {
		return fn(ctx, channelID, msgID, dest)
	}
	if err := os.WriteFile(dest, []byte("hello world"), 0o600); err != nil {
		return fileservice.DownloadResult{Status: "error", Message: "write failed", Err: err}
	}
	return fileservice.DownloadResult{
		Status:    "ok",
		SavedPath: dest,
		JobID:     "job-1",
	}
}

func (f *fakeDownloadService) ListResumableDownloads(context.Context) ([]fileservice.ResumableDownload, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]fileservice.ResumableDownload, len(f.listItems))
	copy(out, f.listItems)
	return out, nil
}

func (f *fakeDownloadService) DiscardResumableDownload(_ context.Context, jobID string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.discarded = append(f.discarded, jobID)
	return nil
}

func (f *fakeDownloadService) setListItems(items ...fileservice.ResumableDownload) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.listItems = items
}

func (f *fakeDownloadService) discardedIDs() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]string, len(f.discarded))
	copy(out, f.discarded)
	return out
}

func doDownloadReq(h http.Handler, method, path, body string) *httptest.ResponseRecorder {
	rec := httptest.NewRecorder()
	var req *http.Request
	if body != "" {
		req = httptest.NewRequest(method, path, strings.NewReader(body))
	} else {
		req = httptest.NewRequest(method, path, nil)
	}
	h.ServeHTTP(rec, req)
	return rec
}

func pollDownloadStatus(t *testing.T, h http.Handler, id string, wantState string) DownloadStatus {
	t.Helper()
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		rec := doDownloadReq(h, http.MethodGet, "/v1/downloads/"+id, "")
		if rec.Code != http.StatusOK {
			t.Fatalf("status code %d body %s", rec.Code, rec.Body)
		}
		var st DownloadStatus
		if err := json.Unmarshal(rec.Body.Bytes(), &st); err != nil {
			t.Fatalf("unmarshal status: %v", err)
		}
		if st.State == wantState {
			return st
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for download %s to reach state %q", id, wantState)
	return DownloadStatus{}
}

func TestDownloadSuccess(t *testing.T) {
	dir := t.TempDir()
	fake := newFakeDownloadService()
	close(fake.release)

	mgr := NewDownloadManager(func() DownloadService { return fake }, func() (string, error) { return dir, nil })
	h := NewDownloadMux(mgr, func() int64 { return testChannelID })

	rec := doDownloadReq(h, http.MethodPost, "/v1/downloads", `{"msg_id":42}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("start code %d body %s", rec.Code, rec.Body)
	}
	var startResp startDownloadResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &startResp); err != nil || startResp.ID == "" {
		t.Fatalf("invalid start response %s err %v", rec.Body, err)
	}

	st := pollDownloadStatus(t, h, startResp.ID, "done")
	if st.Path == "" || !strings.HasPrefix(st.Path, dir+string(filepath.Separator)) {
		t.Fatalf("unexpected path %q (dir %q)", st.Path, dir)
	}
	if _, err := os.Stat(st.Path); err != nil {
		t.Fatalf("saved file missing: %v", err)
	}
	if st.Total <= 0 || st.Bytes != st.Total {
		t.Fatalf("expected bytes==total > 0, got bytes=%d total=%d", st.Bytes, st.Total)
	}
}

func TestDownloadProgressWhileRunning(t *testing.T) {
	dir := t.TempDir()
	fake := newFakeDownloadService()
	fake.setListItems(fileservice.ResumableDownload{
		JobID:         "job-40",
		ChannelID:     testChannelID,
		LogicalMsgID:  55,
		Status:        "downloading",
		VerifiedBytes: 40,
		TotalBytes:    100,
	})

	mgr := NewDownloadManager(func() DownloadService { return fake }, func() (string, error) { return dir, nil })
	h := NewDownloadMux(mgr, func() int64 { return testChannelID })

	rec := doDownloadReq(h, http.MethodPost, "/v1/downloads", `{"msg_id":55}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("start code %d body %s", rec.Code, rec.Body)
	}
	var startResp startDownloadResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &startResp)

	<-fake.started
	stRec := doDownloadReq(h, http.MethodGet, "/v1/downloads/"+startResp.ID, "")
	if stRec.Code != http.StatusOK {
		t.Fatalf("status code %d body %s", stRec.Code, stRec.Body)
	}
	var st DownloadStatus
	if err := json.Unmarshal(stRec.Body.Bytes(), &st); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if st.State != "running" || st.Bytes != 40 || st.Total != 100 || st.Path != "" {
		t.Fatalf("unexpected running status: %+v", st)
	}

	close(fake.release)
	pollDownloadStatus(t, h, startResp.ID, "done")
}

func TestDownloadBusySecondStart(t *testing.T) {
	dir := t.TempDir()
	fake := newFakeDownloadService()

	mgr := NewDownloadManager(func() DownloadService { return fake }, func() (string, error) { return dir, nil })
	h := NewDownloadMux(mgr, func() int64 { return testChannelID })

	rec1 := doDownloadReq(h, http.MethodPost, "/v1/downloads", `{"msg_id":10}`)
	if rec1.Code != http.StatusAccepted {
		t.Fatalf("first start code %d", rec1.Code)
	}
	var startResp startDownloadResponse
	_ = json.Unmarshal(rec1.Body.Bytes(), &startResp)
	<-fake.started

	rec2 := doDownloadReq(h, http.MethodPost, "/v1/downloads", `{"msg_id":11}`)
	if rec2.Code != http.StatusConflict {
		t.Fatalf("second start code %d body %s", rec2.Code, rec2.Body)
	}
	var apiErr apiError
	if err := json.Unmarshal(rec2.Body.Bytes(), &apiErr); err != nil || apiErr.Code != "busy" {
		t.Fatalf("unexpected busy error: %s err %v", rec2.Body, err)
	}

	close(fake.release)
	pollDownloadStatus(t, h, startResp.ID, "done")
}

func TestDownloadCancelWhileRunning(t *testing.T) {
	dir := t.TempDir()
	fake := newFakeDownloadService()
	fake.setListItems(fileservice.ResumableDownload{
		JobID:        "job-cancel-1",
		ChannelID:    testChannelID,
		LogicalMsgID: 77,
		Status:       "paused",
	})

	mgr := NewDownloadManager(func() DownloadService { return fake }, func() (string, error) { return dir, nil })
	h := NewDownloadMux(mgr, func() int64 { return testChannelID })

	rec := doDownloadReq(h, http.MethodPost, "/v1/downloads", `{"msg_id":77}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("start code %d", rec.Code)
	}
	var startResp startDownloadResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &startResp)
	<-fake.started

	cRec := doDownloadReq(h, http.MethodPost, "/v1/downloads/"+startResp.ID+"/cancel", "")
	if cRec.Code != http.StatusOK {
		t.Fatalf("cancel code %d body %s", cRec.Code, cRec.Body)
	}
	var cResp cancelDownloadResponse
	if err := json.Unmarshal(cRec.Body.Bytes(), &cResp); err != nil || cResp.State != "cancelled" {
		t.Fatalf("unexpected cancel body %s err %v", cRec.Body, err)
	}

	st := pollDownloadStatus(t, h, startResp.ID, "cancelled")
	if st.Path != "" {
		t.Fatalf("expected empty path on cancelled, got %q", st.Path)
	}

	discarded := fake.discardedIDs()
	if len(discarded) != 1 || discarded[0] != "job-cancel-1" {
		t.Fatalf("expected DiscardResumableDownload(job-cancel-1), got %v", discarded)
	}

	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatalf("readdir: %v", err)
	}
	if len(entries) != 0 {
		t.Fatalf("expected destination subdir removed, found %d entries", len(entries))
	}
}

func TestDownloadFailureHidesInternalError(t *testing.T) {
	dir := t.TempDir()
	fake := newFakeDownloadService()
	close(fake.release)
	fake.mu.Lock()
	fake.result = func(context.Context, int64, int, string) fileservice.DownloadResult {
		return fileservice.DownloadResult{
			Status:  "error",
			Message: "file is no longer available",
			Err:     errors.New("secret /var/data/internal/path failure"),
		}
	}
	fake.mu.Unlock()

	mgr := NewDownloadManager(func() DownloadService { return fake }, func() (string, error) { return dir, nil })
	h := NewDownloadMux(mgr, func() int64 { return testChannelID })

	rec := doDownloadReq(h, http.MethodPost, "/v1/downloads", `{"msg_id":99}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("start code %d", rec.Code)
	}
	var startResp startDownloadResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &startResp)

	st := pollDownloadStatus(t, h, startResp.ID, "failed")
	if st.Error != "file is no longer available" {
		t.Fatalf("unexpected error message %q", st.Error)
	}
	if strings.Contains(st.Error, "/var/data") || strings.Contains(st.Error, "secret") {
		t.Fatalf("internal Err leaked into Error: %q", st.Error)
	}
}

func TestDownloadUnavailableService(t *testing.T) {
	dir := t.TempDir()
	mgr := NewDownloadManager(func() DownloadService { return nil }, func() (string, error) { return dir, nil })
	h := NewDownloadMux(mgr, func() int64 { return testChannelID })

	rec := doDownloadReq(h, http.MethodPost, "/v1/downloads", `{"msg_id":12}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("start code %d body %s", rec.Code, rec.Body)
	}
	var startResp startDownloadResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &startResp)

	st := pollDownloadStatus(t, h, startResp.ID, "failed")
	if st.Error != "downloads unavailable" {
		t.Fatalf("expected downloads unavailable, got %q", st.Error)
	}
}

func TestDownloadBadRequestsAndNotFound(t *testing.T) {
	dir := t.TempDir()
	mgr := NewDownloadManager(func() DownloadService { return newFakeDownloadService() }, func() (string, error) { return dir, nil })
	h := NewDownloadMux(mgr, func() int64 { return testChannelID })

	for _, body := range []string{`{"msg_id":0}`, `{"msg_id":-5}`, `{bad`} {
		rec := doDownloadReq(h, http.MethodPost, "/v1/downloads", body)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("body %q expected 400, got %d", body, rec.Code)
		}
	}

	if rec := doDownloadReq(h, http.MethodGet, "/v1/downloads/unknown-id", ""); rec.Code != http.StatusNotFound {
		t.Fatalf("unknown get status expected 404, got %d", rec.Code)
	}
	if rec := doDownloadReq(h, http.MethodPost, "/v1/downloads/unknown-id/cancel", ""); rec.Code != http.StatusNotFound {
		t.Fatalf("unknown cancel expected 404, got %d", rec.Code)
	}
}

func TestDownloadNoActiveChannel(t *testing.T) {
	dir := t.TempDir()
	mgr := NewDownloadManager(func() DownloadService { return newFakeDownloadService() }, func() (string, error) { return dir, nil })
	h := NewDownloadMux(mgr, func() int64 { return 0 })

	rec := doDownloadReq(h, http.MethodPost, "/v1/downloads", `{"msg_id":5}`)
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("expected 503, got %d body %s", rec.Code, rec.Body)
	}
}

func TestDownloadPrunesOldFiles(t *testing.T) {
	dir := t.TempDir()
	oldFile := filepath.Join(dir, "stale.bin")
	if err := os.WriteFile(oldFile, []byte("old"), 0o600); err != nil {
		t.Fatalf("write old file: %v", err)
	}
	oldTime := time.Now().Add(-25 * time.Hour)
	if err := os.Chtimes(oldFile, oldTime, oldTime); err != nil {
		t.Fatalf("chtimes: %v", err)
	}

	fake := newFakeDownloadService()
	close(fake.release)
	mgr := NewDownloadManager(func() DownloadService { return fake }, func() (string, error) { return dir, nil })
	h := NewDownloadMux(mgr, func() int64 { return testChannelID })

	rec := doDownloadReq(h, http.MethodPost, "/v1/downloads", `{"msg_id":33}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("start code %d", rec.Code)
	}
	var startResp startDownloadResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &startResp)
	pollDownloadStatus(t, h, startResp.ID, "done")

	if _, err := os.Stat(oldFile); !os.IsNotExist(err) {
		t.Fatalf("expected stale file to be pruned, stat err=%v", err)
	}
}

func TestSanitiseDownloadName(t *testing.T) {
	longBase := strings.Repeat("a", 150) + ".tar.gz"
	longSanitised := sanitiseDownloadName(longBase)
	if len(longSanitised) > maxSanitisedNameBytes {
		t.Fatalf("long name exceeded %d bytes: %d", maxSanitisedNameBytes, len(longSanitised))
	}
	if !strings.HasSuffix(longSanitised, ".gz") {
		t.Fatalf("expected extension preserved, got %q", longSanitised)
	}

	cases := []struct {
		in   string
		want string
	}{
		{in: "../../etc/passwd", want: "passwd"},
		{in: `a/b\c.txt`, want: "b_c.txt"},
		{in: ".hidden", want: "hidden"},
		{in: "   ..file.txt", want: "file.txt"},
		{in: "", want: "file"},
		{in: "...", want: "file"},
		{in: "hi\x00there\n.bin", want: "hi_there_.bin"},
	}
	for _, tc := range cases {
		if got := sanitiseDownloadName(tc.in); got != tc.want {
			t.Errorf("sanitiseDownloadName(%q) = %q, want %q", tc.in, got, tc.want)
		}
	}
}
