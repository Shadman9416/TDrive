package mobilebridge

import (
	"context"
	"errors"
	"fmt"
	"path/filepath"
	"sync"

	"TDrive/backend/core"
	"TDrive/backend/datadir"
	"TDrive/backend/processlock"
	"TDrive/backend/thumbnail"
)

// Engine is the slice of the backend the bridge needs. *core.Engine satisfies
// it through readEngine; tests pass a fake.
type Engine interface {
	GalleryReader
	ActiveChannelID() int64
	Close()
}

// EngineFactory builds the engine after the data and cache dirs are set.
type EngineFactory func(ctx context.Context, dataDir, cacheDir string) (Engine, error)

type nopSink struct{}

func (nopSink) Emit(string, ...any) {}

type coreEngine struct {
	*core.Engine
	GalleryReader
	lock *processlock.Lock
}

func (c *coreEngine) ActiveChannelID() int64 { return c.Engine.ActiveChannelID() }

func (c *coreEngine) Close() {
	c.Engine.Close()
	if c.lock != nil {
		_ = c.lock.Release()
	}
}

// CoreEngineFactory is the production factory: one process-wide engine that
// owns the SQLite database and the backend lock.
func CoreEngineFactory(ctx context.Context, dataDir, cacheDir string) (Engine, error) {
	datadir.Set(dataDir)
	datadir.SetCache(cacheDir)
	lock, err := processlock.Acquire("bridge")
	if err != nil {
		return nil, fmt.Errorf("acquire backend lock: %w", err)
	}
	eng, err := core.New(ctx, core.Config{
		Events: nopSink{},
		Warnf:  func(string, ...any) {},
		Thumbs: thumbnail.NewCache(filepath.Join(cacheDir, "thumbs"), 256<<20),
	})
	if err != nil {
		_ = lock.Release()
		return nil, err
	}
	return &coreEngine{Engine: eng, GalleryReader: eng.ReadService(), lock: lock}, nil
}

var (
	runMu   sync.Mutex
	running *runState
)

type runState struct {
	b   *Bridge
	eng Engine
	inf Info
}

// StartEngine builds the engine, mounts the gallery routes and starts the
// loopback server. It is process-wide and idempotent: a second call returns
// the running bridge. On any failure nothing is left listening or locked.
func StartEngine(dataDir, cacheDir string, f EngineFactory) (*Bridge, Info, error) {
	if dataDir == "" || cacheDir == "" {
		return nil, Info{}, errors.New("data dir and cache dir are required")
	}
	if f == nil {
		f = CoreEngineFactory
	}
	runMu.Lock()
	defer runMu.Unlock()
	if running != nil {
		return running.b, running.inf, nil
	}
	eng, err := f(context.Background(), dataDir, cacheDir)
	if err != nil {
		return nil, Info{}, err
	}
	b := New(NewGalleryMux(eng, eng.ActiveChannelID))
	inf, err := b.Start()
	if err != nil {
		eng.Close()
		return nil, Info{}, err
	}
	running = &runState{b: b, eng: eng, inf: inf}
	return b, inf, nil
}

// StopEngine stops the server first, then closes the engine. Safe to repeat.
func StopEngine() {
	runMu.Lock()
	defer runMu.Unlock()
	if running == nil {
		return
	}
	_ = running.b.Stop()
	running.eng.Close()
	running = nil
}
