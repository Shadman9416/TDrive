package mobilebridge

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"TDrive/backend/galleryimage"
	fileservice "TDrive/backend/services/file"
)

type fakeImages struct {
	res     galleryimage.OpenResult
	err     error
	closed  string
	revoked int
}

func (f *fakeImages) Open(context.Context, int64) (galleryimage.OpenResult, error) {
	return f.res, f.err
}
func (f *fakeImages) Close(t string) { f.closed = t }
func (f *fakeImages) Revoke()        { f.revoked++ }

func postImages(h http.Handler, path, body string) *httptest.ResponseRecorder {
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, path, strings.NewReader(body)))
	return rec
}

func TestImagesOpenGolden(t *testing.T) {
	f := &fakeImages{res: galleryimage.OpenResult{BaseURL: "http://127.0.0.1:5555/gallery/tok123", Token: "tok123", ChannelID: testChannelID}}
	rec := postImages(NewImageMux(f, func() int64 { return testChannelID }), "/v1/gallery/images/open", "")
	if rec.Code != 200 {
		t.Fatalf("code %d", rec.Code)
	}
	assertGolden(t, "images_open.json", rec.Body.Bytes())
}

func TestImagesOpenNoActiveDrive(t *testing.T) {
	rec := postImages(NewImageMux(&fakeImages{}, func() int64 { return 0 }), "/v1/gallery/images/open", "")
	if rec.Code != 503 {
		t.Fatalf("code %d", rec.Code)
	}
}

func TestImagesOpenErrorHidesToken(t *testing.T) {
	f := &fakeImages{res: galleryimage.OpenResult{Token: "SECRET"}, err: errors.New("boom SECRET")}
	rec := postImages(NewImageMux(f, func() int64 { return 1 }), "/v1/gallery/images/open", "")
	if rec.Code != 500 || strings.Contains(rec.Body.String(), "SECRET") {
		t.Fatalf("code %d body %s", rec.Code, rec.Body)
	}
}

func TestImagesClose(t *testing.T) {
	f := &fakeImages{}
	rec := postImages(NewImageMux(f, func() int64 { return 1 }), "/v1/gallery/images/close", `{"token":"abc"}`)
	if rec.Code != 200 || f.closed != "abc" {
		t.Fatalf("code %d closed %q", rec.Code, f.closed)
	}
	if postImages(NewImageMux(f, nil), "/v1/gallery/images/close", "nope").Code != 400 {
		t.Fatal("want 400")
	}
}

// Real galleryimage.Server with a fake loader: proves the bytes path.
func TestImagesRealServerRoundTrip(t *testing.T) {
	srv := galleryimage.NewServer()
	defer srv.Close()
	jpeg := []byte{0xff, 0xd8, 0xff}
	loader := func(_ context.Context, ch, msg, rev int64, kind string) (fileservice.Rendition, error) {
		return fileservice.Rendition{Bytes: jpeg, MimeType: "image/jpeg", Width: 10, Height: 20}, nil
	}
	b := &serverBackend{srv: srv, loader: loader}
	rec := postImages(NewImageMux(b, func() int64 { return 7 }), "/v1/gallery/images/open", "")
	var res galleryimage.OpenResult
	if err := json.Unmarshal(rec.Body.Bytes(), &res); err != nil || res.BaseURL == "" {
		t.Fatalf("open: %d %s", rec.Code, rec.Body)
	}
	get := func(path string) *http.Response {
		r, err := http.Get(res.BaseURL + path)
		if err != nil {
			t.Fatal(err)
		}
		return r
	}
	r := get("/42/thumbnail?revision=1")
	data, _ := io.ReadAll(r.Body)
	r.Body.Close()
	if r.StatusCode != 200 || string(data) != string(jpeg) || r.Header.Get("Content-Type") != "image/jpeg" || r.Header.Get("X-Rendition-Width") != "10" {
		t.Fatalf("thumb: %d %v %q", r.StatusCode, r.Header, data)
	}
	r = get("/42/bogus?revision=1")
	r.Body.Close()
	if r.StatusCode != 400 {
		t.Fatalf("bad kind: %d", r.StatusCode)
	}
	srv.Revoke()
	r = get("/42/thumbnail?revision=1")
	r.Body.Close()
	if r.StatusCode != 410 {
		t.Fatalf("revoked: %d", r.StatusCode)
	}
}

type serverBackend struct {
	srv    *galleryimage.Server
	loader galleryimage.Loader
}

func (s *serverBackend) Open(ctx context.Context, ch int64) (galleryimage.OpenResult, error) {
	return s.srv.Open(context.Background(), ch, s.loader)
}
func (s *serverBackend) Close(t string) { s.srv.CloseSession(t) }
func (s *serverBackend) Revoke()        { s.srv.Revoke() }
