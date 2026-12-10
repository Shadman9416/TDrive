package mobilebridge

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"path/filepath"
	"sync"

	"TDrive/backend/core"
	"TDrive/backend/datadir"
	"TDrive/backend/processlock"
	fileservice "TDrive/backend/services/file"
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

// authProvider is implemented by engines that can sign in and pick drives.
// Engines without it (test fakes) only serve the gallery routes.
type authProvider interface {
	Auth() AuthBackend
	Tracker() *LoginTracker
	Drives() DriveBackend
}

// imageProvider is implemented by engines that serve thumbnails.
type imageProvider interface{ Images() ImageBackend }

// cacheProvider is implemented by engines with a thumbnail cache.
type cacheProvider interface{ Cache() CacheBackend }

// mediaProvider is implemented by engines that can stream video.
type mediaProvider interface{ Media() MediaBackend }

// filesProvider is implemented by engines that expose the file manager.
type filesProvider interface{ Files() FilesReader }

// downloadProvider is implemented by engines that expose file downloads.
type downloadProvider interface{ Downloads() *DownloadManager }

// trashProvider is implemented by engines that expose Trash and delete actions.
type trashProvider interface{ Trash() TrashBackend }

// uploadProvider is implemented by engines that expose file and folder uploads.
type uploadProvider interface{ Uploads() *UploadManager }

// logoutProvider is implemented by engines that can sign the user out.
type logoutProvider interface{ LogoutBackend }

type coreEngine struct {
	*core.Engine
	GalleryReader
	lock      *processlock.Lock
	tracker   *LoginTracker
	images    *coreImages
	media     *coreMedia
	thumbs    *thumbnail.Cache
	setup     *SetupRunner
	downloads *DownloadManager
	uploads   *UploadManager
}

func (c *coreEngine) Images() ImageBackend        { return c.images }
func (c *coreEngine) Media() MediaBackend         { return c.media }
func (c *coreEngine) Files() FilesReader          { return c.Engine.ReadService() }
func (c *coreEngine) Cache() CacheBackend         { return c.thumbs }
func (c *coreEngine) Downloads() *DownloadManager { return c.downloads }
func (c *coreEngine) Uploads() *UploadManager     { return c.uploads }
func (c *coreEngine) Trash() TrashBackend         { return coreTrash{e: c.Engine} }

type coreTrash struct{ e *core.Engine }

func (t coreTrash) DeleteFile(ctx context.Context, channelID int64, msgID int64) error {
	svc := t.e.FileService()
	if svc == nil {
		return errors.New("file service unavailable")
	}
	return svc.Delete(ctx, channelID, int(msgID))
}

func (t coreTrash) DeleteFolder(ctx context.Context, channelID int64, folderID string) error {
	svc := t.e.FolderService()
	if svc == nil {
		return errors.New("folder service unavailable")
	}
	return svc.Delete(ctx, channelID, folderID)
}

func (t coreTrash) ListTrash(channelID int64) ([]fileservice.TrashListing, error) {
	svc := t.e.FileService()
	if svc == nil {
		return nil, errors.New("file service unavailable")
	}
	return svc.ListTrash(channelID)
}

func (t coreTrash) RestoreObject(ctx context.Context, channelID int64, objectID string) error {
	svc := t.e.FileService()
	if svc == nil {
		return errors.New("file service unavailable")
	}
	return svc.RestoreObject(ctx, channelID, objectID)
}

func (t coreTrash) PurgeObject(ctx context.Context, channelID int64, objectID string) error {
	svc := t.e.FileService()
	if svc == nil {
		return errors.New("file service unavailable")
	}
	return svc.PurgeObject(ctx, channelID, objectID)
}

func (c *coreEngine) Auth() AuthBackend      { return c.Engine.AuthService() }
func (c *coreEngine) Tracker() *LoginTracker { return c.tracker }
func (c *coreEngine) Drives() DriveBackend   { return c.setup }

// coreDrives adapts the engine's personal-drive and channel services.
type coreDrives struct {
	e      *core.Engine
	images *coreImages
}

func (d coreDrives) Prepare(ctx context.Context) (DriveState, error) {
	st, err := d.e.PersonalDriveService().Prepare(ctx)
	if err != nil {
		return DriveState{}, err
	}
	return DriveState{Status: st.Status, ActiveChannelID: st.ChannelID}, nil
}

func (d coreDrives) Discover(ctx context.Context) ([]DriveCandidate, error) {
	cs, err := d.e.PersonalDriveService().Discover(ctx)
	if err != nil {
		return nil, err
	}
	out := make([]DriveCandidate, 0, len(cs))
	for _, c := range cs {
		out = append(out, DriveCandidate{ID: c.ID, Title: c.Title, CreatedAt: c.CreatedAt, HasActivity: c.HasActivity, Recommended: c.Recommended})
	}
	return out, nil
}

func (d coreDrives) Select(ctx context.Context, id int64) error {
	return d.e.PersonalDriveService().Select(ctx, id)
}

func (d coreDrives) Create(ctx context.Context) error {
	return d.e.PersonalDriveService().Create(ctx)
}

func (d coreDrives) ListChannels() ([]DriveInfo, error) {
	chs, err := d.e.ChannelService().ListChannels()
	if err != nil {
		return nil, err
	}
	active := d.e.ActiveChannelID()
	out := make([]DriveInfo, 0, len(chs))
	for _, c := range chs {
		out = append(out, DriveInfo{ID: c.ChannelID, Title: c.Title, Kind: c.Kind, IsActive: c.ChannelID == active})
	}
	return out, nil
}

func (d coreDrives) SetActive(id int64) error {
	if err := d.e.SetActiveChannel(id); err != nil {
		return err
	}
	// Old image capabilities belong to the previous drive.
	d.images.Revoke()
	d.e.CloseMediaSessions()
	return nil
}

func (c *coreEngine) ActiveChannelID() int64 { return c.Engine.ActiveChannelID() }

func (c *coreEngine) Close() {
	if c.setup != nil {
		c.setup.Close()
	}
	c.images.shutdown()
	c.Engine.CloseMediaSessions()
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
	tracker := NewLoginTracker()
	var eng *core.Engine
	uploads := NewUploadManager(func() UploadService {
		if eng == nil {
			return nil
		}
		svc := eng.FileService()
		if svc == nil {
			return nil
		}
		return svc
	})
	thumbs := thumbnail.NewCache(filepath.Join(cacheDir, "thumbs"), thumbCacheBytes)
	eng, err = core.New(ctx, core.Config{
		Events: eventFanout{tracker.Emit, uploads.HandleEvent},
		Warnf:  func(string, ...any) {},
		Thumbs: thumbs,
	})
	if err != nil {
		_ = lock.Release()
		return nil, err
	}
	images := &coreImages{files: eng.FileService, active: eng.ActiveChannelID}
	mediaBackend := &coreMedia{eng: eng, active: eng.ActiveChannelID}
	downloads := NewDownloadManager(func() DownloadService {
		svc := eng.FileService()
		if svc == nil {
			return nil
		}
		return svc
	}, func() (string, error) {
		c, err := datadir.CacheDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(c, "downloads"), nil
	})
	return &coreEngine{Engine: eng, GalleryReader: eng.ReadService(), lock: lock, tracker: tracker,
		images: images, media: mediaBackend, thumbs: thumbs,
		setup: NewSetupRunner(coreDrives{eng, images}, tracker.Scan), downloads: downloads, uploads: uploads}, nil
}

type eventFanout []func(string, ...any)

func (f eventFanout) Emit(name string, args ...any) {
	for _, fn := range f {
		if fn != nil {
			fn(name, args...)
		}
	}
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
	root := http.NewServeMux()
	if ap, ok := eng.(authProvider); ok {
		root.Handle("/v1/auth/", NewAuthMux(context.Background(), ap.Auth(), ap.Tracker()))
		root.Handle("/v1/drives", NewDriveMux(ap.Drives()))
		root.Handle("/v1/drives/", NewDriveMux(ap.Drives()))
	}
	if lp, ok := eng.(logoutProvider); ok {
		root.Handle("/v1/auth/logout", NewLogoutMux(lp))
	}
	if ip, ok := eng.(imageProvider); ok {
		root.Handle("/v1/gallery/images/", NewImageMux(ip.Images(), eng.ActiveChannelID))
	}
	if mp, ok := eng.(mediaProvider); ok {
		root.Handle("/v1/media/", NewMediaMux(mp.Media(), eng.ActiveChannelID))
	}
	if fp, ok := eng.(filesProvider); ok {
		root.Handle("/v1/files/", NewFilesMux(fp.Files(), eng.ActiveChannelID))
	}
	if tp, ok := eng.(trashProvider); ok {
		tm := NewTrashMux(tp.Trash(), eng.ActiveChannelID)
		root.Handle("/v1/trash", tm)
		root.Handle("/v1/trash/", tm)
	}
	if dp, ok := eng.(downloadProvider); ok {
		dm := NewDownloadMux(dp.Downloads(), eng.ActiveChannelID)
		root.Handle("/v1/downloads", dm)
		root.Handle("/v1/downloads/", dm)
	}
	if up, ok := eng.(uploadProvider); ok {
		um := NewUploadMux(up.Uploads(), eng.ActiveChannelID)
		root.Handle("/v1/uploads", um)
		root.Handle("/v1/uploads/", um)
	}
	if sp, ok := eng.(syncProvider); ok {
		sm := NewSyncMux(sp, eng.ActiveChannelID)
		root.Handle("/v1/sync", sm)
		root.Handle("/v1/sync/", sm)
	}
	if cp, ok := eng.(cacheProvider); ok {
		root.Handle("/v1/cache", NewCacheMux(cp.Cache()))
		root.Handle("/v1/cache/", NewCacheMux(cp.Cache()))
	}
	root.Handle("/", NewGalleryMux(eng, eng.ActiveChannelID))
	b := New(root)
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
