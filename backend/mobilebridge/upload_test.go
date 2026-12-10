package mobilebridge

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	fileservice "TDrive/backend/services/file"
)

type fakeUploadService struct {
	plan           fileservice.ImportPlan
	uploaded       []fileservice.Metadata
	failures       []fileservice.UploadFailure
	uploadErr      error
	importErr      error
	blockCh        chan struct{}
	lastConflict   string
	lastParentID   string
	lastUploadPath []string
}

func (f *fakeUploadService) PlanImport(_ []string, _, _ bool) fileservice.ImportPlan {
	return f.plan
}

func (f *fakeUploadService) UploadWithFailures(ctx context.Context, _ int64, filePaths []string, parentIDs []string, _ bool) ([]fileservice.Metadata, []fileservice.UploadFailure, error) {
	f.lastUploadPath = append([]string(nil), filePaths...)
	if len(parentIDs) > 0 {
		f.lastParentID = parentIDs[0]
	}
	if f.blockCh != nil {
		select {
		case <-f.blockCh:
		case <-ctx.Done():
			return nil, nil, ctx.Err()
		}
	}
	return f.uploaded, f.failures, f.uploadErr
}

func (f *fakeUploadService) RunImport(ctx context.Context, _ int64, _ []string, parentID string, _, _ bool) error {
	f.lastParentID = parentID
	if f.blockCh != nil {
		select {
		case <-f.blockCh:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	return f.importErr
}

func (f *fakeUploadService) RunImportWithFolderMerge(ctx context.Context, _ int64, _ []string, parentID string, _, _ bool, fileConflict string) error {
	f.lastParentID = parentID
	f.lastConflict = fileConflict
	if f.blockCh != nil {
		select {
		case <-f.blockCh:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	return f.importErr
}

func doUploadReq(h http.Handler, method, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, bytes.NewReader([]byte(body)))
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func waitForUploadState(t *testing.T, h http.Handler, id, want string) UploadStatus {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		rec := doUploadReq(h, http.MethodGet, "/v1/uploads/"+id, "")
		if rec.Code != http.StatusOK {
			t.Fatalf("status GET = %d, want 200", rec.Code)
		}
		var st UploadStatus
		if err := json.Unmarshal(rec.Body.Bytes(), &st); err != nil {
			t.Fatalf("unmarshal: %v", err)
		}
		if st.State == want {
			return st
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for upload state %q", want)
	return UploadStatus{}
}

func TestUploadPlanReturnsCounts(t *testing.T) {
	svc := &fakeUploadService{
		plan: fileservice.ImportPlan{
			Files:   5,
			Folders: 2,
			Bytes:   123456,
			Empty:   1,
		},
	}
	m := NewUploadManager(func() UploadService { return svc })
	h := NewUploadMux(m, func() int64 { return 42 })

	rec := doUploadReq(h, http.MethodPost, "/v1/uploads/plan", `{"path":"/tmp/Photos"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200; body=%s", rec.Code, rec.Body.String())
	}
	var got UploadPlanJSON
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if got.Name != "Photos" || got.Files != 5 || got.Folders != 2 || got.Empty != 1 {
		t.Fatalf("plan = %+v", got)
	}
}

func TestUploadFilesCompletes(t *testing.T) {
	svc := &fakeUploadService{
		uploaded: []fileservice.Metadata{{Name: "a.pdf"}, {Name: "b.jpg"}},
	}
	m := NewUploadManager(func() UploadService { return svc })
	h := NewUploadMux(m, func() int64 { return 42 })

	rec := doUploadReq(h, http.MethodPost, "/v1/uploads/files", `{"paths":["/tmp/a.pdf","/tmp/b.jpg"],"parent_id":"d:work"}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("status = %d, want 202; body=%s", rec.Code, rec.Body.String())
	}
	var start struct{ ID string }
	_ = json.Unmarshal(rec.Body.Bytes(), &start)

	st := waitForUploadState(t, h, start.ID, "done")
	if st.Done != 2 || st.Total != 2 || st.Failed != 0 {
		t.Fatalf("status = %+v", st)
	}
	if svc.lastParentID != "d:work" {
		t.Fatalf("parent = %q, want d:work", svc.lastParentID)
	}
}

func TestUploadFolderWithConflictPolicy(t *testing.T) {
	svc := &fakeUploadService{
		plan: fileservice.ImportPlan{Files: 3, Empty: 1},
	}
	m := NewUploadManager(func() UploadService { return svc })
	h := NewUploadMux(m, func() int64 { return 42 })

	rec := doUploadReq(h, http.MethodPost, "/v1/uploads/folder", `{"path":"/tmp/Work","parent_id":"","conflict":"skip"}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("status = %d, want 202", rec.Code)
	}
	var start struct{ ID string }
	_ = json.Unmarshal(rec.Body.Bytes(), &start)

	st := waitForUploadState(t, h, start.ID, "done")
	if st.Done != 3 || st.Skipped != 1 || svc.lastConflict != "skip" {
		t.Fatalf("status = %+v, conflict = %q", st, svc.lastConflict)
	}
}

func TestUploadBusyAndCancel(t *testing.T) {
	block := make(chan struct{})
	svc := &fakeUploadService{blockCh: block}
	m := NewUploadManager(func() UploadService { return svc })
	h := NewUploadMux(m, func() int64 { return 42 })

	rec1 := doUploadReq(h, http.MethodPost, "/v1/uploads/files", `{"paths":["/tmp/big.bin"]}`)
	if rec1.Code != http.StatusAccepted {
		t.Fatalf("first start = %d, want 202", rec1.Code)
	}
	var start struct{ ID string }
	_ = json.Unmarshal(rec1.Body.Bytes(), &start)

	rec2 := doUploadReq(h, http.MethodPost, "/v1/uploads/files", `{"paths":["/tmp/other.bin"]}`)
	if rec2.Code != http.StatusConflict {
		t.Fatalf("second start = %d, want 409", rec2.Code)
	}

	cancelRec := doUploadReq(h, http.MethodPost, "/v1/uploads/"+start.ID+"/cancel", `{}`)
	if cancelRec.Code != http.StatusOK {
		t.Fatalf("cancel = %d, want 200", cancelRec.Code)
	}
	waitForUploadState(t, h, start.ID, "cancelled")
}

func TestUploadFolderLiveProgressEvents(t *testing.T) {
	block := make(chan struct{})
	svc := &fakeUploadService{
		plan:    fileservice.ImportPlan{Files: 5, Empty: 1},
		blockCh: block,
	}
	m := NewUploadManager(func() UploadService { return svc })
	h := NewUploadMux(m, func() int64 { return 42 })

	rec := doUploadReq(h, http.MethodPost, "/v1/uploads/folder", `{"path":"/tmp/Album","parent_id":"","conflict":"skip"}`)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("start = %d, want 202", rec.Code)
	}
	var start struct{ ID string }
	_ = json.Unmarshal(rec.Body.Bytes(), &start)

	m.HandleEvent("import_upload_progress", map[string]any{
		"total":            5,
		"done":             2,
		"failed":           1,
		"conflictsSkipped": 1,
		"active": []map[string]any{
			{"name": "photo3.jpg"},
		},
	})

	st, err := m.Status(start.ID)
	if err != nil {
		t.Fatalf("Status: %v", err)
	}
	if st.Done != 2 || st.Failed != 1 || st.Skipped != 2 || st.CurrentName != "photo3.jpg" {
		t.Fatalf("unexpected live status: %+v", st)
	}

	close(block)
	final := waitForUploadState(t, h, start.ID, "done")
	if final.Done != 2 || final.Failed != 1 || final.Skipped != 2 {
		t.Fatalf("final status overwrote counts: %+v", final)
	}
}
