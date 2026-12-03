package mobilebridge

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	readservice "TDrive/backend/services/read"
)

type fakeFilesReader struct {
	fs        readservice.FileSystem
	usedBytes int64
	err       error

	recordedParentIDs []string
}

func (f *fakeFilesReader) FolderContentsContext(_ context.Context, _ int64, parentID string) (readservice.FileSystem, error) {
	f.recordedParentIDs = append(f.recordedParentIDs, parentID)
	return f.fs, f.err
}

func (f *fakeFilesReader) StorageUsed(_ int64) (int64, error) {
	return f.usedBytes, f.err
}

func doFilesRequest(h http.Handler, method, target string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, target, nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestFilesFolderRootListingAndRedaction(t *testing.T) {
	reader := &fakeFilesReader{
		fs: readservice.FileSystem{
			Folders: []readservice.Folder{
				{ID: "f-1", Name: "Docs", ParentID: "", Revision: 3},
			},
			Files: []readservice.File{
				{
					MsgID:         101,
					ContentMsgID:  102,
					ContentHash:   "secret-hash-value",
					Revision:      4,
					UploadUUID:    "secret-upload-uuid",
					PartCount:     7,
					Name:          "report.pdf",
					Size:          2048,
					ParentID:      "",
					UploadTime:    1793491200,
					UploaderID:    999,
					Encrypted:     true,
					PlaintextSize: 1900,
				},
			},
		},
	}

	h := NewFilesMux(reader, func() int64 { return 42 })
	rec := doFilesRequest(h, http.MethodGet, "/v1/files/folder")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200; body: %s", rec.Code, rec.Body.String())
	}

	if len(reader.recordedParentIDs) != 1 || reader.recordedParentIDs[0] != "" {
		t.Fatalf("recordedParentIDs = %v, want [\"\"]", reader.recordedParentIDs)
	}

	raw := rec.Body.String()
	for _, forbidden := range []string{"content_hash", "upload_uuid", "part_count", "content_msg_id", "uploader_id"} {
		if strings.Contains(raw, forbidden) {
			t.Fatalf("response body unexpectedly contains %q: %s", forbidden, raw)
		}
	}

	var got filesFolderContentsJSON
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatalf("unmarshal response: %v", err)
	}
	if len(got.Folders) != 1 || got.Folders[0] != (filesFolderJSON{ID: "f-1", Name: "Docs", ParentID: ""}) {
		t.Fatalf("folders = %+v", got.Folders)
	}
	wantFile := filesFileJSON{
		MsgID:         101,
		Name:          "report.pdf",
		Size:          2048,
		ParentID:      "",
		UploadTime:    1793491200,
		Encrypted:     true,
		PlaintextSize: 1900,
		Revision:      4,
	}
	if len(got.Files) != 1 || got.Files[0] != wantFile {
		t.Fatalf("files = %+v, want [%+v]", got.Files, wantFile)
	}
}

func TestFilesFolderParentParam(t *testing.T) {
	reader := &fakeFilesReader{}
	h := NewFilesMux(reader, func() int64 { return 42 })

	rec := doFilesRequest(h, http.MethodGet, "/v1/files/folder?parent=abc")
	if rec.Code != http.StatusOK {
		t.Fatalf("parent=abc status = %d, want 200", rec.Code)
	}

	rec = doFilesRequest(h, http.MethodGet, "/v1/files/folder?parent=root")
	if rec.Code != http.StatusOK {
		t.Fatalf("parent=root status = %d, want 200", rec.Code)
	}

	if len(reader.recordedParentIDs) != 2 || reader.recordedParentIDs[0] != "abc" || reader.recordedParentIDs[1] != "" {
		t.Fatalf("recordedParentIDs = %v, want [abc \"\"]", reader.recordedParentIDs)
	}
}

func TestFilesFolderEmptySlicesNotNull(t *testing.T) {
	reader := &fakeFilesReader{}
	h := NewFilesMux(reader, func() int64 { return 42 })

	rec := doFilesRequest(h, http.MethodGet, "/v1/files/folder")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}

	raw := rec.Body.String()
	if !strings.Contains(raw, `"folders":[]`) {
		t.Fatalf("expected \"folders\":[] in body, got: %s", raw)
	}
	if !strings.Contains(raw, `"files":[]`) {
		t.Fatalf("expected \"files\":[] in body, got: %s", raw)
	}
}

func TestFilesNoActiveChannel(t *testing.T) {
	reader := &fakeFilesReader{}
	h := NewFilesMux(reader, func() int64 { return 0 })

	for _, target := range []string{"/v1/files/folder", "/v1/files/storage"} {
		rec := doFilesRequest(h, http.MethodGet, target)
		if rec.Code != http.StatusServiceUnavailable {
			t.Fatalf("%s status = %d, want 503", target, rec.Code)
		}
	}
}

func TestFilesFolderErrorRedacted(t *testing.T) {
	reader := &fakeFilesReader{err: errors.New("SECRET-DB-PATH")}
	h := NewFilesMux(reader, func() int64 { return 42 })

	rec := doFilesRequest(h, http.MethodGet, "/v1/files/folder")
	if rec.Code != http.StatusInternalServerError {
		t.Fatalf("status = %d, want 500", rec.Code)
	}
	if strings.Contains(rec.Body.String(), "SECRET-DB-PATH") {
		t.Fatalf("error body leaked internal error: %s", rec.Body.String())
	}
}

func TestFilesStorage(t *testing.T) {
	reader := &fakeFilesReader{usedBytes: 987654}
	h := NewFilesMux(reader, func() int64 { return 42 })

	rec := doFilesRequest(h, http.MethodGet, "/v1/files/storage")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	var got filesStorageJSON
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatalf("unmarshal response: %v", err)
	}
	if got.UsedBytes != 987654 {
		t.Fatalf("used_bytes = %d, want 987654", got.UsedBytes)
	}

	reader.err = errors.New("SECRET-DB-PATH")
	rec = doFilesRequest(h, http.MethodGet, "/v1/files/storage")
	if rec.Code != http.StatusInternalServerError {
		t.Fatalf("error status = %d, want 500", rec.Code)
	}
	if strings.Contains(rec.Body.String(), "SECRET-DB-PATH") {
		t.Fatalf("storage error body leaked internal error: %s", rec.Body.String())
	}
}

func TestFilesWrongMethod(t *testing.T) {
	reader := &fakeFilesReader{}
	h := NewFilesMux(reader, func() int64 { return 42 })

	rec := doFilesRequest(h, http.MethodPost, "/v1/files/folder")
	if rec.Code == http.StatusOK {
		t.Fatalf("POST /v1/files/folder unexpectedly returned 200")
	}
}
