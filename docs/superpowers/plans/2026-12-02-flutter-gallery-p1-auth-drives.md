# Flutter Gallery P1: Sign-in and Drive Selection Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On the phone, the Flutter app starts the Go engine itself, signs the user into Telegram (API setup, phone, code, optional 2FA), picks or creates the personal drive, and lands on the (still placeholder) timeline.

**Architecture:** Extend `backend/mobilebridge` with auth and drive routes behind small interfaces (fakes in tests, real adapters over `core.Engine`). Login stage is tracked by an event sink handed to the existing `auth.Service`; HTTP steps feed its existing channels. Dart loads `libtdrive_bridge.so` with `dart:ffi` (no Kotlin), gets `{port, token}`, and drives a state machine: loading, setup, phone, code, password, drive, ready. Go golden JSON stays the contract.

**Tech Stack:** Go 1.26 `net/http`, `backend/services/auth`, `backend/services/personaldrive`, `backend/services/channel`; Flutter 3.47, Riverpod 3, dio 5, `ffi`, `path_provider`.

**Spec:** `docs/superpowers/specs/2026-12-02-flutter-gallery-design.md` (phase P1; "Calls added after builder review" for the auth design). Builds on `2026-12-02-flutter-gallery-p0-bridge-spike.md` (done).

## Global Constraints

- Branch `custom/flutter-gallery`; local commits only. No push, no CI run, no APK, no real Telegram traffic, no real drive data without Shadman's ok.
- Bridge is `127.0.0.1` only, bearer token, no CORS (P0 behavior, unchanged).
- App ID `com.jeetraj.tdrive.flutter`; own sign-in; the existing Wails app must keep building and passing its tests untouched (no edits under `internal/`, `frontend/`, `backend/services/*`).
- Secrets (API hash, phone code, 2FA password) never appear in logs, error bodies or golden files; the Dart side never persists them. Tokens/session files stay in the Go data dir (app-private).
- Error JSON shape is the P0 one: `{"error": "...", "code": "..."}`; codes used: `unauthorized`, `unavailable`, `bad_request`, `not_found`, `conflict`, `internal`.
- Dart ids use `int` (64-bit); JSON is decoded with `jsonDecode` from plain text only.
- Dev environment: `export PATH=$PATH:/usr/local/go/bin:/opt/flutter/bin FLUTTER_ALLOW_ROOT=true`. `agy` edits files only; Cody runs gofmt, vet, tests, goldens (`-update`) and commits.

## Review Focus

- Wrong login code: login loops back to waiting_code with `code_rejected: true`; user can retry, no restart needed.
- Phone submitted twice, or code sent when not waiting: clear `conflict` error, no crash, no deadlock.
- App killed mid-login or Activity recreated: `StartEngine` is idempotent; `GET /v1/auth/status` after restart reports the true state (signed in via session file, else idle).
- Signed in but no personal drive yet: drive status `selection_required`; picker offers candidates and "create new"; zero candidates still works.
- Offline at login: error text surfaced, stage returns to idle, retry works.
- Secrets in logs: a test asserts request bodies never reach the log output.

---

## Task 1: Auth routes

**Files:**
- Create: `backend/mobilebridge/auth.go`, `backend/mobilebridge/auth_test.go`, `backend/mobilebridge/testdata/auth_status.json`

**Interfaces:**
- Produces:
  - `type AuthBackend interface { SystemStatus() string; SaveSetup(apiID int, apiHash string) string; StartLogin(ctx context.Context, phone string) error; SubmitCode(string); SubmitPassword(string); IsLoggedIn(ctx context.Context) bool }` (matches `*auth.Service`)
  - `type LoginTracker struct` implementing `Emit(name string, args ...any)` (the auth `EventSink`), with `Snapshot() AuthState`, `Reset()`
  - `type AuthState struct { Setup string "setup"; Stage string "stage"; SignedIn bool "signed_in"; CodeRejected bool "code_rejected"; Hint string "hint"; Error string "error" }`
  - `func NewAuthMux(b AuthBackend, t *LoginTracker) http.Handler` routes: `GET /v1/auth/status`, `POST /v1/auth/setup {api_id:int, api_hash:string}`, `POST /v1/auth/phone {phone}`, `POST /v1/auth/code {code}`, `POST /v1/auth/password {password}`

- [ ] **Step 1: Write failing tests** with a fake `AuthBackend`. Names and assertions:
  - `TestStatusMapsEvents`: emit `login-code-required` then status stage is `waiting_code`; `login-password-required` plus `gothint` "pet" gives `waiting_password`, hint "pet"; `login-error` "boom" gives stage `idle`, error "boom"; `login-success` gives `signed_in` true, stage `idle`.
  - `TestCodeRejectedFlag`: `login-code-invalid` sets `code_rejected` true; the next `login-code-required` clears it.
  - `TestSetupStatus`: `SystemStatus()` "NEEDS_SETUP" gives setup `needs_setup`; "READY_FOR_LOGIN" gives `ready`.
  - `TestSetupSaveValidation`: api_id <= 0 or empty hash gives 400 `bad_request`; success gives 200 `{"ok":true}`; a backend "Error: x" result gives 400 with that text.
  - `TestPhoneStartsLoginOnce`: first POST gives 202 and the fake saw one `StartLogin`; a second POST while stage is not idle gives 409 `conflict`.
  - `TestCodeAndPasswordConflictWhenNotWaiting`: POST code while stage `idle` gives 409; while `waiting_code` gives 202 and the fake got the code. Same for password.
  - `TestStatusReportsSignedInFromBackend`: tracker idle but `IsLoggedIn` true gives `signed_in` true.
  - `TestGoldenAuthStatus`: encode a fixed `AuthState` to `testdata/auth_status.json` via the existing golden helper (`-update` flag).
  - `TestSecretsNotLogged`: capture `slog` default handler output while posting code/password/hash; output must not contain the values.
- [ ] **Step 2: Run** `go test ./backend/mobilebridge/ -run 'Auth|Status|Setup|Phone|Secrets' -count=1`; expect FAIL (undefined).
- [ ] **Step 3: Implement** `auth.go`. `LoginTracker` maps event names: `login-code-required` to stage waiting_code; `login-password-required` to waiting_password; `gothint` to Hint; `login-code-invalid` to CodeRejected; `login-error` to idle plus Error; `login-success` to idle plus SignedIn. Phone handler calls `StartLogin` with a context that is NOT the request context (use a bridge-lifetime context passed to `NewAuthMux`; add param `ctx context.Context`) and sets stage `starting` before returning 202. Reuse `writeAPIError` and the JSON helpers from `gallery.go`; limit request bodies to 4 KB.
- [ ] **Step 4: Generate the golden** `go test ./backend/mobilebridge/ -run GoldenAuth -update`, then rerun the package with `-race`; expect PASS.
- [ ] **Step 5: Commit** `feat(bridge): auth routes with login stage tracker`.

## Task 2: Drive routes

**Files:**
- Create: `backend/mobilebridge/drives.go`, `backend/mobilebridge/drives_test.go`, `backend/mobilebridge/testdata/{drives,drive_state,candidates}.json`

**Interfaces:**
- Produces:
  - `type DriveBackend interface { Prepare(ctx context.Context) (DriveState, error); Discover(ctx context.Context) ([]DriveCandidate, error); Select(ctx context.Context, channelID int64) error; Create(ctx context.Context) error; ListChannels() ([]DriveInfo, error); SetActive(channelID int64) error }`
  - `DriveState{Status string "status" ("ready"|"selection_required"); ActiveChannelID int64 "active_channel_id"}`; `DriveCandidate{ID int64; Title string; CreatedAt int64 "created_at"; HasActivity bool "has_activity"; Recommended bool}`; `DriveInfo{ID int64; Title string; Kind string; IsActive bool "is_active"}`
  - `func NewDriveMux(b DriveBackend) http.Handler`: `GET /v1/drives` (list, `{"drives":[...]}`), `GET /v1/drives/personal` (Prepare), `GET /v1/drives/candidates`, `POST /v1/drives/personal/select {channel_id}`, `POST /v1/drives/personal/create`, `POST /v1/drives/active {channel_id}`

- [ ] **Step 1: Write failing tests** with a fake backend: list returns `"drives":[]` (non-nil) when empty; Prepare reflects both statuses; candidates empty gives `"candidates":[]`; select with `channel_id` 0 or missing gives 400; select error maps to 500 `internal` but a "backend not ready" error maps to 503 `unavailable`; create twice is the backend's concern, handler just forwards; big id `1152921504606846976` survives a round trip; golden files for list, state and candidates (one recommended candidate with a big id).
- [ ] **Step 2: Run** to see FAIL.
- [ ] **Step 3: Implement** `drives.go`; request contexts get the 30 s timeout used elsewhere in the package (create and select may contact Telegram, so 60 s for those two).
- [ ] **Step 4: Goldens** with `-update`, then `go test -race -count=1 ./backend/mobilebridge/`; expect PASS.
- [ ] **Step 5: Commit** `feat(bridge): drive selection routes with golden contract`.

## Task 3: Wire real engine, smoke on VPS

**Files:**
- Modify: `backend/mobilebridge/engine.go`, `backend/mobilebridge/engine_test.go`, `cmd/tdrive-bridge/main_test.go`

**Interfaces:**
- Consumes: `NewAuthMux`, `NewDriveMux`, `LoginTracker`.
- Produces: `Engine` interface gains `Auth() AuthBackend` and `Drives() DriveBackend`; `StartEngine` mounts one mux: `/v1/auth/` and `/v1/drives` to the new muxes, everything else to the gallery mux; `/v1/status` stays; the engine's auth service is built with the shared `LoginTracker` as its event sink.

- [ ] **Step 1: Test** (fake engine): `GET /v1/auth/status` and `GET /v1/drives/personal` through `StartEngine` return 200 with the bearer token and 401 without; gallery 503 behavior unchanged.
- [ ] **Step 2: Implement** `coreEngine` adapters: `Auth()` returns `core.Engine.AuthService()` created with the tracker (`core.Config.Events` is the engine-level sink; also route events through the tracker by wrapping: `multiSink{tracker, nop}`); `Drives()` is a thin adapter over `PersonalDriveService()` and `ChannelService().ListChannels()`/`SetActiveChannel`. Check how `core.Engine` constructs its auth service first (`AuthService()` at engine.go:591) and pass the tracker through `core.Config.Events`.
- [ ] **Step 3: Gate** `gofmt -l`, `go vet ./backend/mobilebridge/ ./cmd/tdrive-bridge/`, `go test -race -count=1 ./backend/mobilebridge/... ./cmd/tdrive-bridge/`, and `go build ./cmd/tdrive-bridge`.
- [ ] **Step 4: Smoke** (Cody, empty temp dirs only): run the binary; expect `GET /v1/auth/status` `setup:"needs_setup"`; `POST /v1/auth/setup` with a dummy api_id 1 and hash `x` gives 200 and status becomes `ready`; `GET /v1/drives/personal` gives a sane `unavailable`/error and no panic; SIGINT exits 0. Delete the temp dir after.
- [ ] **Step 5: Commit** `feat(bridge): mount auth and drive routes on the engine`.

## Task 4: Dart models and client for auth and drives

**Files:**
- Create: `flutter_app/lib/models/auth.dart`, `flutter_app/lib/models/drives.dart`, `flutter_app/test/auth_models_test.dart`
- Modify: `flutter_app/lib/api/bridge_client.dart`, `flutter_app/test/fixtures/` (via `tool/sync_fixtures.sh`)

**Interfaces:**
- Produces: `AuthState.fromJson` mirroring Task 1 fields (enum-like strings kept as `String`, constants `AuthStage.idle/starting/waitingCode/waitingPassword`); `DriveState`, `DriveCandidate`, `DriveInfo` mirroring Task 2.
- `abstract class AuthApi { Future<AuthState> authStatus(); Future<void> saveSetup(int apiId, String apiHash); Future<void> submitPhone(String phone); Future<void> submitCode(String code); Future<void> submitPassword(String password); }`
- `abstract class DriveApi { Future<DriveState> prepareDrive(); Future<List<DriveCandidate>> candidates(); Future<void> selectDrive(int id); Future<void> createDrive(); }`
- `BridgeClient` implements `GalleryApi`, `AuthApi`, `DriveApi`; POST bodies are JSON; same error mapping as P0.

- [ ] **Step 1: Failing tests** `auth_models_test.dart`: parse each golden (`auth_status.json`, `drive_state.json`, `candidates.json`, `drives.json`); big id preserved; `BridgeClient` against a Dio with a fake `HttpClientAdapter`: POSTs carry bearer header and JSON body (`{"phone":"+1"}`), 409 body maps to `BridgeException('conflict', ...)`.
- [ ] **Step 2: Run** `flutter test`; expect FAIL.
- [ ] **Step 3: Implement** the models and client methods; run `tool/sync_fixtures.sh` first.
- [ ] **Step 4: Gate** `dart format`, `flutter analyze --no-fatal-infos` clean, `flutter test` green.
- [ ] **Step 5: Commit** `feat(flutter): auth and drive models and client`.

## Task 5: Start the engine from Dart (dart:ffi)

**Files:**
- Create: `flutter_app/lib/bridge/launcher.dart`, `flutter_app/test/launcher_test.dart`
- Modify: `flutter_app/pubspec.yaml` (add `ffi`, `path_provider`), `flutter_app/lib/main.dart`

**Interfaces:**
- Produces: `class BridgeInfo { final int port; final String token; String get baseUrl => 'http://127.0.0.1:$port'; factory BridgeInfo.fromJson(Map<String, dynamic>) }`; `abstract class BridgeLauncher { Future<BridgeInfo> start(); }`; `class FfiBridgeLauncher implements BridgeLauncher` (opens `libtdrive_bridge.so`, calls `TDriveBridgeStart(dataDir, cacheDir)` using `getApplicationSupportDirectory()` and `getApplicationCacheDirectory()`, frees the returned string with `TDriveBridgeFree`, throws `BridgeException('engine', msg)` on `{"error":...}`); `final bridgeInfoProvider = FutureProvider<BridgeInfo>` using a `bridgeLauncherProvider`.
- Design note: the spec says the engine starts from Application/first engine attach. With `dart:ffi` it starts from `main()`; the Go side is process-wide and idempotent, so Activity recreation just returns the same port and token. Record this in the README.

- [ ] **Step 1: Failing tests**: `BridgeInfo.fromJson` parses the dev-binary line; fake launcher error surfaces as a `BridgeException`; error JSON `{"error":"x"}` decoding helper (extract the pure JSON-decoding into `parseStartResult(String)` and test it).
- [ ] **Step 2: Run** to see FAIL; **Step 3: Implement.** Keep FFI calls out of tests (only `parseStartResult` and the fake are tested; the real launcher needs the `.so`, proven by CI/phone).
- [ ] **Step 4: Gate** analyze plus test. **Step 5: Commit** `feat(flutter): start Go engine over dart:ffi`.

## Task 6: Sign-in and drive screens

**Files:**
- Create: `flutter_app/lib/state/session.dart`, `flutter_app/lib/ui/setup_screen.dart`, `phone_screen.dart`, `code_screen.dart`, `password_screen.dart`, `drive_picker_screen.dart`, `flutter_app/lib/ui/root_gate.dart`, tests `flutter_app/test/root_gate_test.dart`, `flutter_app/test/auth_flow_test.dart`
- Modify: `flutter_app/lib/main.dart` (home becomes `RootGate`)

**Interfaces:**
- Consumes: `AuthApi`, `DriveApi`, `GalleryApi`, `BridgeLauncher`.
- Produces: `sessionProvider` (AsyncNotifier) exposing `SessionState{ phase: loading|engineError|needsSetup|needsPhone|needsCode|needsPassword|needsDrive|ready, error?, codeRejected, hint }`; the notifier polls `authStatus` every 1 s only while `starting`/waiting for a transition, otherwise acts on user input; `RootGate` shows the matching screen and `TimelineScreen` when `ready`.

- [ ] **Step 1: Failing tests** with fake APIs: gate shows setup when `needs_setup`; phone then code then ready; wrong code shows an inline "Code not accepted, try again" and keeps the field; password screen shows the hint; drive picker lists candidates with the recommended one marked, tapping calls `selectDrive`, "Create new drive" calls `createDrive`; zero candidates shows only create; engine start failure shows message plus Retry; error from `submitPhone` (conflict) shows text; passwords/codes are not kept in provider state after submit (assert the notifier state has no such field and the text controller is cleared).
- [ ] **Step 2: Run** to see FAIL; **Step 3: Implement** (plain Material 3, no new packages; numeric keyboard for code; obscured password; api hash field obscured).
- [ ] **Step 4: Gate** `dart format`, analyze clean, all tests green.
- [ ] **Step 5: Commit** `feat(flutter): sign-in and drive picker screens`.

## Task 7: Live contract check and docs

**Files:**
- Create: `flutter_app/tool/live_check.sh`, `flutter_app/test/live/live_bridge_test.dart` (tagged `live`, skipped unless `BRIDGE_URL` and `BRIDGE_TOKEN` are set)
- Modify: `flutter_app/README.md`, `flutter_app/dart_test.yaml` or test tags config, `.superpowers/sdd/<plan>/progress.md`

- [ ] **Step 1: Write** the live test: with the real `BridgeClient` and Dio, call `authStatus()` (expects `setup` is `needs_setup` or `ready`), `timeline()` (expects `BridgeException` code `unavailable`), and a bad token (expects `unauthorized`).
- [ ] **Step 2: Write** `live_check.sh`: build `cmd/tdrive-bridge`, start it on fresh temp dirs, export the printed port/token, run `flutter test --tags live`, kill the binary, remove temp dirs.
- [ ] **Step 3: Run** `flutter_app/tool/live_check.sh`; expect all live tests pass against the real Go engine (this proves Dio and Go agree on the wire, including error mapping).
- [ ] **Step 4: Update README** (ffi start-up note, how to run the live check, P1 status) and the final gate: full Go suite for `./backend/mobilebridge/... ./cmd/tdrive-bridge/`, `flutter analyze`, `flutter test`.
- [ ] **Step 5: Commit** `test(flutter): live contract check against the Go bridge`.

## Self-Review

- Spec coverage: auth steps (Task 1, 6), drive selection (2, 6), start-up and lifecycle (3, 5), contract goldens (1, 2, 4), live wire proof (7). Real Telegram login is not testable on the VPS without Shadman's account; it is verified on the phone after the first APK.
- Types: `AuthState`/`DriveState`/`DriveCandidate` field names are identical in Tasks 1, 2 and 4; `BridgeException` codes match the global list.
- Not in P1: images, thumbnails, grid data (P2), viewer (P3), video (P4).
- Proportion: plan is bodies-free; the implementer writes the handlers.
