package mobilebridge

import (
	"net/http"

	"TDrive/backend/thumbnail"
)

// thumbCacheBytes is how much thumbnail data stays on the phone (LRU beyond it).
const thumbCacheBytes = 1 << 30

// CacheBackend reports and clears the on-disk thumbnail cache.
type CacheBackend interface {
	Usage() (used, maxBytes int64, entries int)
	Clear() error
}

type cacheUsage struct {
	UsedBytes int64 `json:"used_bytes"`
	MaxBytes  int64 `json:"max_bytes"`
	Entries   int   `json:"entries"`
}

// NewCacheMux serves GET /v1/cache and POST /v1/cache/clear.
func NewCacheMux(c CacheBackend) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/cache", func(w http.ResponseWriter, _ *http.Request) {
		used, max, n := c.Usage()
		writeEncodedJSON(w, http.StatusOK, cacheUsage{UsedBytes: used, MaxBytes: max, Entries: n})
	})
	mux.HandleFunc("POST /v1/cache/clear", func(w http.ResponseWriter, _ *http.Request) {
		if err := c.Clear(); err != nil {
			writeAPIError(w, http.StatusInternalServerError, "could not clear cache", "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
	})
	return mux
}

var _ CacheBackend = (*thumbnail.Cache)(nil)
