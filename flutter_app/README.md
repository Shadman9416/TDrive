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
