# Flutter gallery and viewer for the TDrive fork

Status: draft, awaiting approval. Branch: custom/flutter-gallery (from custom/viewer-video-slides).

## Intent
Shadman wants the Android front end to stop being a WebView. He chose Flutter. He is not a developer and
delegated technical choices; every "call" below is Cody's, not something he agreed to.
Phase 1 replaces only the gallery and viewer (photo grid, albums, photo viewer, video slides that hand off to
playback). The existing Wails/Svelte app stays untouched and keeps working.

## Goals
- A Flutter Android app (`flutter_app/`) that signs in to Telegram, opens a drive, shows the Media timeline and
  albums in a smooth native-rendered grid, opens photos in a swipeable viewer, and plays videos.
- Videos are swipeable slides in the viewer: poster plus big play button, playback only on tap, never autoplay
  (each video starts a Telegram range stream). Same behaviour as the web fork branch.
- Reuse the Go backend (`backend/core.Engine`) unchanged in behaviour; no second Telegram client written in Dart.
- Builds only on GitHub Actions; signed with the fork keystore; installs side by side with the Wails fork app.

## Non-goals (Phase 1)
- File browser, uploads, downloads, vault/encryption UI, mounts, photo backup, settings, trash, updates.
- iOS, desktop, web.
- Replacing or deleting the Svelte app.

## Anti-goals
- Secrets (Telegram session, tokens) leaking outside the app: no unauthenticated local port, no tokens in logs.
- A Flutter gallery that is not smoother than the WebView one on his phone (that would defeat the point).
- Forking Go business logic into Dart.

## Constraints
- VPS cannot build Android (no JDK/SDK/NDK). Go and Flutter .so/APK builds run in GitHub Actions. The VPS
  can run `go test` and `flutter analyze/test` if Go and Flutter are installed there (Flutter is; Go is not and
  must be installed to write the bridge).
- `internal/app` is Wails-bound; do not import it from the new bridge. New code goes in a new Go package that
  uses `backend/core.Engine` and domain services directly, following `docs/architecture/runtime-and-platforms.md`
  (one engine owner, process lock, shutdown order).
- Separate applicationId (`com.jeetraj.tdrive.flutter`) means separate app-private data: a fresh sign-in.
- Do not push, build an APK, or touch the fork's secrets without Shadman's ok.

## Approaches considered
- A. Loopback HTTP/JSON bridge (chosen). New Go package serves the engine on 127.0.0.1 with a random per-launch
  bearer token; Go built as a c-shared `.so` (already how Wails Android is built) started by a small Kotlin
  loader; Dart uses dio; events over SSE. Reuses the existing image-over-HTTP design and can be tested on the
  VPS by running the same server as a desktop binary.
- B. gomobile AAR + method channels. No port, but gomobile only passes simple types so payloads become JSON
  strings anyway, and thumbnails would still need HTTP: two paths.
- C. dart:ffi into the .so. Fewest layers but hand-written C ABI and threading/lifecycle bugs hard to debug
  without a device.
Shadman delegated the choice; A is Cody's call.

## Design (calls made by Cody)
1. Go bridge package `backend/mobilebridge` (name is the builder's to adjust): `Start(dataDir, cacheDir) (port, token, err)`
   and `Stop()`, exported via cgo for the shared library; HTTP handlers for auth (phone, code, 2FA, status),
   drives, media timeline summary/anchors, pages, folders, neighbours, locate, image renditions (bytes), original
   image stream, video stream URL. JSON shapes mirror the existing Go types (`projection.GalleryTimeline`,
   `GalleryPage`) so the Dart models port directly.
2. Binding: loopback only, random port, bearer token held in memory by Flutter, rejected otherwise; no CORS.
3. Flutter app `flutter_app/`: Riverpod state, dio client, models in pure Dart (unit-testable against recorded
   JSON). Screens: sign-in, drive picker, Media timeline grid (virtualised, month headings, anchor scrubber),
   albums, viewer (PageView of photo/video slides, pinch zoom, original on demand).
4. Video playback: slides show poster + play; tap opens the stream in a native ExoPlayer view via a platform
   channel (reuse the repo's `MobilePlayerControls` ideas), not a Dart video plugin, to keep Telegram range
   streaming behaviour. Closing returns to the same viewer item.
5. Thumbnails: fetched over the bridge's image endpoint with an on-disk cache owned by Go; Flutter keeps a
   bounded in-memory image cache only.
6. CI: new workflow `.github/workflows/flutter-fork.yml`, manual dispatch plus push trigger on the branch:
   set up Go + NDK, build `.so` for arm64, flutter analyze/test, build signed APK, verify package id and not
   debug-signed. Reuse existing action SHA pins. Keystore reused from the fork's secrets (needs Shadman's ok).
7. Record in `flutter_app/README.md`: framework choice (Flutter, chosen by Shadman).

## Calls added after builder review (Cody's, marked as such)
- Auth: the blocking `auth.StartLogin` callback loop (WaitCode, WaitPassword) is wrapped in a Go login session
  object held by the bridge. HTTP exposes discrete steps (`POST /auth/phone`, `/auth/code`, `/auth/password`,
  `GET /auth/status`); each step feeds a channel the blocked loop waits on, with a timeout and cancel.
- Video handover: the bridge mints a per-stream unguessable path (`/stream/<random>`), valid for one open
  media item and revoked on close. ExoPlayer receives that URL only; no bearer header or token is passed to the
  player. Range requests are served by the existing media service; no second auth scheme.
- Lifecycle: the engine and bridge live for the Android process, started from the Application/first Flutter
  engine attach, never from an Activity. Stop is best-effort on `onTrimMemory`/terminate; the OS-held process
  lock (`backend.lock.guard`) releases on process death, so cold start after a kill is safe. Only the bridge
  owns the engine, so SQLite is accessed by the one existing engine owner (no second connection graph).

## Phases
- P0 Bridge spike: Go server with status + timeline summary, runnable on the VPS as a desktop binary; Flutter
  skeleton that renders the timeline from recorded JSON.
- P1 Auth and drive selection on device.
- P2 Albums-first home, album grids, persistent thumbnail cache (Shadman 2026-12-02: albums, not the all-photos timeline).
- P2b File manager: keep the current app's drive file manager as a second screen beside Albums (bottom bar: Albums | Files). Read-only browsing first (folders, files, sizes, sort, breadcrumbs via `GetFolderContents`); file actions (upload, download, rename, move, delete) come in later steps, each its own plan. Adds the tab bar that P2 deliberately omits.
- P3 Viewer, original images.
- P4 Video slides + native playback.
- P5 Smoothness profiling on his phone, fixes.
Each phase ends with local commit, green gates, and a check before any push/APK.

## Open risks
- `core.Engine` may assume Wails-only pieces (event sink, mobile paths); the bridge must supply its own EventSink.
- Process lock and Android lifecycle (app killed while engine open).
- Telegram login flow shapes in the current backend (`internal/app/vault_session.go`, `backend/auth`).
- Go c-shared plus Flutter plugin loading on a stripped release build.

## Left to the builder
Package and endpoint naming, exact JSON field names, Dart package choices, test layout, CI caching.
