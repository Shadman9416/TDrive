# TDrive Flutter

Flutter frontend for TDrive (framework chosen by Shadman, 2026-12-02). Phase 1: gallery and viewer only.

- App ID: `com.jeetraj.tdrive.flutter` (installs beside the fork `com.jeetraj.tdrive.fork`; needs its own Telegram sign-in)
- Talks only to the Go bridge on `127.0.0.1` (token in `Authorization: Bearer`). See `docs/superpowers/specs/2026-12-02-flutter-gallery-design.md`.
- The Go golden files in `backend/mobilebridge/testdata` are the contract; `tool/sync_fixtures.sh` copies them to `test/fixtures/`.
- Builds: GitHub Actions only (`.github/workflows/flutter-fork.yml`). No Android SDK on the VPS.
