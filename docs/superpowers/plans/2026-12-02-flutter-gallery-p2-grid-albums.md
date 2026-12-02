# Flutter Gallery P2: Grid, Albums, Thumbnails Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** After sign-in the timeline shows a real, smooth photo grid with thumbnails (month headings, scrollbar scrubber), and an Albums tab lists folders and opens each as its own grid. Tapping a cell does nothing yet (viewer is P3).

**Architecture:** Thumbnails reuse `backend/galleryimage` unchanged. A new bridge route opens one image capability for the active drive and returns its `base_url`; Dart builds `<base_url>/<msgId>/thumbnail?revision=<n>` and loads it with `Image.network` (the capability token lives in the path, so no headers). A pure-Dart `GallerySource` owns anchors and a bounded page cache; grid cells ask it for their item on build. Grid, albums and later the viewer share that source type.

**Tech Stack:** Go `backend/galleryimage`, `backend/services/file`; Flutter 3.47, Riverpod 3, dio 5. No new Dart packages.

**Spec:** `docs/superpowers/specs/2026-12-02-flutter-gallery-design.md` (phase P2). Builds on P0 and P1 plans (done).

## Global Constraints

- Branch `custom/flutter-gallery`; local commits only. No push, no CI, no APK, no real Telegram traffic without Shadman's ok.
- No edits under `internal/`, `frontend/`, `backend/services/*`, `backend/galleryimage/*`; the Wails app must keep working.
- Bridge stays loopback + bearer token. The image capability URL is also loopback only and is never logged.
- Dart ids are `int` (64-bit). Plain Material 3, no new packages. Dart tests must not hit the network: thumbnails go through an injectable builder.
- Env: `export PATH=$PATH:/usr/local/go/bin:/opt/flutter/bin FLUTTER_ALLOW_ROOT=true`. `agy` edits files only; Cody runs gofmt, vet, tests, goldens (`-update`) and commits. Run `flutter_app/tool/sync_fixtures.sh` after new goldens.
- Gates: Go `gofmt -l`, `go vet`, `go test -race -count=1 ./backend/mobilebridge/... ./cmd/tdrive-bridge/`; Flutter `dart format`, `flutter analyze --no-fatal-infos`, `flutter test`.

## Review Focus

- Library with zero photos, one photo, and exactly `page_size` photos: no crash, correct counts, no empty page request.
- Fast fling: pages are requested once each (dedupe), cache stays bounded (max 6 pages), cells for evicted pages show placeholders then refill.
- Generation changes (library updated mid-scroll): source reports stale, UI reloads timeline instead of showing mixed data.
- Image capability revoked or expired (HTTP 410) after drive switch or engine restart: grid reopens the capability once and retries; no retry storm.
- Thumbnail memory: decode at cell size (`cacheWidth`), global image cache capped.
- Videos in the grid show a play badge and a duration-free thumbnail; they open nothing yet.
- Albums with 0 items, long names, missing cover.

---

## Task 1: Image capability route (Go)

**Files:**
- Create: `backend/mobilebridge/images.go`, `backend/mobilebridge/images_test.go`, `backend/mobilebridge/testdata/images_open.json`
- Modify: `backend/mobilebridge/engine.go`, `backend/mobilebridge/engine_test.go`

**Interfaces:**
- Produces:
  - `type ImageBackend interface { Open(ctx context.Context, channelID int64) (galleryimage.OpenResult, error); Revoke() }`
  - `func NewImageMux(b ImageBackend, activeChannel func() int64) http.Handler`: `POST /v1/gallery/images/open` returns 200 `{"base_url":"http://127.0.0.1:PORT/gallery/<token>","token":"...","channel_id":N}` (same JSON as `galleryimage.OpenResult`); no active drive returns 503 `unavailable`; backend error 500 `internal`. `POST /v1/gallery/images/close {"token": "..."}` optional, 200 `{"ok":true}` (token is an opaque capability: never logged, never echoed in errors).
  - `coreImages` adapter in `engine.go`: owns one `galleryimage.Server` created lazily; `Open` calls `server.Open(ctx, channelID, loader)` where loader checks `channel == active` else `file.ErrRenditionStale`, and uses `eng.FileService().Rendition(...)`; `Revoke` revokes all sessions; `Engine.Close` also closes the server. `SetActive` on the drive adapter calls `Revoke()` after a successful switch.
  - `authProvider`-style optional interface `imageProvider { Images() ImageBackend }`; `StartEngine` mounts the image mux only when the engine implements it (test fakes keep working).
- [ ] **Step 1: Failing tests** (fake `ImageBackend`): open returns the JSON body; no active drive gives 503; big channel id exact; backend error 500 without the token in the body; golden `images_open.json`. Plus an integration test in `images_test.go` using the REAL `galleryimage.Server` with a fake loader returning a 3-byte JPEG rendition: open via the mux, then `GET <base_url>/42/thumbnail?revision=1` returns the bytes, `Content-Type`, `X-Rendition-Width`; a bad kind returns 400; after `Revoke()` returns 410.
- [ ] **Step 2: Run** `go test ./backend/mobilebridge/ -run 'Image' -count=1`; expect FAIL.
- [ ] **Step 3: Implement** `images.go`, the `coreImages` adapter and the mount; change `coreDrives.SetActive` to revoke images.
- [ ] **Step 4: Gate** goldens `-update`, then the full Go gate; `go build ./cmd/tdrive-bridge`.
- [ ] **Step 5: Commit** `feat(bridge): image capability route over galleryimage`.

## Task 2: Dart client for albums, anchors and image capability

**Files:**
- Modify: `flutter_app/lib/api/bridge_client.dart`, `flutter_app/lib/models/gallery.dart`
- Create: `flutter_app/lib/models/images.dart`, `flutter_app/test/gallery_client_test.dart`

**Interfaces:**
- `class ImageSession { final String baseUrl; final String token; final int channelId; String thumbnailUrl(GalleryItem i) => '$baseUrl/${i.msgId}/thumbnail?revision=${i.revision}'; String previewUrl(...); String originalUrl(...) }` with `fromJson`.
- `GalleryApi` gains: `Future<GalleryTimeline> anchors(String generation)`, `Future<List<GalleryFolder>> folders()`, `Future<GalleryTimeline> folderTimeline(String folderId)`, `Future<GalleryPage> folderPage(String folderId, {String? cursor, int limit})`, `Future<ImageSession> openImages()`. Existing `page` signature unchanged. Fakes in existing tests get the new methods (update them).
- [ ] **Step 1: Failing tests**: parse `folders.json` golden into `GalleryFolder` (cover ids exact); `ImageSession.fromJson` and URL builders (big msg id, revision); client calls hit the right paths (`/v1/gallery/anchors?generation=g`, `/v1/gallery/folder/<id>/timeline` with the id URL-encoded, `/v1/gallery/images/open` is a POST); 503 `unavailable` maps to `BridgeException('unavailable', ...)`.
- [ ] **Step 2-4:** run (FAIL), implement, gate.
- [ ] **Step 5: Commit** `feat(flutter): client for albums, anchors and image capability`.

## Task 3: GallerySource (pure Dart page cache)

**Files:**
- Create: `flutter_app/lib/state/gallery_source.dart`, `flutter_app/test/gallery_source_test.dart`

**Interfaces:**
- `typedef PageLoader = Future<GalleryPage> Function(String cursor, int limit);`
- `class GallerySource extends ChangeNotifier`: ctor `GallerySource({required GalleryTimeline timeline, required PageLoader loadPage, required Future<GalleryTimeline> Function(String generation) loadAnchors, int maxPages = 6})`.
  - `GalleryItem? peek(int index)`: cache lookup only; never starts a request.
  - `void request(int index)`: ensures the page covering `index` is loading or loaded; dedupes in-flight pages; first request triggers one anchors load (the summary only carries the first anchor); cursor for page start `s` is the anchor with `startIndex == s`; indices are aligned to `timeline.pageSize`.
  - LRU eviction beyond `maxPages` (most recently requested kept); evicted pages are re-requestable.
  - `bool get stale` becomes true when a loaded page's `generation` differs from `timeline.generation`; stale source stops requesting and notifies once.
  - `Object? get error` for the last failure (cleared on next successful load); a failed page can be re-requested.
  - `void dispose()`: ignores late results.
- [ ] **Step 1: Failing tests** with fake loaders: `peek` before load is null; `request` loads and notifies, items land at the right indices; two `request`s for one page cause one `loadPage`; anchors loaded once; 7 distinct pages keep only the 6 most recent; stale generation flips `stale` and stops further loads; error then retry succeeds; zero-count timeline never calls loaders; last partial page (index = total-1) works; dispose during a load does not throw or notify.
- [ ] **Step 2-4:** run (FAIL), implement, gate (`flutter test test/gallery_source_test.dart`, analyze).
- [ ] **Step 5: Commit** `feat(flutter): gallery source with bounded page cache`.

## Task 4: Photo grid with thumbnails

**Files:**
- Create: `flutter_app/lib/ui/media_grid.dart`, `flutter_app/lib/ui/thumbnail_tile.dart`, `flutter_app/lib/state/gallery_providers.dart`, `flutter_app/test/media_grid_test.dart`
- Modify: `flutter_app/lib/ui/timeline_screen.dart` (becomes a thin screen using `MediaGrid`), `flutter_app/test/timeline_screen_test.dart` (keep passing), `flutter_app/lib/main.dart` (cap image cache to 80 MB / 600 images)

**Interfaces:**
- `imageSessionProvider` (FutureProvider<ImageSession>, no auto retry) from `galleryApiProvider.openImages()`; `gallerySourceProvider` (FutureProvider<GallerySource>) builds from `timelineProvider` and `api.page`/`api.anchors`, disposed with the provider.
- `typedef ThumbnailBuilder = Widget Function(BuildContext, GalleryItem, String url)`; `thumbnailBuilderProvider` default uses `Image.network(url, fit: BoxFit.cover, cacheWidth: 256, gaplessPlayback: true, errorBuilder: tile placeholder)`; tests override it with a colored box.
- `MediaGrid({required GallerySource source, required GalleryTimeline timeline, required ImageSession session, void Function(int index, GalleryItem item)? onTap})`: `CustomScrollView` with one header + `SliverGrid` (4 columns, 2px gaps) per bucket; each cell calls `source.request(index)` from a post-frame callback on build and shows a surface-colored placeholder until `peek` has the item; videos get a play badge; `Scrollbar(interactive: true)` with a bucket-aware label is a stretch goal, plain interactive `Scrollbar` is the requirement. Rebuilds on `source` notifications via `ListenableBuilder`. When `source.stale`, shows a "Library updated" banner with Reload that invalidates `timelineProvider` and the source. When an image reports a 410/load error the tile shows a retry icon; the first error in a grid calls `ref.invalidate(imageSessionProvider)` once (guard against loops).
- [ ] **Step 1: Failing tests** with fakes: only visible buckets' items are requested (assert request count after first pump is small for a 10,000-photo fake timeline); placeholder then thumbnail after the page resolves; video item shows play badge; tapping calls `onTap` with the right index and item; stale source shows the banner; zero photos still shows "No photos yet" (existing test).
- [ ] **Step 2-4:** run (FAIL), implement, gate.
- [ ] **Step 5: Commit** `feat(flutter): photo grid with thumbnails`.

## Task 5: Albums tab and album grid

**Files:**
- Create: `flutter_app/lib/ui/albums_screen.dart`, `flutter_app/lib/ui/album_screen.dart`, `flutter_app/lib/ui/home_shell.dart`, `flutter_app/test/albums_test.dart`
- Modify: `flutter_app/lib/ui/root_gate.dart` (ready state shows `HomeShell`), `flutter_app/test/root_gate_test.dart` if it asserts the timeline directly

**Interfaces:**
- `HomeShell`: `NavigationBar` with Photos and Albums destinations, state kept alive (`IndexedStack`).
- `albumsProvider` FutureProvider<List<GalleryFolder>>; `AlbumsScreen`: 2-column grid of cards (cover thumbnail via the thumbnail builder using `coverMsgId`/`coverRevision`, name, count), empty state "No albums yet", error with Retry, pull to refresh.
- `AlbumScreen(folder)`: `MediaGrid` over a `GallerySource` built from `folderTimeline(folderId)` / `folderPage(folderId, ...)` / `anchors`; app bar with the album name. (Anchors for folders: reuse `/v1/gallery/anchors` only if the Go folder timeline carries full anchors; check `internal/app/gallery.go` folder path and, if folder anchors are inline, make `loadAnchors` return the timeline already in hand.)
- [ ] **Step 1: Failing tests**: shell switches tabs and preserves the photos scroll position; albums list renders folders from the golden; empty and error states; tapping an album opens a grid titled with its name and requests only its first page.
- [ ] **Step 2-4:** run (FAIL), implement, gate.
- [ ] **Step 5: Commit** `feat(flutter): albums tab and album grid`.

## Task 6: Live contract check, README, final gate

**Files:**
- Modify: `flutter_app/test/live/live_bridge_test.dart`, `flutter_app/README.md`, ledger

- [ ] **Step 1:** extend the live test: `openImages()` against the real engine with no drive returns `BridgeException` code `unavailable`; `folders()` same; `anchors('x')` same (all 503 without an active drive).
- [ ] **Step 2:** run `flutter_app/tool/live_check.sh`; expect all live tests pass.
- [ ] **Step 3:** README P2 status; run the full Go gate and the full Flutter gate; `git status` clean.
- [ ] **Step 4: Commit** `test(flutter): live check for image and album routes`.

## Self-Review

- Spec coverage: grid with month headings and scrubber (Task 4), albums (Task 5), thumbnails over galleryimage with Go-owned cache and bounded Flutter cache (Tasks 1, 4), bounded memory (Tasks 3, 4).
- Real thumbnails cannot be viewed on the VPS without a signed-in drive; the Go integration test proves the bytes path, the Dart tests prove the UI logic, and the phone proves the rest.
- Not in P2: viewer, original images (P3), video playback (P4), smoothness profiling on the phone (P5).
- Risk: smooth scrolling on a real device is unmeasured until an APK exists. The ordering CI-then-P2 was your call; CI is still not written, so the first device run needs that workflow (Shadman's ok to push).
