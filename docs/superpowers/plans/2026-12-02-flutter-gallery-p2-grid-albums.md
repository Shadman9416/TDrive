# Flutter Gallery P2: Albums-First Gallery Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal (revised: Shadman wants albums, not the timeline):** After sign-in the app opens straight to Albums: cards with cover thumbnails. Tapping an album opens a plain thumbnail grid of that album's photos (newest first, no month headings). There is NO all-photos timeline screen and no bottom tab bar. Tapping a photo does nothing yet (viewer is P3).

**Architecture:** Thumbnails reuse `backend/galleryimage` unchanged. A new bridge route opens one image capability for the active drive and returns its `base_url`; Dart builds `<base_url>/<msgId>/thumbnail?revision=<n>` and loads it with `Image.network` (the capability token lives in the path, so no headers). A pure-Dart `GallerySource` owns anchors and a bounded page cache per album; grid cells ask it for their item on build. Albums and later the viewer share that source type.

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
- Library with photos but no albums (all in root): show a single "All photos" card (folder id empty/root) so photos stay reachable; confirm the real folder id for root in `internal/app/gallery.go` before coding.
- Thumbnail cache: survives app restart; honors the 1 GB cap with LRU eviction; Clear really empties the folder; an unreadable or corrupt cached file falls back to a fresh fetch, never a broken tile.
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

## Task 1b: Persistent thumbnail cache (Shadman's request)

Finding: the engine already keeps fetched thumbnails on disk (`backend/thumbnail.Cache`, sharded files, LRU, index rebuilt by scanning the folder on first use, so it survives app restarts). P1 already points it at the app's Android cache folder. Today it is capped at 256 MB. Goal: thumbnails stay on the phone until Shadman clears the cache.

**Files:** Modify `backend/mobilebridge/engine.go`; create `backend/mobilebridge/cache.go`, `backend/mobilebridge/cache_test.go`; modify `flutter_app/lib/api/bridge_client.dart`, `flutter_app/lib/ui/albums_screen.dart`.

- Location stays the app cache folder (`getApplicationCacheDirectory`): Android Settings > Storage > Clear cache wipes it, which is exactly the "unless I clear the cache" behavior. Known catch: Android may also purge cache folders on its own when the phone is nearly out of storage.
- Raise the cap from 256 MB to 1 GB (constant `thumbCacheBytes`), so thousands of thumbnails stay.
- Routes: `GET /v1/cache` returns `{"used_bytes":N,"max_bytes":N,"entries":N}`; `POST /v1/cache/clear` clears via `Cache.Clear()` and returns `{"ok":true}`. Interface `CacheBackend{Usage()(int64,int64,int); Clear() error}`, adapter over the engine's thumb cache.
- App: Albums app bar overflow menu "Clear thumbnail cache" shows "Using 42 MB" and a confirm dialog; after clearing, grids reload thumbnails on demand.
- [ ] **Step 1: Failing tests:** route golden `cache_usage.json`; clear returns ok and usage drops to 0 (real `thumbnail.Cache` on a temp dir); **restart test:** put an entry, build a NEW `thumbnail.Cache` on the same dir, entry is still readable (proves persistence across engine restarts); Dart: menu shows the size, confirm clears, cancel does not call the API.
- [ ] **Step 2-4:** run (FAIL), implement, gate.
- [ ] **Step 5: Commit** `feat: persistent thumbnail cache with usage and clear`.

## Task 2: Dart client for albums, anchors and image capability

**Files:**
- Modify: `flutter_app/lib/api/bridge_client.dart`, `flutter_app/lib/models/gallery.dart`
- Create: `flutter_app/lib/models/images.dart`, `flutter_app/test/gallery_client_test.dart`

**Interfaces:**
- `class ImageSession { final String baseUrl; final String token; final int channelId; String thumbnailUrl(GalleryItem i) => '$baseUrl/${i.msgId}/thumbnail?revision=${i.revision}'; String previewUrl(...); String originalUrl(...) }` with `fromJson`.
- `GalleryApi` gains: `Future<List<GalleryFolder>> folders()`, `Future<GalleryTimeline> folderTimeline(String folderId)`, `Future<GalleryPage> folderPage(String folderId, {String? cursor, int limit})`, `Future<ImageSession> openImages()`. Existing `page` signature unchanged. Fakes in existing tests get the new methods (update them).
- [ ] **Step 1: Failing tests**: parse `folders.json` golden into `GalleryFolder` (cover ids exact); `ImageSession.fromJson` and URL builders (big msg id, revision); client calls hit the right paths (`/v1/gallery/anchors?generation=g`, `/v1/gallery/folder/<id>/timeline` with the id URL-encoded, `/v1/gallery/images/open` is a POST); 503 `unavailable` maps to `BridgeException('unavailable', ...)`.
- [ ] **Step 2-4:** run (FAIL), implement, gate.
- [ ] **Step 5: Commit** `feat(flutter): client for albums, anchors and image capability`.

## Task 3: GallerySource (pure Dart page cache)

> **Revised after Task 2 (finding):** folder timelines have NO anchors (`MediaFolderTimeline` returns `anchors: []`); folder pages chain only through `next_cursor` (keyset), and a folder is small (hundreds to a few thousand). So the source is SEQUENTIAL: page 0 uses cursor `""`; page k's cursor is page k-1's `next_cursor`. Keep a small map of known cursors per page start (cursors survive page eviction); `request(index)` loads missing pages in order up to the one covering `index`, deduped. No `loadAnchors` and no `anchors()` API. The rest (LRU of 6 pages, stale generation, errors with retry, dispose) is unchanged. The `loadPage` signature becomes `Future<GalleryPage> Function(String? cursor, int limit)`.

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

## Task 4: Thumbnail grid widget (used by albums)

**Files:**
- Create: `flutter_app/lib/ui/media_grid.dart`, `flutter_app/lib/ui/thumbnail_tile.dart`, `flutter_app/lib/state/gallery_providers.dart`, `flutter_app/test/media_grid_test.dart`
- Modify: `flutter_app/lib/main.dart` (cap image cache to 80 MB / 600 images)
- Leave `timeline_screen.dart` and its test in place but unused by the app (removed in a later cleanup, not now).

**Interfaces:**
- `imageSessionProvider` (FutureProvider<ImageSession>, no auto retry) from `galleryApiProvider.openImages()`.
- `typedef ThumbnailBuilder = Widget Function(BuildContext, GalleryItem, String url)`; `thumbnailBuilderProvider` default uses `Image.network(url, fit: BoxFit.cover, cacheWidth: 256, gaplessPlayback: true, errorBuilder: placeholder)`; tests override with a colored box.
- `MediaGrid({required GallerySource source, required int totalCount, required ImageSession session, void Function(int index, GalleryItem item)? onTap})`: one `SliverGrid` (4 columns, 2px gaps, no headings) on a `CustomScrollView` with an interactive `Scrollbar`; each cell calls `source.request(index)` from a post-frame callback and shows a placeholder until `peek` has the item; videos get a play badge. Rebuilds via `ListenableBuilder`. When `source.stale`, shows a "Album updated" banner with Reload. First image load error in a grid invalidates `imageSessionProvider` once (loop guard).
- [ ] **Step 1: Failing tests** with fakes: only visible cells' pages are requested for a 10,000-photo fake; placeholder then thumbnail after the page resolves; video play badge; tap calls `onTap` with right index/item; stale banner; zero items shows "No photos in this album".
- [ ] **Step 2-4:** run (FAIL), implement, gate.
- [ ] **Step 5: Commit** `feat(flutter): thumbnail grid widget`.

## Task 5: Albums home and album grid

**Files:**
- Create: `flutter_app/lib/ui/albums_screen.dart`, `flutter_app/lib/ui/album_screen.dart`, `flutter_app/test/albums_test.dart`
- Modify: `flutter_app/lib/ui/root_gate.dart` (ready state shows `AlbumsScreen`, not the timeline), `flutter_app/test/root_gate_test.dart` (assert Albums instead of timeline)

**Interfaces:**
- `albumsProvider` FutureProvider<List<GalleryFolder>>; `AlbumsScreen` is the home: app bar "Albums", 2-column grid of cards (cover via the thumbnail builder using `coverMsgId`/`coverRevision`, name, item count), sorted by latest upload (as returned), empty state "No albums yet", error with Retry, pull to refresh.
- `AlbumScreen(folder)`: app bar with the album name; `MediaGrid` over a `GallerySource` built from `folderTimeline(folderId)` / `folderPage(folderId, ...)`. Folder timelines carry anchors inline if `internal/app/gallery.go` folder path says so; then `loadAnchors` returns the timeline in hand, else call `anchors`.
- [ ] **Step 1: Failing tests**: ready state shows Albums; cards render from the folders golden; empty and error states; tapping an album opens a grid titled with its name and requests only its first page; back returns to Albums.
- [ ] **Step 2-4:** run (FAIL), implement, gate.
- [ ] **Step 5: Commit** `feat(flutter): albums home and album grid`.

## Task 6: Live contract check, README, final gate

**Files:**
- Modify: `flutter_app/test/live/live_bridge_test.dart`, `flutter_app/README.md`, ledger

- [ ] **Step 1:** extend the live test: `openImages()` against the real engine with no drive returns `BridgeException` code `unavailable`; `folders()` same; `anchors('x')` same (all 503 without an active drive).
- [ ] **Step 2:** run `flutter_app/tool/live_check.sh`; expect all live tests pass.
- [ ] **Step 3:** README P2 status; run the full Go gate and the full Flutter gate; `git status` clean.
- [ ] **Step 4: Commit** `test(flutter): live check for image and album routes`.

## Self-Review

- Spec coverage (revised, albums-first, month headings and the all-photos timeline dropped at Shadman's request): album grid (Task 4), albums home (Task 5), thumbnails over galleryimage with Go-owned cache and bounded Flutter cache (Tasks 1, 4), bounded memory (Tasks 3, 4).
- Real thumbnails cannot be viewed on the VPS without a signed-in drive; the Go integration test proves the bytes path, the Dart tests prove the UI logic, and the phone proves the rest.
- Not in P2: viewer, original images (P3), video playback (P4), smoothness profiling on the phone (P5).
- Risk: smooth scrolling on a real device is unmeasured until an APK exists. The ordering CI-then-P2 was your call; CI is still not written, so the first device run needs that workflow (Shadman's ok to push).
