package mobilebridge

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"path/filepath"
	"strings"
	"sync"

	fileservice "TDrive/backend/services/file"
)

const (
	maxFinishedUploads  = 8
	maxUploadRequestLen = 256 << 10
)

var (
	// ErrUploadBusy is returned when an upload is already running.
	ErrUploadBusy = errors.New("another upload is already running")
	// ErrUploadNotFound is returned when an upload ID is unknown.
	ErrUploadNotFound = errors.New("upload not found")
)

// UploadService is the slice of *fileservice.Service needed by UploadManager.
type UploadService interface {
	PlanImport(paths []string, encrypt, extractArchives bool) fileservice.ImportPlan
	UploadWithFailures(ctx context.Context, channelID int64, filePaths []string, parentIDs []string, encrypt bool) ([]fileservice.Metadata, []fileservice.UploadFailure, error)
	RunImport(ctx context.Context, channelID int64, paths []string, parentID string, encrypt, extractArchives bool) error
	RunImportWithFolderMerge(ctx context.Context, channelID int64, paths []string, parentID string, encrypt, extractArchives bool, fileConflict string) error
}

// UploadPlanJSON is the JSON summary returned by POST /v1/uploads/plan.
type UploadPlanJSON struct {
	Name          string   `json:"name"`
	Files         int      `json:"files"`
	Folders       int      `json:"folders"`
	Bytes         int64    `json:"bytes"`
	Oversize      int      `json:"oversize"`
	Empty         int      `json:"empty"`
	Ignored       int      `json:"ignored"`
	LimitExceeded bool     `json:"limit_exceeded"`
	ErrorCount    int      `json:"error_count"`
	Errors        []string `json:"errors"`
}

// UploadStatus is the JSON status payload for GET /v1/uploads/{id}.
type UploadStatus struct {
	ID          string `json:"id"`
	Kind        string `json:"kind"` // "files" | "folder"
	Title       string `json:"title"`
	State       string `json:"state"` // "running" | "done" | "cancelled" | "failed"
	Total       int    `json:"total"`
	Done        int    `json:"done"`
	Skipped     int    `json:"skipped"`
	Failed      int    `json:"failed"`
	CurrentName string `json:"current_name"`
	Error       string `json:"error"`
}

type uploadPlanRequest struct {
	Path    string `json:"path"`
	Encrypt bool   `json:"encrypt"`
}

type uploadFilesRequest struct {
	Paths    []string `json:"paths"`
	ParentID string   `json:"parent_id"`
	Encrypt  bool     `json:"encrypt"`
}

type uploadFolderRequest struct {
	Path     string `json:"path"`
	ParentID string `json:"parent_id"`
	Encrypt  bool   `json:"encrypt"`
	Conflict string `json:"conflict"` // "" | "skip" | "keep-both"
}

type uploadJob struct {
	id               string
	kind             string
	title            string
	channelID        int64
	state            string
	total            int
	done             int
	baseSkipped      int
	conflictsSkipped int
	skipped          int
	failed           int
	currentName      string
	errMsg           string
	cancel           context.CancelFunc
	doneCh           chan struct{}
}

// UploadManager coordinates at most one active upload job at a time and retains
// status for recent finished uploads.
type UploadManager struct {
	svc func() UploadService

	mu            sync.Mutex
	activeID      string
	jobs          map[string]*uploadJob
	finishedOrder []string
}

// NewUploadManager creates an UploadManager backed by svc.
func NewUploadManager(svc func() UploadService) *UploadManager {
	return &UploadManager{
		svc:  svc,
		jobs: make(map[string]*uploadJob),
	}
}

func (m *UploadManager) getSvc() UploadService {
	if m.svc == nil {
		return nil
	}
	return m.svc()
}

// Plan scans a local folder path without mutating anything.
func (m *UploadManager) Plan(path string, encrypt bool) (UploadPlanJSON, error) {
	s := m.getSvc()
	if s == nil {
		return UploadPlanJSON{}, errors.New("uploads unavailable")
	}
	plan := s.PlanImport([]string{path}, encrypt, false)
	errs := plan.Errors
	if errs == nil {
		errs = []string{}
	}
	return UploadPlanJSON{
		Name:          filepath.Base(path),
		Files:         plan.Files,
		Folders:       plan.Folders,
		Bytes:         plan.Bytes,
		Oversize:      plan.Oversize,
		Empty:         plan.Empty,
		Ignored:       plan.Ignored,
		LimitExceeded: plan.LimitExceeded,
		ErrorCount:    plan.ErrorCount,
		Errors:        errs,
	}, nil
}

// StartFiles starts a background batch upload for local file paths.
func (m *UploadManager) StartFiles(channelID int64, paths []string, parentID string, encrypt bool) (string, error) {
	s := m.getSvc()
	if s == nil {
		return "", errors.New("uploads unavailable")
	}
	id, err := randomHex(16)
	if err != nil {
		return "", fmt.Errorf("generate upload id: %w", err)
	}

	m.mu.Lock()
	if m.activeID != "" {
		m.mu.Unlock()
		return "", ErrUploadBusy
	}
	ctx, cancel := context.WithCancel(context.Background())
	title := fmt.Sprintf("Uploading %d files", len(paths))
	if len(paths) == 1 {
		title = fmt.Sprintf("Uploading %s", filepath.Base(paths[0]))
	}
	job := &uploadJob{
		id:          id,
		kind:        "files",
		title:       title,
		channelID:   channelID,
		state:       "running",
		total:       len(paths),
		currentName: filepath.Base(paths[0]),
		cancel:      cancel,
		doneCh:      make(chan struct{}),
	}
	m.activeID = id
	m.jobs[id] = job
	m.mu.Unlock()

	copiedPaths := append([]string(nil), paths...)
	go m.runFiles(ctx, s, job, copiedPaths, parentID, encrypt)
	return id, nil
}

// StartFolder starts a background folder tree import.
func (m *UploadManager) StartFolder(channelID int64, path, parentID string, encrypt bool, conflict string) (string, error) {
	s := m.getSvc()
	if s == nil {
		return "", errors.New("uploads unavailable")
	}
	id, err := randomHex(16)
	if err != nil {
		return "", fmt.Errorf("generate upload id: %w", err)
	}

	plan := s.PlanImport([]string{path}, encrypt, false)

	m.mu.Lock()
	if m.activeID != "" {
		m.mu.Unlock()
		return "", ErrUploadBusy
	}
	ctx, cancel := context.WithCancel(context.Background())
	folderName := filepath.Base(path)
	baseSkipped := plan.Empty + plan.Oversize + plan.Ignored
	job := &uploadJob{
		id:          id,
		kind:        "folder",
		title:       fmt.Sprintf("Uploading %s", folderName),
		channelID:   channelID,
		state:       "running",
		total:       plan.Files,
		baseSkipped: baseSkipped,
		skipped:     baseSkipped,
		currentName: folderName,
		cancel:      cancel,
		doneCh:      make(chan struct{}),
	}
	m.activeID = id
	m.jobs[id] = job
	m.mu.Unlock()

	go m.runFolder(ctx, s, job, path, parentID, encrypt, conflict)
	return id, nil
}

func (m *UploadManager) runFiles(ctx context.Context, s UploadService, job *uploadJob, paths []string, parentID string, encrypt bool) {
	defer close(job.doneCh)
	parentIDs := make([]string, len(paths))
	for i := range parentIDs {
		parentIDs[i] = parentID
	}

	uploaded, failures, err := s.UploadWithFailures(ctx, job.channelID, paths, parentIDs, encrypt)

	m.mu.Lock()
	defer m.mu.Unlock()
	if m.activeID == job.id {
		m.activeID = ""
	}
	if job.state == "cancelled" {
		m.recordFinishedLocked(job.id)
		return
	}

	job.done = len(uploaded)
	job.failed = len(failures)
	switch {
	case ctx.Err() != nil:
		job.state = "cancelled"
		job.errMsg = ""
	case err != nil && len(uploaded) == 0:
		job.state = "failed"
		job.errMsg = humanUploadError(err)
	case len(failures) > 0 && len(uploaded) == 0:
		job.state = "failed"
		job.errMsg = failures[0].Message
		if job.errMsg == "" {
			job.errMsg = "upload failed"
		}
	default:
		job.state = "done"
		if len(failures) > 0 {
			job.errMsg = fmt.Sprintf("%d file(s) could not be uploaded", len(failures))
		}
	}
	m.recordFinishedLocked(job.id)
}

func (m *UploadManager) runFolder(ctx context.Context, s UploadService, job *uploadJob, path, parentID string, encrypt bool, conflict string) {
	defer close(job.doneCh)

	var err error
	if conflict == "skip" || conflict == "keep-both" {
		err = s.RunImportWithFolderMerge(ctx, job.channelID, []string{path}, parentID, encrypt, false, conflict)
	} else {
		err = s.RunImport(ctx, job.channelID, []string{path}, parentID, encrypt, false)
	}

	m.mu.Lock()
	defer m.mu.Unlock()
	if m.activeID == job.id {
		m.activeID = ""
	}
	if job.state == "cancelled" {
		m.recordFinishedLocked(job.id)
		return
	}

	switch {
	case ctx.Err() != nil:
		job.state = "cancelled"
		job.errMsg = ""
	case err != nil:
		job.state = "failed"
		job.errMsg = humanUploadError(err)
	default:
		job.state = "done"
		expectedDone := max(0, job.total-job.failed-job.conflictsSkipped)
		if job.done < expectedDone && job.failed == 0 && job.conflictsSkipped == 0 {
			job.done = expectedDone
		}
	}
	m.recordFinishedLocked(job.id)
}

// Status returns the current snapshot for upload id.
func (m *UploadManager) Status(id string) (UploadStatus, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	job, ok := m.jobs[id]
	if !ok {
		return UploadStatus{}, ErrUploadNotFound
	}
	return UploadStatus{
		ID:          job.id,
		Kind:        job.kind,
		Title:       job.title,
		State:       job.state,
		Total:       job.total,
		Done:        job.done,
		Skipped:     job.skipped,
		Failed:      job.failed,
		CurrentName: job.currentName,
		Error:       job.errMsg,
	}, nil
}

// HandleEvent updates the active upload job from backend progress events so
// polling clients see per-file progress during folder imports and multi-file
// batches.
func (m *UploadManager) HandleEvent(name string, args ...any) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.activeID == "" {
		return
	}
	job, ok := m.jobs[m.activeID]
	if !ok || job.state != "running" {
		return
	}

	switch name {
	case "import_upload_progress":
		if job.kind != "folder" || len(args) == 0 {
			return
		}
		payload, ok := args[0].(map[string]any)
		if !ok {
			return
		}
		if total, ok := intFromAny(payload["total"]); ok && total > 0 {
			job.total = total
		}
		if done, ok := intFromAny(payload["done"]); ok {
			job.done = done
		}
		if failed, ok := intFromAny(payload["failed"]); ok {
			job.failed = failed
		}
		if conflictsSkipped, ok := intFromAny(payload["conflictsSkipped"]); ok {
			job.conflictsSkipped = conflictsSkipped
			job.skipped = job.baseSkipped + conflictsSkipped
		}
		if active, ok := payload["active"].([]map[string]any); ok && len(active) > 0 {
			if activeName, ok := active[0]["name"].(string); ok && activeName != "" {
				job.currentName = activeName
			}
		}
	case "upload_start":
		if job.kind == "files" && len(args) >= 2 {
			if fileName, ok := args[1].(string); ok && fileName != "" {
				job.currentName = fileName
			}
		}
	case "upload_complete":
		if job.kind == "files" {
			job.done++
		}
	case "upload_error":
		if job.kind == "files" {
			job.failed++
		}
	}
}

func intFromAny(v any) (int, bool) {
	switch n := v.(type) {
	case int:
		return n, true
	case int64:
		return int(n), true
	case float64:
		return int(n), true
	default:
		return 0, false
	}
}

// Cancel stops a running upload job.
func (m *UploadManager) Cancel(id string) error {
	m.mu.Lock()
	job, ok := m.jobs[id]
	if !ok {
		m.mu.Unlock()
		return ErrUploadNotFound
	}
	cancel := job.cancel
	if job.state == "running" {
		job.state = "cancelled"
		job.errMsg = ""
	}
	m.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	return nil
}

func (m *UploadManager) recordFinishedLocked(id string) {
	m.finishedOrder = append(m.finishedOrder, id)
	for len(m.finishedOrder) > maxFinishedUploads {
		oldest := m.finishedOrder[0]
		m.finishedOrder = m.finishedOrder[1:]
		if oldest != m.activeID {
			delete(m.jobs, oldest)
		}
	}
}

func humanUploadError(err error) string {
	msg := strings.ToLower(err.Error())
	switch {
	case strings.Contains(msg, "vault") || strings.Contains(msg, "unlock"):
		return "unlock your vault before uploading encrypted files"
	case strings.Contains(msg, "empty"):
		return "Telegram does not accept empty files"
	case strings.Contains(msg, "too large") || strings.Contains(msg, "limit"):
		return "file exceeds the size limit"
	default:
		return "upload failed"
	}
}

// NewUploadMux returns an HTTP handler serving /v1/uploads/* routes.
func NewUploadMux(m *UploadManager, activeChannel func() int64) http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("POST /v1/uploads/plan", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, _ int64) {
		var body uploadPlanRequest
		if !decodeUploadJSON(w, req, &body) {
			return
		}
		p := strings.TrimSpace(body.Path)
		if p == "" {
			writeAPIError(w, http.StatusBadRequest, "path is required", "bad_request")
			return
		}
		plan, err := m.Plan(p, body.Encrypt)
		if err != nil {
			writeAPIError(w, http.StatusServiceUnavailable, "uploads unavailable", "unavailable")
			return
		}
		writeEncodedJSON(w, http.StatusOK, plan)
	}))

	mux.HandleFunc("POST /v1/uploads/files", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		var body uploadFilesRequest
		if !decodeUploadJSON(w, req, &body) {
			return
		}
		clean := make([]string, 0, len(body.Paths))
		for _, p := range body.Paths {
			if p = strings.TrimSpace(p); p != "" {
				clean = append(clean, p)
			}
		}
		if len(clean) == 0 {
			writeAPIError(w, http.StatusBadRequest, "at least one file path is required", "bad_request")
			return
		}
		id, err := m.StartFiles(channelID, clean, normalizeFolderID(body.ParentID), body.Encrypt)
		if err != nil {
			writeUploadStartError(w, err)
			return
		}
		writeEncodedJSON(w, http.StatusAccepted, map[string]string{"id": id})
	}))

	mux.HandleFunc("POST /v1/uploads/folder", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		var body uploadFolderRequest
		if !decodeUploadJSON(w, req, &body) {
			return
		}
		p := strings.TrimSpace(body.Path)
		if p == "" {
			writeAPIError(w, http.StatusBadRequest, "path is required", "bad_request")
			return
		}
		if body.Conflict != "" && body.Conflict != "skip" && body.Conflict != "keep-both" {
			writeAPIError(w, http.StatusBadRequest, "invalid conflict policy", "bad_request")
			return
		}
		id, err := m.StartFolder(channelID, p, normalizeFolderID(body.ParentID), body.Encrypt, body.Conflict)
		if err != nil {
			writeUploadStartError(w, err)
			return
		}
		writeEncodedJSON(w, http.StatusAccepted, map[string]string{"id": id})
	}))

	mux.HandleFunc("GET /v1/uploads/{id}", func(w http.ResponseWriter, req *http.Request) {
		id := req.PathValue("id")
		st, err := m.Status(id)
		if err != nil {
			writeAPIError(w, http.StatusNotFound, "upload not found", "not_found")
			return
		}
		writeEncodedJSON(w, http.StatusOK, st)
	})

	mux.HandleFunc("POST /v1/uploads/{id}/cancel", func(w http.ResponseWriter, req *http.Request) {
		id := req.PathValue("id")
		if err := m.Cancel(id); err != nil {
			writeAPIError(w, http.StatusNotFound, "upload not found", "not_found")
			return
		}
		writeEncodedJSON(w, http.StatusOK, map[string]string{"state": "cancelled"})
	})

	return mux
}

func decodeUploadJSON(w http.ResponseWriter, req *http.Request, dst any) bool {
	req.Body = http.MaxBytesReader(w, req.Body, maxUploadRequestLen)
	if err := json.NewDecoder(req.Body).Decode(dst); err != nil {
		writeAPIError(w, http.StatusBadRequest, "invalid request body", "bad_request")
		return false
	}
	return true
}

func writeUploadStartError(w http.ResponseWriter, err error) {
	if errors.Is(err, ErrUploadBusy) {
		writeAPIError(w, http.StatusConflict, "another upload is already running", "busy")
		return
	}
	writeAPIError(w, http.StatusServiceUnavailable, "uploads unavailable", "unavailable")
}
