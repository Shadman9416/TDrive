# Flutter Gallery P0: Bridge Spike Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. In this repo each task is one agy run (`agy-delegate`), "edit files only", Cody runs gates and commits.

**Goal:** Prove the architecture end to end without a phone: a Go loopback bridge that serves the gallery read API as JSON, a Flutter app skeleton that renders a month-grouped timeline from that JSON contract, and a CI workflow that can build the Go `.so` + signed APK (written, not run).

**Architecture:** New Go package `backend/mobilebridge` wraps `core.Engine` read/auth services behind a token-guarded `127.0.0.1` HTTP server; images reuse the existing `backend/galleryimage` server unchanged. Go golden JSON files are the contract: Go tests write/verify them, Dart tests read the same files. Flutter lives in `flutter_app/`.

**Tech Stack:** Go 1.26.11 (go.mod), `net/http`, cgo c-shared; Flutter (VPS `/opt/flutter`), Riverpod, dio; GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-02-flutter-gallery-design.md`

**Scope note:** The spec spans six phases. This plan is P0 only. P1 (sign-in + drive pick), P2 (grid/albums on device), P3 (viewer), P4 (video), P5 (smoothness) each get their own plan after P0 is verified, so each plan yields working, testable software.

## Global Constraints
- Do not import `TDrive/internal/app` from new code (Wails-bound). Copy wire shapes from `internal/app/gallery.go` (`GalleryItem`, `GalleryPage`, `galleryPageToWire`).
- JSON field names are exactly those of `projection.GalleryTimeline/GalleryBucket/GalleryAnchor/GalleryFolder/GalleryLocation` and `GalleryItem` json tags (e.g. `msg_id`, `content_hash`, `revision`).
- Bridge binds `127.0.0.1` only, random port, 256-bit random bearer token, no CORS headers; reject any `Host` not equal to the listener address; constant-time token compare.
- applicationId `com.jeetraj.tdrive.flutter`; separate from `com.jeetraj.tdrive.fork`.
- No push, no APK build, no use of fork secrets without Shadman's ok. Local commits per task.
- Do not edit `frontend/`, `internal/app/`, or existing workflows.
- Telegram ids exceed 2^53: carry channel ids as strings in anything Dart parses (Dart `int` is 64-bit, but JSON via `dart:convert` is safe; still model as `int` and test a 2^60 value).

## Review Focus
- Wrong/missing token or Host header → 401/403, never data (Task 2 test).
- Engine not ready / no active drive → 503 JSON error, not panic or empty 200 (Task 3 test).
- Empty library (0 items, 0 buckets) renders an empty state, not a crash (Task 6 test).
- Channel/msg ids ≥ 2^53 survive Go→JSON→Dart unchanged (Task 3 golden + Task 6 test).
- Second `Start` while running, and `Stop` twice, are safe (Task 2 test).

## File Structure
- `backend/mobilebridge/bridge.go` — Bridge lifecycle (Start/Stop), token+host middleware, status route.
- `backend/mobilebridge/gallery.go` — `GalleryReader` interface + gallery JSON routes.
- `backend/mobilebridge/wire.go` — wire types for pages/items copied from the Wails app.
- `backend/mobilebridge/testdata/*.json` — golden contract files shared with Dart.
- `backend/mobilebridge/cshared/cshared.go` — cgo exports (build tag `android`).
- `cmd/tdrive-bridge/main.go` — desktop dev binary running the bridge on a real engine.
- `flutter_app/` — Flutter project.
- `.github/workflows/flutter-fork.yml` — CI.

---

### Task 1: Toolchain on the VPS

**Files:** none in repo. Install Go under `/usr/local/go`; do not touch Flutter.

**Interfaces:** Produces: `go` on PATH in `/etc/profile.d/go.sh`.

- [ ] **Step 1:** Install Go 1.26.11 from go.dev (linux-amd64 tarball, verify sha256 against go.dev/dl JSON), extract to `/usr/local/go`, add PATH file.
- [ ] **Step 2:** Run `cd /root/src/TDrive && go version && go build ./backend/... && go test ./backend/galleryimage/... ./backend/services/read/...` — Expected: version prints `go1.26.11`, build exits 0, tests `ok`. If `go build ./backend/...` needs cgo libs that are missing, record exact error and which packages build, then continue with the buildable subset.
- [ ] **Step 3:** Record the baseline pass/fail list in the commit-less note `docs/superpowers/plans/p0-baseline.txt` (commit).

### Task 2: Bridge lifecycle, token and host guard

**Files:**
- Create: `backend/mobilebridge/bridge.go`, `backend/mobilebridge/bridge_test.go`

**Interfaces:**
- Produces:
  - `type Info struct { Port int; Token string }` (json `port`, `token`)
  - `type Bridge struct{...}`; `func New(h http.Handler) *Bridge` where `h` is the route mux registered by later tasks (mounted under `/v1/`)
  - `func (b *Bridge) Start() (Info, error)` — idempotent: a second call while running returns the same Info
  - `func (b *Bridge) Stop() error` — idempotent
  - Route `GET /v1/status` → `{"ok":true}` (guarded)

- [ ] **Step 1:** Tests in `bridge_test.go`: `TestStatusRequiresToken` (no header → 401; wrong token → 401; correct `Authorization: Bearer <token>` → 200 `{"ok":true}`), `TestRejectsForeignHost` (request with `Host: evil.example` → 403), `TestStartIdempotentAndStopTwice`, `TestListensOnLoopbackOnly` (listener address starts with `127.0.0.1:`).
- [ ] **Step 2:** Run `go test ./backend/mobilebridge/ -run Test -v` — Expected: FAIL (undefined).
- [ ] **Step 3:** Implement per the Interfaces block. Token from `crypto/rand` 32 bytes hex; compare with `subtle.ConstantTimeCompare`.
- [ ] **Step 4:** Rerun — Expected: PASS.
- [ ] **Step 5:** Commit `feat(bridge): loopback server with token and host guard`.

### Task 3: Gallery read routes + golden contract

**Files:**
- Create: `backend/mobilebridge/wire.go`, `backend/mobilebridge/gallery.go`, `backend/mobilebridge/gallery_test.go`, `backend/mobilebridge/testdata/{timeline.json,page.json,folders.json,location.json,error.json}`

**Interfaces:**
- Consumes: Task 2 `Bridge`, guard.
- Produces:
  - `type GalleryReader interface` with methods exactly mirroring `backend/services/read` (`MediaTimelineSummary(ctx, channelID int64) (projection.GalleryTimeline, error)`, `MediaTimelineAnchors(ctx, channelID int64, generation string)`, `MediaPage(ctx, channelID int64, cursor string, limit int) (readservice.GalleryPage, error)`, `MediaFolders`, `MediaFolderTimeline`, `MediaFolderPage`, `LocateMedia`, `MediaNeighbors`)
  - `func NewGalleryMux(r GalleryReader, activeChannel func() int64) http.Handler`
  - Routes (all `GET`, guarded): `/v1/gallery/timeline`, `/v1/gallery/anchors?generation=`, `/v1/gallery/page?cursor=&limit=`, `/v1/gallery/folders`, `/v1/gallery/folder/{id}/timeline`, `/v1/gallery/folder/{id}/page?cursor=&limit=`, `/v1/gallery/locate?msg_id=&generation=`, `/v1/gallery/neighbors?msg_id=&before=&after=&generation=`
  - Errors: JSON `{"error":"<message>","code":"<unavailable|bad_request|internal>"}`; no active drive (`activeChannel()==0`) → 503 `unavailable`.
  - `wire.go`: `GalleryItem`, `GalleryPage` and `pageToWire(readservice.GalleryPage) GalleryPage` copied from `internal/app/gallery.go`.

- [ ] **Step 1:** Tests using a fake `GalleryReader` and fixed data: one test per route comparing the response body to the golden file (`TestTimelineGolden`, `TestPageGolden`, `TestFoldersGolden`, `TestLocationGolden`), with a flag `-update` rewriting goldens; `TestNoActiveDriveIs503` (error.json shape); `TestBigIDsKeepPrecision` (channel id `1152921504606846976` and msg id above 2^53 appear verbatim in output); `TestBadLimitIs400`.
- [ ] **Step 2:** Run with `-run Gallery` — Expected: FAIL.
- [ ] **Step 3:** Implement routes; handlers use a 10 s context; page `limit` clamped to 1..500.
- [ ] **Step 4:** `go test ./backend/mobilebridge/... -update` once, review goldens contain the big ids and a realistic 2-bucket, 3-item sample; rerun without `-update` — Expected: PASS.
- [ ] **Step 5:** Commit `feat(bridge): gallery JSON routes and golden contract`.

### Task 4: Dev binary on a real engine

**Files:**
- Create: `cmd/tdrive-bridge/main.go`, `cmd/tdrive-bridge/main_test.go`

**Interfaces:**
- Consumes: Tasks 2–3; `core.New`, `engine.ReadService()`, `engine.ActiveChannelID`, `datadir.Set/SetCache`, `processlock.Acquire("bridge")`, `galleryimage.NewServer`.
- Produces: binary printing one JSON line `{"port":N,"token":"..."}` then serving until SIGINT. Flags: `--data-dir`, `--cache-dir` (required; refuses to run without them so it can never open the default dir by accident).

- [ ] **Step 1:** Test `TestRefusesWithoutDataDir` (flag parse returns error) and `TestPrintsInfoLine` using a fake engine factory injected via a package var.
- [ ] **Step 2:** Run — Expected: FAIL.
- [ ] **Step 3:** Implement `main` + `run(args, out io.Writer, newEngine func(...))`. Engine shutdown order follows `docs/architecture/runtime-and-platforms.md`.
- [ ] **Step 4:** Run tests — Expected: PASS. Then `go build -o /tmp/tdrive-bridge ./cmd/tdrive-bridge` exits 0. Do NOT run it against the daemon's real data dir; use an empty temp dir and check `/v1/status` and that `/v1/gallery/timeline` answers 503 (no drive) with curl.
- [ ] **Step 5:** Commit `feat(bridge): tdrive-bridge desktop dev binary`.

### Task 5: c-shared exports for Android

**Files:**
- Create: `backend/mobilebridge/cshared/cshared.go` (build tag `//go:build android && cgo`), `backend/mobilebridge/cshared/README.md`

**Interfaces:**
- Consumes: Tasks 2–4 engine assembly (factor the assembly in Task 4 into `mobilebridge.StartEngine(dataDir, cacheDir string) (*Bridge, Info, error)` if it is not already shareable; add it to `bridge.go`, with a test that passes a fake engine factory).
- Produces C exports: `char* TDriveBridgeStart(char* dataDir, char* cacheDir)` returns JSON `{"port":N,"token":"..."}` or `{"error":"..."}` (caller frees with `TDriveBridgeFree`); `void TDriveBridgeStop(void)`; `void TDriveBridgeFree(char*)`.

- [ ] **Step 1:** Test for `StartEngine` with fake factory: success returns Info; factory error returns error and leaves no listener.
- [ ] **Step 2:** Run — Expected: FAIL; implement; rerun — Expected: PASS.
- [ ] **Step 3:** Write `cshared.go`. It cannot compile on the VPS; gate here is `gofmt -l` clean and `go vet -tags android ./backend/mobilebridge/` limited to non-cgo files. Real compile happens in Task 7 CI.
- [ ] **Step 4:** Commit `feat(bridge): c-shared exports for android`.

### Task 6: Flutter skeleton rendering the timeline contract

**Files:**
- Create: `flutter_app/` via `flutter create --platforms=android --org com.jeetraj --project-name tdrive_flutter .` (set applicationId `com.jeetraj.tdrive.flutter`; set AGP 9.1.1 in `settings.gradle.kts`; add INTERNET to the main manifest; label "TDrive Flutter"), `flutter_app/README.md` (framework: Flutter, chosen by Shadman), `lib/models/gallery.dart`, `lib/api/bridge_client.dart`, `lib/ui/timeline_screen.dart`, `lib/main.dart`, `test/models_test.dart`, `test/timeline_screen_test.dart`, `test/fixtures/` (copy of Go goldens via `tool/sync_fixtures.sh`).

**Interfaces:**
- Produces:
  - `class GalleryTimeline { int channelId; String generation; int totalCount; int pageSize; List<GalleryBucket> buckets; List<GalleryAnchor> anchors; factory fromJson }` (+ `GalleryBucket`, `GalleryAnchor`, `GalleryItem`, `GalleryPage`, `GalleryFolder` mirroring the JSON field names in the goldens)
  - `class BridgeClient { BridgeClient(Dio dio, {required String baseUrl, required String token}); Future<GalleryTimeline> timeline(); Future<GalleryPage> page({String? cursor, int limit}); }` — throws `BridgeException(code, message)` on error JSON
  - `final timelineProvider` (FutureProvider) and `TimelineScreen` (month headings from buckets, grid of placeholder tiles sized by bucket counts, empty-state text "No photos yet")

- [ ] **Step 1:** Tests: `models_test.dart` parses every golden; asserts big-id values equal `1152921504606846976` etc.; `timeline_screen_test.dart` pumps with a fake `BridgeClient` (golden timeline → month headings visible; empty timeline → "No photos yet"; error JSON → error text with Retry button).
- [ ] **Step 2:** Run `cd flutter_app && flutter test` — Expected: FAIL.
- [ ] **Step 3:** Implement. Pure-Dart models (no Flutter imports) so `dart test`-style parsing stays simple.
- [ ] **Step 4:** `flutter analyze --no-fatal-infos && flutter test` — Expected: no warnings/errors, all pass.
- [ ] **Step 5:** `dart format` only touched files; commit `feat(flutter): skeleton app rendering gallery timeline contract`.

### Task 7: CI workflow (written, not run)

**Files:**
- Create: `.github/workflows/flutter-fork.yml`

**Interfaces:** Consumes: Task 5 exports, Task 6 app. Produces: `workflow_dispatch` + push on `custom/flutter-gallery`; jobs: Go tests (`go test ./backend/mobilebridge/... ./cmd/tdrive-bridge/...`), build `libtdrive_bridge.so` for arm64 with NDK clang into `flutter_app/android/app/src/main/jniLibs/arm64-v8a/`, `flutter analyze` + `flutter test`, `flutter build apk --release --target-platform android-arm64`, sign with the fork keystore secrets (same four secret names used by `android-fork.yml`), verify package id and not debug-signed. Reuse action SHA pins from `.github/workflows/android-fork.yml` and `release.yml`; never invent pins.

- [ ] **Step 1:** Write the workflow, mirroring the signing/verify steps of `android-fork.yml`.
- [ ] **Step 2:** Validate: `python3 -c "import yaml,sys;yaml.safe_load(open('.github/workflows/flutter-fork.yml'))"` — Expected: no error; `grep -c 'uses:'` pins all contain a 40-hex SHA.
- [ ] **Step 3:** Commit `ci: flutter fork build workflow (not yet run)`. Do not push; ask Shadman.

## Self-review (done)
- Spec coverage for P0: bridge (T2–T5), contract (T3, T6), skeleton (T6), CI (T7). Phases P1–P5 explicitly deferred to later plans.
- Types: `Info`, `Bridge`, `GalleryReader`, `NewGalleryMux`, `StartEngine`, `BridgeClient` used consistently across tasks.
- Proportion: plan states signatures, tests and gates, not bodies.
