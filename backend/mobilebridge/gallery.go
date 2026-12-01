package mobilebridge

import (
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"strconv"
	"time"

	projection "TDrive/backend/projection"
	readservice "TDrive/backend/services/read"
)

const (
	galleryRequestTimeout = 10 * time.Second
	defaultGalleryLimit   = 100
	maxGalleryLimit       = 500
	maxGalleryNeighbors   = 200
)

// GalleryReader provides read-only access to gallery timelines, pages, folders,
// and item locations for a channel.
type GalleryReader interface {
	MediaTimelineSummary(ctx context.Context, channelID int64) (projection.GalleryTimeline, error)
	MediaTimelineAnchors(ctx context.Context, channelID int64, generation string) (projection.GalleryTimeline, error)
	MediaPage(ctx context.Context, channelID int64, cursor string, limit int) (readservice.GalleryPage, error)
	MediaFolders(ctx context.Context, channelID int64) ([]projection.GalleryFolder, error)
	MediaFolderTimeline(ctx context.Context, channelID int64, folderID string) (projection.GalleryTimeline, error)
	MediaFolderPage(ctx context.Context, channelID int64, folderID, cursor string, limit int) (readservice.GalleryPage, error)
	LocateMedia(ctx context.Context, channelID, msgID int64, generation string) (projection.GalleryLocation, error)
	MediaNeighbors(ctx context.Context, channelID, msgID int64, before, after int, generation string) (readservice.GalleryPage, error)
}

type apiError struct {
	Error string `json:"error"`
	Code  string `json:"code"`
}

// NewGalleryMux returns an HTTP handler serving read-only /v1/gallery/* routes.
func NewGalleryMux(r GalleryReader, activeChannel func() int64) http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("GET /v1/gallery/timeline", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()

		tl, err := r.MediaTimelineSummary(ctx, channelID)
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, err.Error(), "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, normalizeTimeline(tl))
	}))

	mux.HandleFunc("GET /v1/gallery/anchors", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()

		generation := req.URL.Query().Get("generation")
		tl, err := r.MediaTimelineAnchors(ctx, channelID, generation)
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, err.Error(), "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, normalizeTimeline(tl))
	}))

	mux.HandleFunc("GET /v1/gallery/page", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		q := req.URL.Query()
		limit, ok := parseBoundedInt(q, "limit", 1, maxGalleryLimit, defaultGalleryLimit)
		if !ok {
			writeAPIError(w, http.StatusBadRequest, "invalid limit", "bad_request")
			return
		}

		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()

		page, err := r.MediaPage(ctx, channelID, q.Get("cursor"), limit)
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, err.Error(), "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, pageToWire(page))
	}))

	mux.HandleFunc("GET /v1/gallery/folders", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()

		folders, err := r.MediaFolders(ctx, channelID)
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, err.Error(), "internal")
			return
		}
		if folders == nil {
			folders = []projection.GalleryFolder{}
		}
		writeEncodedJSON(w, http.StatusOK, folders)
	}))

	mux.HandleFunc("GET /v1/gallery/folder/{id}/timeline", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()

		folderID := normalizeFolderID(req.PathValue("id"))
		tl, err := r.MediaFolderTimeline(ctx, channelID, folderID)
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, err.Error(), "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, normalizeTimeline(tl))
	}))

	mux.HandleFunc("GET /v1/gallery/folder/{id}/page", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		q := req.URL.Query()
		limit, ok := parseBoundedInt(q, "limit", 1, maxGalleryLimit, defaultGalleryLimit)
		if !ok {
			writeAPIError(w, http.StatusBadRequest, "invalid limit", "bad_request")
			return
		}

		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()

		folderID := normalizeFolderID(req.PathValue("id"))
		page, err := r.MediaFolderPage(ctx, channelID, folderID, q.Get("cursor"), limit)
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, err.Error(), "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, pageToWire(page))
	}))

	mux.HandleFunc("GET /v1/gallery/locate", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		q := req.URL.Query()
		msgID, ok := parsePositiveInt64(q.Get("msg_id"))
		if !ok {
			writeAPIError(w, http.StatusBadRequest, "invalid msg_id", "bad_request")
			return
		}

		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()

		loc, err := r.LocateMedia(ctx, channelID, msgID, q.Get("generation"))
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, err.Error(), "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, loc)
	}))

	mux.HandleFunc("GET /v1/gallery/neighbors", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		q := req.URL.Query()
		msgID, ok := parsePositiveInt64(q.Get("msg_id"))
		if !ok {
			writeAPIError(w, http.StatusBadRequest, "invalid msg_id", "bad_request")
			return
		}
		before, ok := parseBoundedInt(q, "before", 0, maxGalleryNeighbors, 0)
		if !ok {
			writeAPIError(w, http.StatusBadRequest, "invalid before", "bad_request")
			return
		}
		after, ok := parseBoundedInt(q, "after", 0, maxGalleryNeighbors, 0)
		if !ok {
			writeAPIError(w, http.StatusBadRequest, "invalid after", "bad_request")
			return
		}

		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()

		page, err := r.MediaNeighbors(ctx, channelID, msgID, before, after, q.Get("generation"))
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, err.Error(), "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, pageToWire(page))
	}))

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

func withChannel(activeChannel func() int64, fn func(w http.ResponseWriter, r *http.Request, channelID int64)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var channelID int64
		if activeChannel != nil {
			channelID = activeChannel()
		}
		if channelID == 0 {
			writeAPIError(w, http.StatusServiceUnavailable, "no active drive", "unavailable")
			return
		}
		fn(w, r, channelID)
	}
}

func normalizeFolderID(id string) string {
	if id == "root" {
		return ""
	}
	return id
}

func normalizeTimeline(t projection.GalleryTimeline) projection.GalleryTimeline {
	if t.Buckets == nil {
		t.Buckets = []projection.GalleryBucket{}
	}
	if t.Anchors == nil {
		t.Anchors = []projection.GalleryAnchor{}
	}
	return t
}

func parseBoundedInt(q url.Values, key string, minVal, maxVal, defaultVal int) (int, bool) {
	if !q.Has(key) {
		return defaultVal, true
	}
	v, err := strconv.Atoi(q.Get(key))
	if err != nil || v < minVal || v > maxVal {
		return 0, false
	}
	return v, true
}

func parsePositiveInt64(raw string) (int64, bool) {
	v, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || v <= 0 {
		return 0, false
	}
	return v, true
}

func writeAPIError(w http.ResponseWriter, status int, msg, code string) {
	writeEncodedJSON(w, status, apiError{Error: msg, Code: code})
}

func writeEncodedJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

type statusInterceptWriter struct {
	http.ResponseWriter
	intercepted int
}

func (w *statusInterceptWriter) WriteHeader(code int) {
	if code == http.StatusNotFound || code == http.StatusMethodNotAllowed {
		w.intercepted = code
		return
	}
	w.ResponseWriter.WriteHeader(code)
}

func (w *statusInterceptWriter) Write(b []byte) (int, error) {
	if w.intercepted != 0 {
		return len(b), nil
	}
	return w.ResponseWriter.Write(b)
}
