# P3: photo viewer, video player, settings (short design)

Status: draft, awaiting approval. Branch: custom/flutter-gallery. Parent: 2026-12-02-flutter-gallery-design.md
(this merges the old P3 viewer and P4 video phases, per Shadman 2026-12-03).

## Why
First real-phone test (2026-12-03): sign-in, drive setup (6-8 min), albums and thumbnails work. Tapping a photo or
video does nothing, and there is no settings page. The app is not usable as a gallery until both exist.

## Goals
- Tap a thumbnail -> full-screen viewer, swipe left/right through the album, pinch-zoom photos, shows the
  thumbnail instantly then the larger preview.
- Video: slide shows poster + play button; playback only on tap, never autoplay; seeking works; closing returns
  to the same item.
- Settings page (gear in Albums app bar): thumbnail cache size + clear, switch drive, sign out, app version,
  rate-limit pause count.

## Non-goals
File manager (P2b), uploads/downloads, original-file save, trash, faster first setup (investigated after P3).

## Anti-goals
Video autoplay (each play opens a Telegram range stream); leaking tokens into URLs handed to players beyond the
per-stream random path; sign out that leaves the Telegram session on disk.

## Approaches considered (video, the hard part)
A. Native ExoPlayer view via platform channel (original design). Best range/seek behaviour; needs Kotlin glue,
   a PlatformView, and cannot be tested on the VPS.
B. Flutter `video_player` plugin (wraps ExoPlayer, plays a plain http URL with Range support). No Kotlin of our
   own, fits the existing Dart-only app, testable at the URL level. Same ExoPlayer underneath.
C. Open video in the phone's external player. Simplest, but leaves the app and ignores per-stream URLs.
Pick: B. It gives A's engine without custom native code. Risk: some containers (.mkv audio/HEVC) depend on the
phone's codecs; fallback is to show "can't play this format" with an "open in other app" later.

## Design
1. Go bridge: `POST /v1/media/open {channel_id, message_id}` -> uses `core.Engine.MediaService().OpenStream`
   (existing loopback media server with Range) and returns `{url, token}`; `POST /v1/media/close {token}` revokes.
   Streams are closed when the player closes, and all on engine Close. Preview images reuse the existing image
   session (`kind=preview`) from P2.
2. Dart: `MediaApi` (open/close), `ViewerScreen` (PageView over the album's loaded items via GallerySource,
   InteractiveViewer for photos, preview URL `<base>/<msgId>/preview?revision=n` loaded through the existing
   ThumbnailFetcher so the 429 pause and request cap apply), `VideoSlide` (poster, play, `video_player`,
   dispose + close on page change), `SettingsScreen`.
3. Settings: cache usage/clear (exists), switch drive -> clears active drive selection and returns to picker
   (needs `POST /v1/drives/personal/clear`, call to verify what core offers), sign out -> engine logout +
   wipe session, return to sign-in. Rate-limit count read from the ThumbnailFetcher.
4. Tests: Go goldens for media open/close; Dart client tests with fake adapter; widget tests for viewer paging,
   zoom state reset, video slide lifecycle (player faked); live-check routes unavailable without a drive.
5. CI: add nothing new; `video_player` is plain Dart + Android plugin, built by the existing workflow.
   Cleartext http to 127.0.0.1 needs `usesCleartextTraffic`/network config for loopback (check manifest; the
   thumbnails already work over http so this is likely already allowed).

## Left to the builder
Exact settings layout, viewer chrome (counter, close button), poster fetch timing.

## Risks
Video formats the phone cannot decode; Telegram flood waits during seek (engine retries; player may stall, show
buffering); logout semantics in core (verify before coding).
