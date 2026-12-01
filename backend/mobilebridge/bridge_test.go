package mobilebridge

import (
	"io"
	"net"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func doRequest(t *testing.T, method, url, host, token string) (*http.Response, string) {
	t.Helper()
	req, err := http.NewRequest(method, url, nil)
	if err != nil {
		t.Fatalf("NewRequest(%s %s): %v", method, url, err)
	}
	if host != "" {
		req.Host = host
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("Do(%s %s): %v", method, url, err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("ReadAll: %v", err)
	}
	return resp, string(body)
}

func TestStatusRequiresToken(t *testing.T) {
	b := New(nil)
	info, err := b.Start()
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	t.Cleanup(func() { _ = b.Stop() })

	if len(info.Token) != 64 {
		t.Fatalf("expected 64-char hex token, got %d chars", len(info.Token))
	}

	url := "http://" + b.Addr() + "/v1/status"

	resp, body := doRequest(t, http.MethodGet, url, "", "")
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("no header: want 401, got %d (%s)", resp.StatusCode, body)
	}

	resp, body = doRequest(t, http.MethodGet, url, "", strings.Repeat("0", 64))
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("wrong token: want 401, got %d (%s)", resp.StatusCode, body)
	}

	resp, body = doRequest(t, http.MethodGet, url, "", info.Token)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("valid token: want 200, got %d (%s)", resp.StatusCode, body)
	}
	if body != `{"ok":true}` {
		t.Fatalf("valid token body: want %q, got %q", `{"ok":true}`, body)
	}
	if got := resp.Header.Get("Cache-Control"); got != "no-store" {
		t.Fatalf("Cache-Control: want no-store, got %q", got)
	}
	if got := resp.Header.Get("X-Content-Type-Options"); got != "nosniff" {
		t.Fatalf("X-Content-Type-Options: want nosniff, got %q", got)
	}
}

func TestRejectsForeignHost(t *testing.T) {
	b := New(nil)
	info, err := b.Start()
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	t.Cleanup(func() { _ = b.Stop() })

	url := "http://" + b.Addr() + "/v1/status"
	resp, body := doRequest(t, http.MethodGet, url, "evil.example", info.Token)
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("foreign host: want 403, got %d (%s)", resp.StatusCode, body)
	}
}

func TestStartIdempotentAndStopTwice(t *testing.T) {
	b := New(nil)
	if err := b.Stop(); err != nil {
		t.Fatalf("Stop before Start: %v", err)
	}

	info1, err := b.Start()
	if err != nil {
		t.Fatalf("first Start: %v", err)
	}
	info2, err := b.Start()
	if err != nil {
		t.Fatalf("second Start: %v", err)
	}
	if info1 != info2 {
		t.Fatalf("Start not idempotent: %+v != %+v", info1, info2)
	}

	addr := b.Addr()
	if addr == "" {
		t.Fatal("Addr() empty while running")
	}

	if err := b.Stop(); err != nil {
		t.Fatalf("first Stop: %v", err)
	}
	if err := b.Stop(); err != nil {
		t.Fatalf("second Stop: %v", err)
	}
	if got := b.Addr(); got != "" {
		t.Fatalf("Addr() after Stop: want empty, got %q", got)
	}

	conn, err := net.DialTimeout("tcp", addr, time.Second)
	if err == nil {
		_ = conn.Close()
		t.Fatalf("expected connection refused on %s after Stop", addr)
	}
}

func TestListensOnLoopbackOnly(t *testing.T) {
	b := New(nil)
	if _, err := b.Start(); err != nil {
		t.Fatalf("Start: %v", err)
	}
	t.Cleanup(func() { _ = b.Stop() })

	addr := b.Addr()
	if !strings.HasPrefix(addr, "127.0.0.1:") {
		t.Fatalf("Addr() = %q, want 127.0.0.1: prefix", addr)
	}
}

func TestNoCORSHeaders(t *testing.T) {
	b := New(nil)
	info, err := b.Start()
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	t.Cleanup(func() { _ = b.Stop() })

	url := "http://" + b.Addr() + "/v1/status"
	resp, _ := doRequest(t, http.MethodGet, url, "", info.Token)
	if _, ok := resp.Header["Access-Control-Allow-Origin"]; ok {
		t.Fatalf("unexpected Access-Control-Allow-Origin header: %v", resp.Header["Access-Control-Allow-Origin"])
	}
}

func TestDelegatesToHandler(t *testing.T) {
	var invoked atomic.Bool
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		invoked.Store(true)
		if r.URL.Path != "/v1/ping" {
			http.NotFound(w, r)
			return
		}
		_, _ = io.WriteString(w, "hi")
	})

	b := New(h)
	info, err := b.Start()
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	t.Cleanup(func() { _ = b.Stop() })

	url := "http://" + b.Addr() + "/v1/ping"

	resp, body := doRequest(t, http.MethodGet, url, "", "wrong-token")
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("unauthorized /v1/ping: want 401, got %d (%s)", resp.StatusCode, body)
	}
	if invoked.Load() {
		t.Fatal("handler was invoked for unauthorized request")
	}

	resp, body = doRequest(t, http.MethodGet, url, "", info.Token)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("authorized /v1/ping: want 200, got %d (%s)", resp.StatusCode, body)
	}
	if body != "hi" {
		t.Fatalf("authorized /v1/ping body: want %q, got %q", "hi", body)
	}
	if !invoked.Load() {
		t.Fatal("handler was not invoked for authorized request")
	}
}

func TestTokenChangesPerStart(t *testing.T) {
	b := New(nil)

	info1, err := b.Start()
	if err != nil {
		t.Fatalf("first Start: %v", err)
	}
	if err := b.Stop(); err != nil {
		t.Fatalf("Stop: %v", err)
	}

	info2, err := b.Start()
	if err != nil {
		t.Fatalf("second Start: %v", err)
	}
	t.Cleanup(func() { _ = b.Stop() })

	if info1.Token == info2.Token {
		t.Fatalf("expected different tokens across restarts, both were %q", info1.Token)
	}
}
