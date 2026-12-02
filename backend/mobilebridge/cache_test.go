package mobilebridge

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"TDrive/backend/thumbnail"
)

func TestCacheRoutesAndClear(t *testing.T) {
	dir := t.TempDir()
	c := thumbnail.NewCache(dir, thumbCacheBytes)
	if err := c.Put("k1", []byte("hello")); err != nil {
		t.Fatal(err)
	}
	h := NewCacheMux(c)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/cache", nil))
	if rec.Code != 200 {
		t.Fatalf("code %d", rec.Code)
	}
	assertGolden(t, "cache_usage.json", rec.Body.Bytes())

	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/cache/clear", nil))
	if rec.Code != 200 {
		t.Fatalf("clear code %d", rec.Code)
	}
	if used, _, n := c.Usage(); used != 0 || n != 0 {
		t.Fatalf("after clear used=%d n=%d", used, n)
	}
	if _, ok := c.Get("k1"); ok {
		t.Fatal("entry survived clear")
	}
}

// The cache must survive an engine restart: a brand-new Cache on the same
// folder still serves what the old one stored.
func TestCacheSurvivesRestart(t *testing.T) {
	dir := t.TempDir()
	if err := thumbnail.NewCache(dir, thumbCacheBytes).Put("k1", []byte("hello")); err != nil {
		t.Fatal(err)
	}
	c2 := thumbnail.NewCache(dir, thumbCacheBytes)
	got, ok := c2.Get("k1")
	if !ok || string(got) != "hello" {
		t.Fatalf("lost after restart: %v %q", ok, got)
	}
	if used, max, n := c2.Usage(); used != 5 || n != 1 || max != thumbCacheBytes {
		t.Fatalf("usage %d %d %d", used, max, n)
	}
}
