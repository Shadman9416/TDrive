package mobilebridge

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
)

type fakeSync struct {
	resumed, paused int
	synced          []int64
	err             error
}

func (f *fakeSync) ResumeLiveSync() { f.resumed++ }
func (f *fakeSync) PauseLiveSync()  { f.paused++ }
func (f *fakeSync) SyncChannel(_ context.Context, id int64) error {
	f.synced = append(f.synced, id)
	return f.err
}

func postSync(h http.Handler, path string) *httptest.ResponseRecorder {
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, path, nil))
	return rec
}

func TestSyncResumesAndPulls(t *testing.T) {
	f := &fakeSync{}
	rec := postSync(NewSyncMux(f, func() int64 { return 7 }), "/v1/sync")
	if rec.Code != 200 || f.resumed != 1 || len(f.synced) != 1 || f.synced[0] != 7 {
		t.Fatalf("code %d resumed %d synced %v", rec.Code, f.resumed, f.synced)
	}
}

func TestSyncNoActiveDrive(t *testing.T) {
	f := &fakeSync{}
	rec := postSync(NewSyncMux(f, func() int64 { return 0 }), "/v1/sync")
	if rec.Code != http.StatusConflict || f.resumed != 0 || len(f.synced) != 0 {
		t.Fatalf("code %d resumed %d synced %v", rec.Code, f.resumed, f.synced)
	}
}

func TestSyncFailureIsGeneric(t *testing.T) {
	f := &fakeSync{err: errors.New("secret token path")}
	rec := postSync(NewSyncMux(f, func() int64 { return 7 }), "/v1/sync")
	if rec.Code != http.StatusBadGateway || rec.Body.String() == "" ||
		contains(rec.Body.String(), "secret") {
		t.Fatalf("code %d body %s", rec.Code, rec.Body)
	}
}

func TestSyncPause(t *testing.T) {
	f := &fakeSync{}
	rec := postSync(NewSyncMux(f, func() int64 { return 7 }), "/v1/sync/pause")
	if rec.Code != 200 || f.paused != 1 {
		t.Fatalf("code %d paused %d", rec.Code, f.paused)
	}
}

func contains(s, sub string) bool {
	for i := 0; i+len(sub) <= len(s); i++ {
		if s[i:i+len(sub)] == sub {
			return true
		}
	}
	return false
}
