# TDrive Flutter

Flutter frontend for TDrive (framework chosen by Shadman, 2026-12-02). Phase 1: gallery and viewer only.

- App ID: `com.jeetraj.tdrive.flutter` (installs beside the fork `com.jeetraj.tdrive.fork`; needs its own Telegram sign-in)
- Talks only to the Go bridge on `127.0.0.1` (token in `Authorization: Bearer`). See `docs/superpowers/specs/2026-12-02-flutter-gallery-design.md`.
- The Go golden files in `backend/mobilebridge/testdata` are the contract; `tool/sync_fixtures.sh` copies them to `test/fixtures/`.
- Builds: GitHub Actions only (`.github/workflows/flutter-fork.yml`). No Android SDK on the VPS.

## P1 status: sign-in and drive selection

- Flow: start engine, API setup, phone, code, optional 2FA password, drive picker, timeline (placeholder until P2).
- Engine start-up: `main()` loads `libtdrive_bridge.so` over `dart:ffi` (`lib/bridge/launcher.dart`) and calls `TDriveBridgeStart`. The Go side is process-wide and idempotent, so an Activity restart gets the same port and token.
- Contract: Go golden JSON in `backend/mobilebridge/testdata` is copied to `test/fixtures` by `tool/sync_fixtures.sh`.
- Live wire check (real Go binary, throwaway dirs, no Telegram): `tool/live_check.sh`.
- Not verifiable on the VPS: real Telegram login and the `.so` loading on a device; both need the first CI APK.

## P2 status: albums and thumbnails

- Tabs: Home, Photos, Albums, Files, Settings. Files is a read-only browser (folders, sort, details, download, open with) over /v1/files and /v1/downloads.
- After sign-in the app opens on Albums (cards with cover, name, count). An album opens a 4-column thumbnail grid, newest first. No all-photos timeline.
- Photos outside any folder show as an "All photos" card.
- Thumbnails come from the engine's loopback image server (capability URL from `POST /v1/gallery/images/open`). Never log that URL.
- Thumbnails are cached on disk in the app cache folder, 1 GB LRU, surviving restarts. Albums menu > "Clear thumbnail cache" (or Android Clear cache) empties it.
- Album pages load in order; only 6 pages stay in memory. Image memory capped at 80 MB / 600 images.
- Not done: viewer (P3), video (P4), file manager (P2b). Smoothness on a real phone is unmeasured until an APK exists.
