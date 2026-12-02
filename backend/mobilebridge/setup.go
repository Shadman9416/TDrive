package mobilebridge

import (
	"context"
	"sync"
)

// ScanProgress is the latest history-read progress for a drive being set up.
type ScanProgress struct {
	Phase         string `json:"phase"`
	PagesDone     int    `json:"pages_done"`
	PagesTotal    int    `json:"pages_total"`
	MessagesDone  int    `json:"messages_done"`
	MessagesTotal int    `json:"messages_total"`
	WaitSeconds   int    `json:"wait_seconds"` // >0 while Telegram asked us to pause
}

// SetupStatus is returned by GET /v1/drives/personal/setup.
type SetupStatus struct {
	State string `json:"state"` // "idle" | "running" | "done" | "failed"
	Error string `json:"error"`
	ScanProgress
}

// setupBackend is implemented by drive backends that run select/create in the
// background instead of inside one request.
type setupBackend interface {
	StartSelect(channelID int64) error
	StartCreate() error
	Setup() SetupStatus
}

// SetupRunner runs the first-time drive setup (a full Telegram history read,
// which can take minutes and includes Telegram-imposed rate-limit waits) in
// the background with no request deadline. One job at a time.
type SetupRunner struct {
	DriveBackend
	progress func() ScanProgress

	mu     sync.Mutex
	state  string
	err    string
	cancel context.CancelFunc
	wg     sync.WaitGroup
}

func NewSetupRunner(inner DriveBackend, progress func() ScanProgress) *SetupRunner {
	return &SetupRunner{DriveBackend: inner, progress: progress, state: "idle"}
}

func (r *SetupRunner) StartSelect(channelID int64) error {
	return r.start(func(ctx context.Context) error { return r.DriveBackend.Select(ctx, channelID) })
}

func (r *SetupRunner) StartCreate() error {
	return r.start(func(ctx context.Context) error { return r.DriveBackend.Create(ctx) })
}

func (r *SetupRunner) start(job func(context.Context) error) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.state == "running" {
		return nil // already in flight; the caller just keeps watching
	}
	ctx, cancel := context.WithCancel(context.Background())
	r.cancel = cancel
	r.state, r.err = "running", ""
	r.wg.Add(1)
	go func() {
		defer r.wg.Done()
		err := job(ctx)
		r.mu.Lock()
		defer r.mu.Unlock()
		if err != nil {
			r.state, r.err = "failed", err.Error()
			return
		}
		r.state = "done"
	}()
	return nil
}

func (r *SetupRunner) Setup() SetupStatus {
	r.mu.Lock()
	st := SetupStatus{State: r.state, Error: r.err}
	r.mu.Unlock()
	if r.progress != nil && st.State == "running" {
		st.ScanProgress = r.progress()
	}
	return st
}

// Close cancels a running job and waits for it.
func (r *SetupRunner) Close() {
	r.mu.Lock()
	if r.cancel != nil {
		r.cancel()
	}
	r.mu.Unlock()
	r.wg.Wait()
}
