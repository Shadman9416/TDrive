package mobilebridge

import (
	"context"
	"errors"
	"net/http"

	"TDrive/backend/media"
)

// MediaBackend hands out the capability used to stream a video for the active
// drive. The capability token is a secret: it is never logged or echoed in an
// error.
type MediaBackend interface {
	Open(ctx context.Context, channelID, msgID int64) (MediaOpenResult, error)
	Close(token string) error
}

// MediaOpenResult is the wire shape returned to the client after a successful
// open. URL is the loopback byte stream; HLSURL is set only for containers a
// player cannot open directly (e.g. Matroska) and points at a remuxed playlist.
type MediaOpenResult struct {
	Token         string `json:"token"`
	URL           string `json:"url"`
	HLSURL        string `json:"hls_url"`
	ThumbnailURL  string `json:"thumbnail_url"`
	MimeType      string `json:"mime_type"`
	SupportsRange bool   `json:"supports_range"`
	Name          string `json:"name"`
}

type openMediaRequest struct {
	MsgID int64 `json:"msg_id"`
}

type closeMediaRequest struct {
	Token string `json:"token"`
}

// NewMediaMux serves POST /v1/media/open and /close.
func NewMediaMux(b MediaBackend, activeChannel func() int64) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/media/open", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		var body openMediaRequest
		if !decodeAuthJSON(w, req, &body) {
			return
		}
		if body.MsgID <= 0 {
			writeAPIError(w, http.StatusBadRequest, "invalid msg_id", "bad_request")
			return
		}
		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()
		res, err := b.Open(ctx, channelID, body.MsgID)
		if err != nil {
			if errors.Is(err, ErrBackendNotReady) {
				writeAPIError(w, http.StatusServiceUnavailable, "media not ready", "unavailable")
				return
			}
			// Never echo the underlying error: it can carry the capability
			// token or a loopback URL.
			writeAPIError(w, http.StatusInternalServerError, "could not open media", "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, res)
	}))
	mux.HandleFunc("POST /v1/media/close", func(w http.ResponseWriter, req *http.Request) {
		var body closeMediaRequest
		if !decodeAuthJSON(w, req, &body) {
			return
		}
		// Closing an unknown token is not an error: the client may be
		// releasing a session the backend already dropped.
		_ = b.Close(body.Token)
		writeEncodedJSON(w, http.StatusOK, okResponse{OK: true})
	})
	return mux
}

// coreMedia adapts the engine's media.Service to the bridge.
type coreMedia struct {
	eng interface {
		MediaService() *media.Service
		CloseMediaSessions()
	}
	active func() int64
}

func (c *coreMedia) Open(ctx context.Context, channelID, msgID int64) (MediaOpenResult, error) {
	if channelID != c.active() {
		return MediaOpenResult{}, ErrBackendNotReady
	}
	// The session must outlive this request, so it is rooted in the process
	// context, not the HTTP request context.
	res, err := c.eng.MediaService().Open(context.Background(), channelID, msgID)
	if err != nil {
		return MediaOpenResult{}, err
	}
	return MediaOpenResult{
		Token:         res.Token,
		URL:           res.URL,
		HLSURL:        res.HLSURL,
		ThumbnailURL:  res.ThumbnailURL,
		MimeType:      res.MimeType,
		SupportsRange: res.SupportsRange,
		Name:          res.Name,
	}, nil
}

func (c *coreMedia) Close(token string) error {
	return c.eng.MediaService().CloseSession(token)
}
