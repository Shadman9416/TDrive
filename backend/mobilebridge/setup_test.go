package mobilebridge

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"testing"
	"time"

	"TDrive/backend/core"
)

// slowDrives blocks Select until released, like a big first history read.
type slowDrives struct {
	fakeDriveBackend
	release chan struct{}
	sawCtx  chan context.Context
	err     error
}

func (s *slowDrives) Select(ctx context.Context, id int64) error {
	s.sawCtx <- ctx
	select {
	case <-s.release:
		return s.err
	case <-ctx.Done():
		return ctx.Err()
	}
}

func newSlow() *slowDrives {
	return &slowDrives{release: make(chan struct{}), sawCtx: make(chan context.Context, 1)}
}

func status(t *testing.T, h http.Handler) SetupStatus {
	t.Helper()
	rec := doDriveRequest(h, http.MethodGet, "/v1/drives/personal/setup", "")
	if rec.Code != 200 {
		t.Fatalf("status %d", rec.Code)
	}
	var st SetupStatus
	if err := json.Unmarshal(rec.Body.Bytes(), &st); err != nil {
		t.Fatal(err)
	}
	return st
}

func waitState(t *testing.T, h http.Handler, want string) SetupStatus {
	t.Helper()
	for i := 0; i < 200; i++ {
		if st := status(t, h); st.State == want {
			return st
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("never reached %q", want)
	return SetupStatus{}
}

func TestSelectReturnsImmediatelyAndRunsPastOldTimeout(t *testing.T) {
	slow := newSlow()
	tr := NewLoginTracker()
	r := NewSetupRunner(slow, tr.Scan)
	defer r.Close()
	h := NewDriveMux(r)

	rec := doDriveRequest(h, http.MethodPost, "/v1/drives/personal/select", `{"channel_id":42}`)
	if rec.Code != 200 {
		t.Fatalf("select = %d, want immediate 200", rec.Code)
	}
	ctx := <-slow.sawCtx
	if _, has := ctx.Deadline(); has {
		t.Fatal("setup job must have no deadline (old 60s limit caused the failure)")
	}
	if st := status(t, h); st.State != "running" {
		t.Fatalf("state = %q, want running", st.State)
	}
	close(slow.release)
	waitState(t, h, "done")
}

func TestProgressAndRateLimitWaitAreReported(t *testing.T) {
	slow := newSlow()
	tr := NewLoginTracker()
	r := NewSetupRunner(slow, tr.Scan)
	defer r.Close()
	h := NewDriveMux(r)
	doDriveRequest(h, http.MethodPost, "/v1/drives/personal/select", `{"channel_id":42}`)
	<-slow.sawCtx

	tr.Emit(core.DriveScanProgressEventName, core.DriveScanProgressEvent{
		ChannelID: "42", Phase: "applying", PagesDone: 3, PagesTotal: 10, MessagesDone: 300, MessagesTotal: 1000})
	st := status(t, h)
	if st.Phase != "applying" || st.PagesDone != 3 || st.MessagesTotal != 1000 || st.WaitSeconds != 0 {
		t.Fatalf("progress = %+v", st)
	}
	tr.Emit(core.DriveScanProgressEventName, core.DriveScanProgressEvent{
		ChannelID: "42", Phase: "waiting", PagesDone: 3, PagesTotal: 10, WaitSeconds: 28})
	st = status(t, h)
	if st.Phase != "waiting" || st.WaitSeconds != 28 {
		t.Fatalf("wait = %+v", st)
	}
	close(slow.release)
	waitState(t, h, "done")
}

func TestFailureIsReportedAndRetryWorks(t *testing.T) {
	slow := newSlow()
	slow.err = errors.New("boom")
	r := NewSetupRunner(slow, nil)
	defer r.Close()
	h := NewDriveMux(r)
	doDriveRequest(h, http.MethodPost, "/v1/drives/personal/select", `{"channel_id":42}`)
	<-slow.sawCtx
	close(slow.release)
	if st := waitState(t, h, "failed"); st.Error != "boom" {
		t.Fatalf("error = %q", st.Error)
	}
	slow.err = nil
	slow.release = make(chan struct{})
	close(slow.release)
	doDriveRequest(h, http.MethodPost, "/v1/drives/personal/select", `{"channel_id":42}`)
	<-slow.sawCtx
	if st := waitState(t, h, "done"); st.Error != "" {
		t.Fatalf("error not cleared: %+v", st)
	}
}

func TestSecondSelectWhileRunningStartsNothingNew(t *testing.T) {
	slow := newSlow()
	r := NewSetupRunner(slow, nil)
	defer r.Close()
	h := NewDriveMux(r)
	doDriveRequest(h, http.MethodPost, "/v1/drives/personal/select", `{"channel_id":42}`)
	<-slow.sawCtx
	doDriveRequest(h, http.MethodPost, "/v1/drives/personal/select", `{"channel_id":42}`)
	select {
	case <-slow.sawCtx:
		t.Fatal("second job started")
	case <-time.After(30 * time.Millisecond):
	}
	close(slow.release)
	waitState(t, h, "done")
}

func TestCloseCancelsRunningJob(t *testing.T) {
	slow := newSlow()
	r := NewSetupRunner(slow, nil)
	h := NewDriveMux(r)
	doDriveRequest(h, http.MethodPost, "/v1/drives/personal/select", `{"channel_id":42}`)
	<-slow.sawCtx
	done := make(chan struct{})
	go func() { r.Close(); close(done) }()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("Close did not cancel the job")
	}
}

func TestSetupRouteWithPlainBackendIsIdle(t *testing.T) {
	h := NewDriveMux(&fakeDriveBackend{})
	if st := status(t, h); st.State != "idle" {
		t.Fatalf("state = %q", st.State)
	}
}
