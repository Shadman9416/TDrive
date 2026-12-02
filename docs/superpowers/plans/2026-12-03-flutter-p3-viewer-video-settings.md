# P3 Viewer, Video, Settings Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Tap a thumbnail to open a full-screen photo/video viewer, add a Settings page, and keep video thumbnails cached.

**Architecture:** Photos reuse the existing image session (`previewUrl`) through `ThumbnailFetcher`. Video uses new bridge routes `POST /v1/media/open|close` that wrap `core.Engine.MediaService().Open` (the original app's loopback Range stream, `OpenResult.URL`; `HLSURL` for remuxed containers) and the Flutter `video_player` plugin. Settings is a new screen over existing cache/session APIs plus one new `POST /v1/auth/logout`.

**Tech Stack:** Go (backend/mobilebridge), Flutter + Riverpod + Dio, `video_player`.

**Spec:** `docs/superpowers/specs/2026-12-03-flutter-p3-viewer-video-settings-design.md`

## Global Constraints

- Branch `custom/flutter-gallery`. Subagents: do NOT push, do NOT build APK, do NOT touch prod data. Local commit per task.
- All requests to Telegram go through `ThumbnailFetcher` (6 concurrent max, 429 pause). Video bytes go through the engine's own reader, never through Dart.
- No video autoplay. Never log stream URLs or tokens.
- Gate per task: `cd flutter_app && flutter analyze --no-fatal-infos` (0 errors) and `flutter test`; Go tasks: `gofmt -l backend` empty, `go vet ./backend/mobilebridge/`, `go test -race ./backend/mobilebridge/...`.
- Flutter env: `export PATH=$PATH:/opt/flutter/bin:/usr/local/go/bin FLUTTER_ALLOW_ROOT=true`.
- Existing 69 tests must still pass.

## Review Focus

- Video with no Telegram thumbnail: tile shows a video icon placeholder, not a broken-image box (Task 5 test).
- Swiping away from a playing video stops playback and closes its stream (Task 4 test).
- Opening the viewer on item N of a not-yet-loaded page does not crash (Task 3 test: `peek` returns null).
- A stale revision (410) in the viewer shows an error with retry, not a blank page (Task 3 test).
- Sign out while a stream is open closes it first (Task 6 test).

---

### Task 1: Bridge media routes (Go)

**Files:**
- Create: `backend/mobilebridge/media.go`, `backend/mobilebridge/media_test.go`
- Modify: `backend/mobilebridge/engine.go` (mount routes in `StartEngine` like `imageProvider`; add `mediaProvider` interface and `coreEngine.Media()`)

**Interfaces:**
- Produces: `type MediaBackend interface { Open(ctx context.Context, channelID, msgID int64) (MediaOpenResult, error); Close(token string) error }`
- `type MediaOpenResult struct { Token string `json:"token"`; URL string `json:"url"`; HLSURL string `json:"hls_url"`; ThumbnailURL string `json:"thumbnail_url"`; MimeType string `json:"mime_type"`; SupportsRange bool `json:"supports_range"`; Name string `json:"name"` }`
- `func NewMediaMux(b MediaBackend, activeChannel func() int64) http.Handler` serving `POST /v1/media/open` body `{"msg_id":int}` and `POST /v1/media/close` body `{"token":string}` (follow `NewImageMux` and `withChannel`).

- [ ] **Step 1:** Write failing tests in `media_test.go` with a fake backend: open returns the JSON fields above; msg_id <= 0 returns 400; `ErrBackendNotReady` returns 503; close with unknown token still returns `{ok:true}`; the response never echoes the token in error bodies.
- [ ] **Step 2:** Run `go test ./backend/mobilebridge/ -run Media` and confirm FAIL.
- [ ] **Step 3:** Implement `media.go` and a `coreMedia` adapter calling `eng.MediaService().Open(context.Background(), channelID, msgID)` (process-rooted context, like `coreImages`) and `CloseSession(token)`. Mount in `StartEngine`; add `Close()` of all open tokens to `coreEngine.Close` (call `Engine.CloseMediaSessions()`).
- [ ] **Step 4:** Run full Go gate; PASS.
- [ ] **Step 5:** Commit `feat(bridge): media open/close routes`.

### Task 2: Dart media API and models

**Files:**
- Create: `flutter_app/lib/models/media.dart`, `flutter_app/test/media_api_test.dart`
- Modify: `flutter_app/lib/api/bridge_client.dart` (add `MediaApi` interface; `BridgeClient implements` it), `flutter_app/lib/state/gallery_providers.dart` (`mediaApiProvider`)

**Interfaces:**
- Produces: `class MediaStream { final String token, url, hlsUrl, thumbnailUrl, mimeType, name; final bool supportsRange; String get playUrl => hlsUrl.isNotEmpty ? hlsUrl : url; }`
- `abstract class MediaApi { Future<MediaStream> openMedia(int msgId); Future<void> closeMedia(String token); }`

- [ ] **Step 1:** Failing tests using a fake Dio adapter: `openMedia(5)` posts `{"msg_id":5}` to `/v1/media/open` and parses the stream; `playUrl` prefers `hlsUrl`; `closeMedia` posts the token; a 503 raises `BridgeException`.
- [ ] **Step 2:** Run test, confirm FAIL. **Step 3:** Implement. **Step 4:** Run gate, PASS.
- [ ] **Step 5:** Commit `feat(flutter): media api client`.

### Task 3: Photo viewer

**Files:**
- Create: `flutter_app/lib/ui/viewer_screen.dart`, `flutter_app/test/viewer_screen_test.dart`
- Modify: `flutter_app/lib/ui/album_screen.dart`, `flutter_app/lib/ui/timeline_screen.dart` (pass `onTap` to `MediaGrid` that pushes `ViewerScreen`)

**Interfaces:**
- Consumes: `GallerySource.peek(int) -> GalleryItem?`, `ImageSession.previewUrl/thumbnailUrl`, `thumbnailFetcherProvider`.
- Produces: `class ViewerScreen extends ConsumerStatefulWidget { ViewerScreen({required GallerySource source, required ImageSession session, required int initialIndex}) }`; `PageView.builder` over `source.totalCount`; each photo page = `InteractiveViewer` (min 1x, max 5x) showing the thumbnail instantly, then the preview loaded via `thumbnailFetcherProvider.fetch(url, cancelToken)`; zoom resets when the page changes; tap toggles a top bar with close button and "n / total".

- [ ] **Step 1:** Failing widget tests: opens at `initialIndex`; swiping changes the counter; a page whose item is null (`peek`) shows a spinner and requests the page; a 410 from the fetcher shows "Photo changed" and a Retry button; leaving the screen cancels in-flight fetches.
- [ ] **Step 2:** Run, confirm FAIL. **Step 3:** Implement. **Step 4:** Run gate, PASS.
- [ ] **Step 5:** Commit `feat(flutter): photo viewer`.

### Task 4: Video slide

**Files:**
- Create: `flutter_app/lib/ui/video_slide.dart`, `flutter_app/test/video_slide_test.dart`
- Modify: `flutter_app/pubspec.yaml` (add `video_player: ^2.9.0`; confirm `flutter pub get` resolves), `flutter_app/lib/ui/viewer_screen.dart` (use `VideoSlide` when `item.isVideo`), `flutter_app/android/app/src/main/AndroidManifest.xml` (confirm `usesCleartextTraffic` or a loopback network-security config; thumbnails already use http so mirror that setting)

**Interfaces:**
- Consumes: `MediaApi`, `MediaStream.playUrl`.
- Produces: `class VideoSlide extends ConsumerStatefulWidget { VideoSlide({required GalleryItem item, required ImageSession session, required bool active, VideoControllerFactory? factory}) }` with `typedef VideoControllerFactory = VideoPlayerController Function(Uri url)` so tests inject a fake controller. Shows thumbnail + play button; on tap: `openMedia(msgId)`, create controller from `playUrl`, initialize, play, show seek bar/play-pause/time. When `active` becomes false or the widget disposes: pause, dispose controller, `closeMedia(token)`. Error state: "Can't play this video" + Retry.

- [ ] **Step 1:** Failing tests with a fake controller and fake `MediaApi`: no `openMedia` call until play is tapped; tapping play opens once (double tap does not open twice); `active=false` disposes the controller and calls `closeMedia` once; dispose also calls `closeMedia`; an init error shows the error state and closes the stream.
- [ ] **Step 2:** Run, confirm FAIL. **Step 3:** Implement. **Step 4:** Gate, PASS.
- [ ] **Step 5:** Commit `feat(flutter): video playback`.

### Task 5: Video thumbnail fallback and poster cache

**Files:**
- Modify: `flutter_app/lib/ui/network_thumb.dart`, `flutter_app/lib/ui/media_grid.dart`, `flutter_app/lib/ui/video_slide.dart`
- Test: `flutter_app/test/video_thumb_test.dart`

**Interfaces:**
- Consumes: `ThumbnailException.status` (404 when Telegram sent no thumbnail), `MediaStream.thumbnailUrl`.
- Produces: when `isVideo` and the thumbnail fetch fails, the tile shows a dark box with a centred `Icons.videocam` (never `BrokenTile`). In `VideoSlide`, if the grid thumbnail is missing, the poster is fetched through `thumbnailFetcherProvider` from `MediaStream.thumbnailUrl` after open (same memory cache, same rate limit). No bulk background poster generation.

- [ ] **Step 1:** Failing tests: video tile with a 404 thumbnail shows `Icons.videocam`; image tile with 404 still shows `BrokenTile`; the poster URL is fetched once and a second slide open is served from memory.
- [ ] **Step 2:** Run, confirm FAIL. **Step 3:** Implement. **Step 4:** Gate, PASS.
- [ ] **Step 5:** Commit `feat(flutter): video thumbnail fallback`.

### Task 6: Settings screen, switch drive, sign out

**Files:**
- Create: `flutter_app/lib/ui/settings_screen.dart`, `flutter_app/test/settings_screen_test.dart`, `backend/mobilebridge/logout.go`, `backend/mobilebridge/logout_test.go`
- Modify: `flutter_app/lib/ui/albums_screen.dart` (gear icon replaces cache menu entry), `flutter_app/lib/state/session.dart` (`switchDrive()` sets phase to `needsDrive`; `signOut()`), `flutter_app/lib/api/bridge_client.dart`, `backend/mobilebridge/auth.go` (route `POST /v1/auth/logout`), `flutter_app/pubspec.yaml` (`package_info_plus` for version)

**Interfaces:**
- Go: `POST /v1/auth/logout` body `{"mode":"full"}` -> closes media and image sessions, revokes the Telegram session and calls `auth.ClearUserData(auth.LogoutFull)` (mirror `internal/app/logout.go`; verify `revokeTelegramSession` is reusable, otherwise soft-only and report), returns `{ok:true}`. The process must be restarted afterwards: the app shows "Signed out. Close and reopen the app." and calls `SystemNavigator.pop()`.
- Dart: `Future<void> logout()` on `AuthApi`.
- Settings content: thumbnail cache size + Clear (existing `/v1/cache`), Switch drive, Sign out (confirm dialog), App version, "Rate-limit pauses this session: N" from `ThumbnailFetcher.rateLimitHits`.

- [ ] **Step 1:** Failing tests. Go: logout closes media sessions before clearing; unknown mode returns 400. Dart: Clear calls the cache API; Switch drive sets phase `needsDrive`; Sign out needs dialog confirmation, then calls `logout`; shows version string; shows rate-limit count.
- [ ] **Step 2:** Run, confirm FAIL. **Step 3:** Implement. **Step 4:** Gate (Go and Flutter), PASS.
- [ ] **Step 5:** Commit `feat: settings screen, switch drive, sign out`.

### Task 7: Live check and docs

**Files:** `flutter_app/test/live/live_bridge_test.dart`, `flutter_app/RELEASE_NOTES.md`, `flutter_app/README.md`

- [ ] **Step 1:** Add live tests (skipped without engine): `/v1/media/open` with msg_id 0 returns 400; `/v1/auth/logout` with bad mode returns 400.
- [ ] **Step 2:** Run `./tool/live_check.sh` and the full gates; all green.
- [ ] **Step 3:** Update RELEASE_NOTES (what to test: open photo, pinch, swipe, play video, seek, settings) and README. Commit `docs: P3 notes`.

---

## Self-review

- Spec coverage: viewer (T3), video + `.mkv` via `HLSURL` (T1, T2, T4), video thumbnails + cache (T5), settings incl. switch drive/sign out/version/rate-limit count (T6), live checks and docs (T7). Faster setup is explicitly after P3.
- Types: `MediaStream.playUrl`, `MediaApi.openMedia/closeMedia`, `VideoSlide.factory` are used consistently in T2, T4, T5.
- Not verifiable here: real video playback, codec support, and real logout on a phone. I will say so in the final report.
