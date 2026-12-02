package mobilebridge

import (
	"context"
	"errors"
	"net/http"
	"sync"

	"TDrive/backend/galleryimage"
	fileservice "TDrive/backend/services/file"
)

// ImageBackend hands out the capability used to fetch thumbnails and previews
// for the active drive. The capability token is a secret: it is never logged
// or echoed in an error.
type ImageBackend interface {
	Open(ctx context.Context, channelID int64) (galleryimage.OpenResult, error)
	Close(token string)
	Revoke()
}

type closeImagesRequest struct {
	Token string `json:"token"`
}

// NewImageMux serves POST /v1/gallery/images/open and /close.
func NewImageMux(b ImageBackend, activeChannel func() int64) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/gallery/images/open", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()
		res, err := b.Open(ctx, channelID)
		if err != nil {
			if errors.Is(err, ErrBackendNotReady) {
				writeAPIError(w, http.StatusServiceUnavailable, "images not ready", "unavailable")
				return
			}
			writeAPIError(w, http.StatusInternalServerError, "could not open images", "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, res)
	}))
	mux.HandleFunc("POST /v1/gallery/images/close", func(w http.ResponseWriter, req *http.Request) {
		var body closeImagesRequest
		if !decodeAuthJSON(w, req, &body) {
			return
		}
		b.Close(body.Token)
		writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
	})
	return mux
}

// coreImages adapts one lazily created galleryimage.Server to the engine.
type coreImages struct {
	mu     sync.Mutex
	server *galleryimage.Server
	files  func() *fileservice.Service
	active func() int64
}

func (c *coreImages) Open(ctx context.Context, channelID int64) (galleryimage.OpenResult, error) {
	svc := c.files()
	if svc == nil || channelID != c.active() {
		return galleryimage.OpenResult{}, ErrBackendNotReady
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.server == nil {
		c.server = galleryimage.NewServer()
	}
	// The session must outlive this request, so it is rooted in the process
	// context, not the HTTP request context.
	return c.server.Open(context.Background(), channelID, func(ctx context.Context, channel, msgID, revision int64, kind string) (fileservice.Rendition, error) {
		if channel != c.active() {
			return fileservice.Rendition{}, fileservice.ErrRenditionStale
		}
		return svc.Rendition(ctx, channel, msgID, revision, kind)
	})
}

func (c *coreImages) Close(token string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.server != nil {
		c.server.CloseSession(token)
	}
}

func (c *coreImages) Revoke() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.server != nil {
		c.server.Revoke()
	}
}

func (c *coreImages) shutdown() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.server != nil {
		_ = c.server.Close()
		c.server = nil
	}
}
