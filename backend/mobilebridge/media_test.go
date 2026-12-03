package mobilebridge

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

type fakeMedia struct {
	res    MediaOpenResult
	err    error
	closed string
}

func (f *fakeMedia) Open(context.Context, int64, int64) (MediaOpenResult, error) {
	return f.res, f.err
}
func (f *fakeMedia) Close(t string) error { f.closed = t; return nil }

func postMedia(h http.Handler, path, body string) *httptest.ResponseRecorder {
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, path, strings.NewReader(body)))
	return rec
}

func TestMediaOpenGolden(t *testing.T) {
	f := &fakeMedia{res: MediaOpenResult{
		Token:         "tok123",
		URL:           "http://127.0.0.1:5555/media/tok123",
		HLSURL:        "http://127.0.0.1:5555/hls/tok123/index.m3u8",
		ThumbnailURL:  "http://127.0.0.1:5555/media/tok123/thumb",
		MimeType:      "video/mp4",
		SupportsRange: true,
		Name:          "clip.mp4",
	}}
	rec := postMedia(NewMediaMux(f, func() int64 { return testChannelID }), "/v1/media/open", `{"msg_id":5}`)
	if rec.Code != 200 {
		t.Fatalf("code %d body %s", rec.Code, rec.Body)
	}
	var got MediaOpenResult
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if got != f.res {
		t.Fatalf("round trip mismatch:\ngot  %+v\nwant %+v", got, f.res)
	}
}

func TestMediaOpenBadMsgID(t *testing.T) {
	h := NewMediaMux(&fakeMedia{}, func() int64 { return testChannelID })
	for _, body := range []string{`{"msg_id":0}`, `{"msg_id":-3}`, `not json`} {
		if rec := postMedia(h, "/v1/media/open", body); rec.Code != 400 {
			t.Fatalf("body %q code %d", body, rec.Code)
		}
	}
}

func TestMediaOpenNotReady(t *testing.T) {
	f := &fakeMedia{err: ErrBackendNotReady}
	rec := postMedia(NewMediaMux(f, func() int64 { return testChannelID }), "/v1/media/open", `{"msg_id":5}`)
	if rec.Code != 503 {
		t.Fatalf("code %d", rec.Code)
	}
	var e apiError
	if err := json.Unmarshal(rec.Body.Bytes(), &e); err != nil || e.Code != "unavailable" {
		t.Fatalf("body %s err %v", rec.Body, err)
	}
}

func TestMediaOpenErrorHidesToken(t *testing.T) {
	f := &fakeMedia{res: MediaOpenResult{Token: "SECRET", URL: "http://x/SECRET"}, err: errors.New("boom SECRET http://x/SECRET")}
	rec := postMedia(NewMediaMux(f, func() int64 { return testChannelID }), "/v1/media/open", `{"msg_id":5}`)
	if rec.Code != 500 {
		t.Fatalf("code %d", rec.Code)
	}
	if strings.Contains(rec.Body.String(), "SECRET") {
		t.Fatalf("error body leaked secret: %s", rec.Body)
	}
}

func TestMediaCloseUnknownToken(t *testing.T) {
	f := &fakeMedia{}
	rec := postMedia(NewMediaMux(f, func() int64 { return testChannelID }), "/v1/media/close", `{"token":"nope"}`)
	if rec.Code != 200 {
		t.Fatalf("code %d", rec.Code)
	}
	var ok okResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &ok); err != nil || !ok.OK {
		t.Fatalf("body %s err %v", rec.Body, err)
	}
	if f.closed != "nope" {
		t.Fatalf("closed %q", f.closed)
	}
}

func TestMediaCloseBadBody(t *testing.T) {
	rec := postMedia(NewMediaMux(&fakeMedia{}, nil), "/v1/media/close", "nope")
	if rec.Code != 400 {
		t.Fatalf("code %d", rec.Code)
	}
}
