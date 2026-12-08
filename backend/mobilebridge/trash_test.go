package mobilebridge

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"TDrive/backend/projection"
	fileservice "TDrive/backend/services/file"
)

type fakeTrashBackend struct {
	listings       []fileservice.TrashListing
	deletedFiles   []int64
	deletedFolders []string
	restored       []string
	purged         []string

	listErr         error
	deleteFileErr   error
	deleteFolderErr error
	restoreErr      error
	purgeErr        error
	purgeErrOn      map[string]error
}

func (f *fakeTrashBackend) DeleteFile(_ context.Context, _ int64, msgID int64) error {
	if f.deleteFileErr != nil {
		return f.deleteFileErr
	}
	f.deletedFiles = append(f.deletedFiles, msgID)
	return nil
}

func (f *fakeTrashBackend) DeleteFolder(_ context.Context, _ int64, folderID string) error {
	if f.deleteFolderErr != nil {
		return f.deleteFolderErr
	}
	f.deletedFolders = append(f.deletedFolders, folderID)
	return nil
}

func (f *fakeTrashBackend) ListTrash(_ int64) ([]fileservice.TrashListing, error) {
	if f.listErr != nil {
		return nil, f.listErr
	}
	return f.listings, nil
}

func (f *fakeTrashBackend) RestoreObject(_ context.Context, _ int64, objectID string) error {
	if f.restoreErr != nil {
		return f.restoreErr
	}
	f.restored = append(f.restored, objectID)
	return nil
}

func (f *fakeTrashBackend) PurgeObject(_ context.Context, _ int64, objectID string) error {
	if err := f.purgeErrOn[objectID]; err != nil {
		return err
	}
	if f.purgeErr != nil {
		return f.purgeErr
	}
	f.purged = append(f.purged, objectID)
	return nil
}

func doTrashReq(h http.Handler, method, path, body string) *httptest.ResponseRecorder {
	var r *bytes.Reader
	if body != "" {
		r = bytes.NewReader([]byte(body))
	} else {
		r = bytes.NewReader(nil)
	}
	req := httptest.NewRequest(method, path, r)
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestTrashListReturnsEmptyArray(t *testing.T) {
	tb := &fakeTrashBackend{}
	h := NewTrashMux(tb, func() int64 { return 42 })

	rec := doTrashReq(h, http.MethodGet, "/v1/trash", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	if !strings.Contains(rec.Body.String(), `"items":[]`) {
		t.Fatalf("expected empty items array, got %s", rec.Body.String())
	}
}

func TestTrashListMapsEntries(t *testing.T) {
	tb := &fakeTrashBackend{
		listings: []fileservice.TrashListing{
			{
				TrashEntry: projection.TrashEntry{
					ObjectID:     "f:101",
					ObjectKind:   "file",
					OriginalName: "notes.txt",
					Size:         512,
					DeletedAt:    1700000000,
					PurgeAfter:   1702592000,
					Revision:     3,
					Encrypted:    true,
				},
				ParentPath: "Work / Drafts",
			},
		},
	}
	h := NewTrashMux(tb, func() int64 { return 42 })

	rec := doTrashReq(h, http.MethodGet, "/v1/trash", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	var got trashListJSON
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if len(got.Items) != 1 || got.Items[0].ObjectID != "f:101" || got.Items[0].ParentPath != "Work / Drafts" || !got.Items[0].Encrypted {
		t.Fatalf("items = %+v", got.Items)
	}
}

func TestTrashMoveFilesAndFolders(t *testing.T) {
	tb := &fakeTrashBackend{}
	h := NewTrashMux(tb, func() int64 { return 42 })

	rec := doTrashReq(h, http.MethodPost, "/v1/trash/move", `{"file_ids":[10,20],"folder_ids":["d:abc"]}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200; body=%s", rec.Code, rec.Body.String())
	}
	if len(tb.deletedFiles) != 2 || tb.deletedFiles[0] != 10 || tb.deletedFiles[1] != 20 {
		t.Fatalf("deletedFiles = %v", tb.deletedFiles)
	}
	if len(tb.deletedFolders) != 1 || tb.deletedFolders[0] != "d:abc" {
		t.Fatalf("deletedFolders = %v", tb.deletedFolders)
	}
}

func TestTrashMoveRejectsEmptyPayload(t *testing.T) {
	tb := &fakeTrashBackend{}
	h := NewTrashMux(tb, func() int64 { return 42 })

	rec := doTrashReq(h, http.MethodPost, "/v1/trash/move", `{"file_ids":[],"folder_ids":[]}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400", rec.Code)
	}
}

func TestTrashRestoreAndPurge(t *testing.T) {
	tb := &fakeTrashBackend{}
	h := NewTrashMux(tb, func() int64 { return 42 })

	rec := doTrashReq(h, http.MethodPost, "/v1/trash/restore", `{"object_id":"f:101"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("restore status = %d, want 200", rec.Code)
	}
	rec = doTrashReq(h, http.MethodPost, "/v1/trash/purge", `{"object_id":"d:work"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("purge status = %d, want 200", rec.Code)
	}
	if len(tb.restored) != 1 || tb.restored[0] != "f:101" {
		t.Fatalf("restored = %v", tb.restored)
	}
	if len(tb.purged) != 1 || tb.purged[0] != "d:work" {
		t.Fatalf("purged = %v", tb.purged)
	}
}

func TestTrashEmptySkipsAlreadyGoneAndStopsOnFirstError(t *testing.T) {
	tb := &fakeTrashBackend{
		listings: []fileservice.TrashListing{
			{TrashEntry: projection.TrashEntry{ObjectID: "d:1"}},
			{TrashEntry: projection.TrashEntry{ObjectID: "f:2"}},
			{TrashEntry: projection.TrashEntry{ObjectID: "f:3"}},
			{TrashEntry: projection.TrashEntry{ObjectID: "f:4"}},
		},
		purgeErrOn: map[string]error{
			"f:2": projection.ErrTrashEntryNotFound,
			"f:3": errors.New("telegram flood wait"),
		},
	}
	h := NewTrashMux(tb, func() int64 { return 42 })

	rec := doTrashReq(h, http.MethodPost, "/v1/trash/empty", `{}`)
	if rec.Code != http.StatusInternalServerError {
		t.Fatalf("status = %d, want 500", rec.Code)
	}
	if len(tb.purged) != 1 || tb.purged[0] != "d:1" {
		t.Fatalf("purged = %v, want [d:1] (must stop on f:3 without touching f:4)", tb.purged)
	}
}

func TestTrashNoActiveChannel(t *testing.T) {
	tb := &fakeTrashBackend{}
	h := NewTrashMux(tb, func() int64 { return 0 })

	rec := doTrashReq(h, http.MethodGet, "/v1/trash", "")
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("status = %d, want 503", rec.Code)
	}
}

func TestTrashVaultLockedErrorMappedTo403(t *testing.T) {
	tb := &fakeTrashBackend{deleteFileErr: errors.New("vault is locked")}
	h := NewTrashMux(tb, func() int64 { return 42 })

	rec := doTrashReq(h, http.MethodPost, "/v1/trash/move", `{"file_ids":[5]}`)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status = %d, want 403", rec.Code)
	}
	if !strings.Contains(rec.Body.String(), `"vault_locked"`) {
		t.Fatalf("expected vault_locked code, got %s", rec.Body.String())
	}
}
