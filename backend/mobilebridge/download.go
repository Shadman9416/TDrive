package mobilebridge

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
	"unicode"

	fileservice "TDrive/backend/services/file"
)

const (
	maxFinishedDownloads  = 8
	downloadPruneAge      = 24 * time.Hour
	downloadCancelTimeout = 5 * time.Second
	downloadListTimeout   = 2 * time.Second
	maxSanitisedNameBytes = 120
)

var (
	// ErrBusy is returned when a download is already in progress.
	ErrBusy = errors.New("another download is running")
	// ErrNotFound is returned when a download ID is unknown.
	ErrNotFound = errors.New("download not found")
)

// DownloadService is the slice of *fileservice.Service needed by DownloadManager.
type DownloadService interface {
	StartResumableDownload(ctx context.Context, channelID int64, msgID, lookupID int, choose fileservice.ChooseSavePathFunc) fileservice.DownloadResult
	ListResumableDownloads(ctx context.Context) ([]fileservice.ResumableDownload, error)
	DiscardResumableDownload(ctx context.Context, jobID string) error
}

// DownloadStatus is the JSON status payload for GET /v1/downloads/{id}.
type DownloadStatus struct {
	State string `json:"state"`
	Bytes int64  `json:"bytes"`
	Total int64  `json:"total"`
	Path  string `json:"path"`
	Error string `json:"error"`
}

type startDownloadRequest struct {
	MsgID int64 `json:"msg_id"`
}

type startDownloadResponse struct {
	ID string `json:"id"`
}

type cancelDownloadResponse struct {
	State string `json:"state"`
}

type downloadJob struct {
	id        string
	channelID int64
	msgID     int64
	state     string
	bytes     int64
	total     int64
	path      string
	errMsg    string
	subDir    string
	cancel    context.CancelFunc
	doneCh    chan struct{}
}

// DownloadManager coordinates at most one active resumable file download at a
// time and retains status for recent finished downloads.
type DownloadManager struct {
	svc func() DownloadService
	dir func() (string, error)

	mu            sync.Mutex
	activeID      string
	jobs          map[string]*downloadJob
	finishedOrder []string
}

// NewDownloadManager creates a DownloadManager backed by svc and storing
// downloaded files under the directory returned by dir.
func NewDownloadManager(svc func() DownloadService, dir func() (string, error)) *DownloadManager {
	return &DownloadManager{
		svc:  svc,
		dir:  dir,
		jobs: make(map[string]*downloadJob),
	}
}

// Start begins a background download for (channelID, msgID) and returns its ID.
func (m *DownloadManager) Start(channelID, msgID int64) (string, error) {
	id, err := randomHex(16)
	if err != nil {
		return "", fmt.Errorf("generate download id: %w", err)
	}
	subHex, err := randomHex(16)
	if err != nil {
		return "", fmt.Errorf("generate download dir: %w", err)
	}

	s := m.getSvc()

	m.mu.Lock()
	if m.activeID != "" {
		m.mu.Unlock()
		return "", ErrBusy
	}
	if s == nil {
		job := &downloadJob{
			id:        id,
			channelID: channelID,
			msgID:     msgID,
			state:     "failed",
			errMsg:    "downloads unavailable",
		}
		m.jobs[id] = job
		m.recordFinishedLocked(id)
		m.mu.Unlock()
		return id, nil
	}

	ctx, cancel := context.WithCancel(context.Background())
	job := &downloadJob{
		id:        id,
		channelID: channelID,
		msgID:     msgID,
		state:     "running",
		cancel:    cancel,
		doneCh:    make(chan struct{}),
	}
	m.activeID = id
	m.jobs[id] = job
	m.mu.Unlock()

	if m.dir == nil {
		cancel()
		m.abortStart(id, job)
		return "", errors.New("downloads directory unavailable")
	}
	baseDir, err := m.dir()
	if err != nil || baseDir == "" {
		cancel()
		m.abortStart(id, job)
		if err != nil {
			return "", fmt.Errorf("downloads directory: %w", err)
		}
		return "", errors.New("downloads directory unavailable")
	}
	if err := os.MkdirAll(baseDir, 0o700); err != nil {
		cancel()
		m.abortStart(id, job)
		return "", fmt.Errorf("create downloads directory: %w", err)
	}
	pruneOldDownloads(baseDir, downloadPruneAge)

	subDir := filepath.Join(baseDir, subHex)
	if err := os.MkdirAll(subDir, 0o700); err != nil {
		cancel()
		m.abortStart(id, job)
		return "", fmt.Errorf("create download subdir: %w", err)
	}

	m.mu.Lock()
	job.subDir = subDir
	m.mu.Unlock()

	go m.runDownload(ctx, s, job, subDir)
	return id, nil
}

func (m *DownloadManager) abortStart(id string, job *downloadJob) {
	close(job.doneCh)
	m.mu.Lock()
	if m.activeID == id {
		m.activeID = ""
	}
	delete(m.jobs, id)
	m.mu.Unlock()
}

func (m *DownloadManager) runDownload(ctx context.Context, s DownloadService, job *downloadJob, subDir string) {
	defer close(job.doneCh)

	res := s.StartResumableDownload(ctx, job.channelID, int(job.msgID), 0, func(defaultName string) (string, error) {
		return filepath.Join(subDir, sanitiseDownloadName(defaultName)), nil
	})

	var finalTotal int64
	if res.Status == "ok" || res.Status == "completed" {
		if items, err := m.listWithTimeout(s); err == nil {
			for _, item := range items {
				if (res.JobID != "" && item.JobID == res.JobID) || item.LogicalMsgID == job.msgID {
					if item.TotalBytes > 0 {
						finalTotal = item.TotalBytes
					}
					break
				}
			}
		}
		if finalTotal == 0 && res.SavedPath != "" {
			if st, err := os.Stat(res.SavedPath); err == nil {
				finalTotal = st.Size()
			}
		}
	}

	m.mu.Lock()
	defer m.mu.Unlock()

	if m.activeID == job.id {
		m.activeID = ""
	}

	// If Cancel already transitioned this job to cancelled, keep it cancelled.
	if job.state == "cancelled" {
		m.recordFinishedLocked(job.id)
		return
	}

	switch {
	case ctx.Err() != nil || res.Status == "canceled" || res.Status == "cancelled":
		job.state = "cancelled"
		job.path = ""
		job.errMsg = ""
	case res.Status == "ok" || res.Status == "completed":
		job.state = "done"
		job.path = res.SavedPath
		job.errMsg = ""
		if finalTotal > 0 {
			job.total = finalTotal
		}
		if job.total > 0 {
			job.bytes = job.total
		}
	default:
		job.state = "failed"
		job.path = ""
		msg := strings.TrimSpace(res.Message)
		if msg == "" {
			msg = "download failed"
		}
		job.errMsg = msg
	}
	m.recordFinishedLocked(job.id)
}

// Status returns the current status of the download identified by id.
func (m *DownloadManager) Status(id string) (DownloadStatus, error) {
	m.mu.Lock()
	job, ok := m.jobs[id]
	if !ok {
		m.mu.Unlock()
		return DownloadStatus{}, ErrNotFound
	}
	state := job.state
	msgID := job.msgID
	bytes := job.bytes
	total := job.total
	path := job.path
	errMsg := job.errMsg
	m.mu.Unlock()

	if state == "running" {
		if s := m.getSvc(); s != nil {
			if items, err := m.listWithTimeout(s); err == nil {
				for _, item := range items {
					if item.LogicalMsgID != msgID {
						continue
					}
					if item.Status == "downloading" || item.Status == "verifying" || item.Status == "paused" {
						bytes = item.VerifiedBytes
						total = item.TotalBytes
						m.mu.Lock()
						if job.state == "running" {
							job.bytes = bytes
							job.total = total
						}
						m.mu.Unlock()
						break
					}
				}
			}
		}
	}

	if state != "done" {
		path = ""
	}
	return DownloadStatus{
		State: state,
		Bytes: bytes,
		Total: total,
		Path:  path,
		Error: errMsg,
	}, nil
}

// Cancel stops a running download, discards any paused resumable job, and
// removes its destination directory.
func (m *DownloadManager) Cancel(id string) error {
	m.mu.Lock()
	job, ok := m.jobs[id]
	if !ok {
		m.mu.Unlock()
		return ErrNotFound
	}
	cancel := job.cancel
	doneCh := job.doneCh
	msgID := job.msgID
	subDir := job.subDir
	alreadyFinished := job.state != "running"
	m.mu.Unlock()

	if alreadyFinished {
		return nil
	}

	if cancel != nil {
		cancel()
	}
	if doneCh != nil {
		select {
		case <-doneCh:
		case <-time.After(downloadCancelTimeout):
		}
	}

	if s := m.getSvc(); s != nil {
		if items, err := m.listWithTimeout(s); err == nil {
			for _, item := range items {
				if item.LogicalMsgID == msgID && item.JobID != "" {
					dCtx, dCancel := context.WithTimeout(context.Background(), downloadCancelTimeout)
					_ = s.DiscardResumableDownload(dCtx, item.JobID)
					dCancel()
					break
				}
			}
		}
	}

	if subDir != "" {
		_ = os.RemoveAll(subDir)
	}

	m.mu.Lock()
	job.state = "cancelled"
	job.path = ""
	job.errMsg = ""
	if m.activeID == id {
		m.activeID = ""
	}
	m.recordFinishedLocked(id)
	m.mu.Unlock()

	return nil
}

func (m *DownloadManager) getSvc() DownloadService {
	if m.svc == nil {
		return nil
	}
	return m.svc()
}

func (m *DownloadManager) listWithTimeout(s DownloadService) ([]fileservice.ResumableDownload, error) {
	ctx, cancel := context.WithTimeout(context.Background(), downloadListTimeout)
	defer cancel()
	return s.ListResumableDownloads(ctx)
}

func (m *DownloadManager) recordFinishedLocked(id string) {
	for _, existing := range m.finishedOrder {
		if existing == id {
			return
		}
	}
	m.finishedOrder = append(m.finishedOrder, id)
	for len(m.finishedOrder) > maxFinishedDownloads {
		evict := m.finishedOrder[0]
		m.finishedOrder = m.finishedOrder[1:]
		delete(m.jobs, evict)
	}
}

// NewDownloadMux returns an HTTP handler serving /v1/downloads routes.
func NewDownloadMux(m *DownloadManager, activeChannel func() int64) http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("POST /v1/downloads", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		var body startDownloadRequest
		if !decodeAuthJSON(w, req, &body) {
			return
		}
		if body.MsgID <= 0 {
			writeAPIError(w, http.StatusBadRequest, "invalid msg_id", "bad_request")
			return
		}
		id, err := m.Start(channelID, body.MsgID)
		if err != nil {
			if errors.Is(err, ErrBusy) {
				writeAPIError(w, http.StatusConflict, "another download is running", "busy")
				return
			}
			writeAPIError(w, http.StatusInternalServerError, "could not start download", "internal")
			return
		}
		writeEncodedJSON(w, http.StatusAccepted, startDownloadResponse{ID: id})
	}))

	mux.HandleFunc("GET /v1/downloads/{id}", func(w http.ResponseWriter, req *http.Request) {
		st, err := m.Status(req.PathValue("id"))
		if err != nil {
			if errors.Is(err, ErrNotFound) {
				writeAPIError(w, http.StatusNotFound, "download not found", "not_found")
				return
			}
			writeAPIError(w, http.StatusInternalServerError, "internal error", "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, st)
	})

	mux.HandleFunc("POST /v1/downloads/{id}/cancel", func(w http.ResponseWriter, req *http.Request) {
		if err := m.Cancel(req.PathValue("id")); err != nil {
			if errors.Is(err, ErrNotFound) {
				writeAPIError(w, http.StatusNotFound, "download not found", "not_found")
				return
			}
			writeAPIError(w, http.StatusInternalServerError, "internal error", "internal")
			return
		}
		writeEncodedJSON(w, http.StatusOK, cancelDownloadResponse{State: "cancelled"})
	})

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

func randomHex(nBytes int) (string, error) {
	buf := make([]byte, nBytes)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf), nil
}

func pruneOldDownloads(dir string, maxAge time.Duration) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	cutoff := time.Now().Add(-maxAge)
	for _, entry := range entries {
		info, err := entry.Info()
		if err != nil {
			continue
		}
		if info.ModTime().Before(cutoff) {
			_ = os.RemoveAll(filepath.Join(dir, entry.Name()))
		}
	}
}

func sanitiseDownloadName(raw string) string {
	base := filepath.Base(raw)
	var b strings.Builder
	b.Grow(len(base))
	for _, r := range base {
		if r == '/' || r == '\\' || r == 0 || unicode.IsControl(r) {
			b.WriteByte('_')
		} else {
			b.WriteRune(r)
		}
	}
	name := strings.TrimLeft(b.String(), ". ")
	if name == "" {
		return "file"
	}
	if len(name) <= maxSanitisedNameBytes {
		return name
	}
	ext := filepath.Ext(name)
	if len(ext) >= maxSanitisedNameBytes {
		return truncateUTF8Bytes(name, maxSanitisedNameBytes)
	}
	stem := strings.TrimSuffix(name, ext)
	name = truncateUTF8Bytes(stem, maxSanitisedNameBytes-len(ext)) + ext
	if name == "" {
		return "file"
	}
	return name
}

func truncateUTF8Bytes(s string, maxBytes int) string {
	if maxBytes <= 0 {
		return ""
	}
	if len(s) <= maxBytes {
		return s
	}
	n := 0
	for i := range s {
		if i > maxBytes {
			return s[:n]
		}
		n = i
	}
	return s[:n]
}
