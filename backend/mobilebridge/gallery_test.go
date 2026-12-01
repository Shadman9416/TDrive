package mobilebridge

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	projection "TDrive/backend/projection"
	readservice "TDrive/backend/services/read"
)

var update = flag.Bool("update", false, "rewrite golden files")

const testChannelID int64 = 1152921504606846976 // 2^60

type fakeGalleryReader struct {
	timeline projection.GalleryTimeline
	page     readservice.GalleryPage
	folders  []projection.GalleryFolder
	location projection.GalleryLocation
	err      error

	recordedFolderIDs []string
}

func newDefaultFakeReader() *fakeGalleryReader {
	return &fakeGalleryReader{
		timeline: projection.GalleryTimeline{
			ChannelID:  testChannelID,
			Generation: "gen-1",
			TotalCount: 3,
			PageSize:   100,
			Buckets: []projection.GalleryBucket{
				{Key: "2026-11", StartIndex: 0, Count: 2, UploadTime: 1793491200},
				{Key: "2026-10", StartIndex: 2, Count: 1, UploadTime: 1790812800},
			},
			Anchors: []projection.GalleryAnchor{
				{StartIndex: 0, Cursor: "c0"},
			},
		},
		page: readservice.GalleryPage{
			Generation:   "gen-1",
			StartIndex:   0,
			AnchorOffset: 0,
			NextCursor:   "",
			Items: []readservice.File{
				{
					MsgID:        9007199254740993,
					ContentMsgID: 9007199254740993,
					ContentHash:  "h1",
					Revision:     1,
					Name:         "a.jpg",
					Size:         1001,
					UploadTime:   1793491200,
					UploaderID:   777,
				},
				{
					MsgID:        9007199254740992,
					ContentMsgID: 9007199254740992,
					ContentHash:  "h2",
					Revision:     1,
					Name:         "b.mp4",
					Size:         1002,
					UploadTime:   1793404800,
					UploaderID:   777,
				},
				{
					MsgID:        42,
					ContentMsgID: 42,
					ContentHash:  "h3",
					Revision:     1,
					Name:         "c.png",
					Size:         1003,
					UploadTime:   1790812800,
					UploaderID:   777,
				},
			},
		},
		folders: []projection.GalleryFolder{
			{FolderID: "", Name: "Camera", ItemCount: 3, LatestUploadTime: 1793491200},
			{FolderID: "f-2", Name: "Trips", ItemCount: 0},
		},
		location: projection.GalleryLocation{
			Generation: "gen-1",
			Index:      1,
			Cursor:     "c1",
		},
	}
}

func (f *fakeGalleryReader) MediaTimelineSummary(_ context.Context, _ int64) (projection.GalleryTimeline, error) {
	return f.timeline, f.err
}

func (f *fakeGalleryReader) MediaTimelineAnchors(_ context.Context, _ int64, _ string) (projection.GalleryTimeline, error) {
	return f.timeline, f.err
}

func (f *fakeGalleryReader) MediaPage(_ context.Context, _ int64, _ string, _ int) (readservice.GalleryPage, error) {
	return f.page, f.err
}

func (f *fakeGalleryReader) MediaFolders(_ context.Context, _ int64) ([]projection.GalleryFolder, error) {
	return f.folders, f.err
}

func (f *fakeGalleryReader) MediaFolderTimeline(_ context.Context, _ int64, folderID string) (projection.GalleryTimeline, error) {
	f.recordedFolderIDs = append(f.recordedFolderIDs, folderID)
	return f.timeline, f.err
}

func (f *fakeGalleryReader) MediaFolderPage(_ context.Context, _ int64, folderID, _ string, _ int) (readservice.GalleryPage, error) {
	f.recordedFolderIDs = append(f.recordedFolderIDs, folderID)
	return f.page, f.err
}

func (f *fakeGalleryReader) LocateMedia(_ context.Context, _, _ int64, _ string) (projection.GalleryLocation, error) {
	return f.location, f.err
}

func (f *fakeGalleryReader) MediaNeighbors(_ context.Context, _, _ int64, _, _ int, _ string) (readservice.GalleryPage, error) {
	return f.page, f.err
}

func doGalleryRequest(h http.Handler, method, target string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, target, nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func assertGolden(t *testing.T, name string, got []byte) {
	t.Helper()

	var buf bytes.Buffer
	if err := json.Indent(&buf, bytes.TrimSpace(got), "", "  "); err != nil {
		t.Fatalf("indent json for %s: %v\nraw: %s", name, err, got)
	}
	buf.WriteByte('\n')
	formatted := buf.Bytes()

	path := filepath.Join("testdata", name)
	if *update {
		if err := os.MkdirAll("testdata", 0o755); err != nil {
			t.Fatalf("mkdir testdata: %v", err)
		}
		if err := os.WriteFile(path, formatted, 0o644); err != nil {
			t.Fatalf("write golden %s: %v", path, err)
		}
		return
	}

	want, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read golden %s: %v", path, err)
	}
	if !bytes.Equal(formatted, want) {
		t.Fatalf("golden mismatch for %s:\ngot:\n%s\nwant:\n%s", name, formatted, want)
	}
}

func TestTimelineGolden(t *testing.T) {
	h := NewGalleryMux(newDefaultFakeReader(), func() int64 { return testChannelID })
	rec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/timeline")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	assertGolden(t, "timeline.json", rec.Body.Bytes())
}

func TestPageGolden(t *testing.T) {
	h := NewGalleryMux(newDefaultFakeReader(), func() int64 { return testChannelID })
	rec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/page")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	assertGolden(t, "page.json", rec.Body.Bytes())
}

func TestFoldersGolden(t *testing.T) {
	h := NewGalleryMux(newDefaultFakeReader(), func() int64 { return testChannelID })
	rec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/folders")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	assertGolden(t, "folders.json", rec.Body.Bytes())
}

func TestLocationGolden(t *testing.T) {
	h := NewGalleryMux(newDefaultFakeReader(), func() int64 { return testChannelID })
	rec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/locate?msg_id=9007199254740993&generation=gen-1")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	assertGolden(t, "location.json", rec.Body.Bytes())
}

func TestErrorGolden(t *testing.T) {
	h := NewGalleryMux(newDefaultFakeReader(), func() int64 { return 0 })
	rec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/timeline")
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("status = %d, want 503", rec.Code)
	}
	assertGolden(t, "error.json", rec.Body.Bytes())
}

func TestBigIDsKeepPrecision(t *testing.T) {
	h := NewGalleryMux(newDefaultFakeReader(), func() int64 { return testChannelID })

	tlRec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/timeline")
	if tlRec.Code != http.StatusOK {
		t.Fatalf("timeline status = %d, want 200", tlRec.Code)
	}
	if !strings.Contains(tlRec.Body.String(), "1152921504606846976") {
		t.Fatalf("timeline body missing 2^60 literal: %s", tlRec.Body.String())
	}

	pageRec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/page")
	if pageRec.Code != http.StatusOK {
		t.Fatalf("page status = %d, want 200", pageRec.Code)
	}
	if !strings.Contains(pageRec.Body.String(), "9007199254740993") {
		t.Fatalf("page body missing 2^53+1 literal: %s", pageRec.Body.String())
	}
}

func TestEmptyLibrary(t *testing.T) {
	fake := &fakeGalleryReader{}
	h := NewGalleryMux(fake, func() int64 { return testChannelID })

	pageRec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/page")
	if pageRec.Code != http.StatusOK {
		t.Fatalf("page status = %d, want 200", pageRec.Code)
	}
	var pageFields map[string]json.RawMessage
	if err := json.Unmarshal(pageRec.Body.Bytes(), &pageFields); err != nil {
		t.Fatalf("unmarshal page: %v", err)
	}
	if string(pageFields["items"]) != "[]" {
		t.Fatalf("page items = %s, want []", pageFields["items"])
	}

	tlRec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/timeline")
	if tlRec.Code != http.StatusOK {
		t.Fatalf("timeline status = %d, want 200", tlRec.Code)
	}
	var tlFields map[string]json.RawMessage
	if err := json.Unmarshal(tlRec.Body.Bytes(), &tlFields); err != nil {
		t.Fatalf("unmarshal timeline: %v", err)
	}
	if string(tlFields["buckets"]) != "[]" {
		t.Fatalf("timeline buckets = %s, want []", tlFields["buckets"])
	}
	if string(tlFields["anchors"]) != "[]" {
		t.Fatalf("timeline anchors = %s, want []", tlFields["anchors"])
	}

	foldersRec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/folders")
	if foldersRec.Code != http.StatusOK {
		t.Fatalf("folders status = %d, want 200", foldersRec.Code)
	}
	if strings.TrimSpace(foldersRec.Body.String()) != "[]" {
		t.Fatalf("folders body = %s, want []", foldersRec.Body.String())
	}
}

func TestBadLimitIs400(t *testing.T) {
	h := NewGalleryMux(newDefaultFakeReader(), func() int64 { return testChannelID })

	for _, raw := range []string{"0", "501", "abc"} {
		rec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/page?limit="+raw)
		if rec.Code != http.StatusBadRequest {
			t.Errorf("limit=%s: status = %d, want 400", raw, rec.Code)
		}
	}
}

func TestBadMsgIDIs400(t *testing.T) {
	h := NewGalleryMux(newDefaultFakeReader(), func() int64 { return testChannelID })

	for _, target := range []string{
		"/v1/gallery/locate",
		"/v1/gallery/locate?msg_id=0",
		"/v1/gallery/locate?msg_id=-5",
		"/v1/gallery/locate?msg_id=abc",
		"/v1/gallery/neighbors?msg_id=0",
	} {
		rec := doGalleryRequest(h, http.MethodGet, target)
		if rec.Code != http.StatusBadRequest {
			t.Errorf("%s: status = %d, want 400", target, rec.Code)
		}
	}
}

func TestFolderRootMapsToEmptyID(t *testing.T) {
	fake := newDefaultFakeReader()
	h := NewGalleryMux(fake, func() int64 { return testChannelID })

	rec1 := doGalleryRequest(h, http.MethodGet, "/v1/gallery/folder/root/page")
	if rec1.Code != http.StatusOK {
		t.Fatalf("root folder status = %d, want 200", rec1.Code)
	}
	rec2 := doGalleryRequest(h, http.MethodGet, "/v1/gallery/folder/f-2/page")
	if rec2.Code != http.StatusOK {
		t.Fatalf("f-2 folder status = %d, want 200", rec2.Code)
	}

	if len(fake.recordedFolderIDs) != 2 {
		t.Fatalf("recordedFolderIDs len = %d, want 2", len(fake.recordedFolderIDs))
	}
	if fake.recordedFolderIDs[0] != "" {
		t.Errorf("root folderID = %q, want empty string", fake.recordedFolderIDs[0])
	}
	if fake.recordedFolderIDs[1] != "f-2" {
		t.Errorf("f-2 folderID = %q, want %q", fake.recordedFolderIDs[1], "f-2")
	}
}

func TestReaderErrorIs500(t *testing.T) {
	fake := &fakeGalleryReader{err: errors.New("db failure")}
	h := NewGalleryMux(fake, func() int64 { return testChannelID })

	rec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/timeline")
	if rec.Code != http.StatusInternalServerError {
		t.Fatalf("status = %d, want 500", rec.Code)
	}
	var body apiError
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("unmarshal error: %v", err)
	}
	if body.Code != "internal" || body.Error != "db failure" {
		t.Fatalf("got %+v, want error='db failure' code='internal'", body)
	}
}

func TestWrongMethodIs405(t *testing.T) {
	h := NewGalleryMux(newDefaultFakeReader(), func() int64 { return testChannelID })

	rec := doGalleryRequest(h, http.MethodPost, "/v1/gallery/timeline")
	if rec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("status = %d, want 405", rec.Code)
	}
	var body apiError
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("unmarshal error: %v", err)
	}
	if body.Code != "method_not_allowed" {
		t.Fatalf("code = %q, want method_not_allowed", body.Code)
	}
}

func TestUnknownRouteIs404(t *testing.T) {
	h := NewGalleryMux(newDefaultFakeReader(), func() int64 { return testChannelID })

	rec := doGalleryRequest(h, http.MethodGet, "/v1/gallery/unknown")
	if rec.Code != http.StatusNotFound {
		t.Fatalf("status = %d, want 404", rec.Code)
	}
	var body apiError
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("unmarshal error: %v", err)
	}
	if body.Code != "not_found" {
		t.Fatalf("code = %q, want not_found", body.Code)
	}
}
