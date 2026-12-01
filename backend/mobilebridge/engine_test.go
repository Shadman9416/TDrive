package mobilebridge

import (
	"context"
	"errors"
	"io"
	"net/http"
	"testing"
)

type fakeEngine struct {
	GalleryReader
	closed int
}

func (f *fakeEngine) ActiveChannelID() int64 { return 0 }
func (f *fakeEngine) Close()                 { f.closed++ }

func get(t *testing.T, inf Info, host, path, token string) (int, string) {
	t.Helper()
	req, _ := http.NewRequest("GET", "http://"+host+path, nil)
	req.Header.Set("Authorization", "Bearer "+token)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, string(b)
}

func TestStartEngineServesAndStops(t *testing.T) {
	defer StopEngine()
	fe := &fakeEngine{}
	b, inf, err := StartEngine("d", "c", func(context.Context, string, string) (Engine, error) { return fe, nil })
	if err != nil {
		t.Fatal(err)
	}
	if code, _ := get(t, inf, b.Addr(), "/v1/status", inf.Token); code != 200 {
		t.Fatalf("status %d", code)
	}
	if code, body := get(t, inf, b.Addr(), "/v1/gallery/timeline", inf.Token); code != 503 {
		t.Fatalf("want 503 without drive, got %d %s", code, body)
	}
	_, inf2, err := StartEngine("d", "c", nil)
	if err != nil || inf2 != inf {
		t.Fatalf("second start must return the running bridge: %v", err)
	}
	StopEngine()
	StopEngine()
	if fe.closed != 1 {
		t.Fatalf("engine closed %d times", fe.closed)
	}
	if b.Addr() != "" {
		t.Fatal("still listening")
	}
}

func TestStartEngineFactoryErrorLeavesNothing(t *testing.T) {
	defer StopEngine()
	_, _, err := StartEngine("d", "c", func(context.Context, string, string) (Engine, error) { return nil, errors.New("boom") })
	if err == nil {
		t.Fatal("want error")
	}
	runMu.Lock()
	defer runMu.Unlock()
	if running != nil {
		t.Fatal("state left behind")
	}
}

func TestStartEngineRequiresDirs(t *testing.T) {
	if _, _, err := StartEngine("", "c", nil); err == nil {
		t.Fatal("want error for empty data dir")
	}
	if _, _, err := StartEngine("d", "", nil); err == nil {
		t.Fatal("want error for empty cache dir")
	}
}
