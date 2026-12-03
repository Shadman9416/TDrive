# Flutter P5 file manager (step 1, read-only) - implementation plan

Spec: `docs/superpowers/specs/2026-12-03-flutter-p5-file-manager-design.md` (approved 2026-12-03).
Branch: `custom/flutter-gallery`. Execution: superpowers:subagent-driven-development, one task per subagent,
serial unless files are disjoint (max 3 at once). Every task: TDD where practical, local commit, gates green.
Subagents: do NOT push, do NOT deploy, do NOT touch prod data, never print tokens (`[REDACTED]`).

Gates
- Go: `cd backend && /usr/local/go/bin/go vet ./mobilebridge/... && /usr/local/go/bin/go test ./mobilebridge/...`
- Flutter: `export PATH=$PATH:/opt/flutter/bin FLUTTER_ALLOW_ROOT=true; cd flutter_app && dart format lib test && flutter analyze && flutter test`

Findings that shape the plan
- `read.Service.FolderContentsContext(ctx, channelID, parentID)` and `read.Service.Search(channelID, q, limit)` read the
  local SQLite projection: no Telegram calls. Wire shape mirrors `internal/app/app.go` `GetFolderContents`.
- `/v1/media/open` rejects non-media files (`ErrUnsupportedMediaType`), so it cannot serve a generic download.
- The original app downloads via `fileservice.StartResumableDownload` (progress by request id, cancellable).
  The bridge needs its own download route that writes into an app-owned directory.
- Bridge pattern to copy: `gallery.go` (`GalleryReader` + `NewGalleryMux`), wired in `engine.go` through small
  `xxxProvider` interfaces; fakes in tests.

## Task 1: Bridge browse + search routes (Go)
Files: create `backend/mobilebridge/files.go`, `files_test.go`; edit `engine.go` (provider + `root.Handle("/v1/files/", ...)`).
- `FilesReader` interface: `FolderContents(ctx, channelID, parentID) (read.FileSystem, error)`, `Search(channelID, q, limit)`, `StorageUsed(channelID)`.
- Routes: `GET /v1/files/folder?parent=`, `GET /v1/files/search?q=&limit=` (limit default 50, max 200, empty q -> []),
  `GET /v1/files/storage`. Use `withChannel`, same auth and error style as gallery (`writeAPIError`, no internal error text).
- JSON: folders `{id,name,parent_id}`; files `{msg_id,name,size,parent_id,upload_time,encrypted,plaintext_size,revision}`;
  search `{type,id,name,parent_id,size}`. Non-nil empty arrays.
- Tests: fake reader; root + nested folder, empty folder, search limit clamp, no active channel, error mapping, auth required.
- Leave alone: gallery.go, media.go, images.go.

## Task 2: Dart models, client, providers (Flutter)
Files: create `lib/models/files.dart`, `lib/state/files_providers.dart`, `test/files_client_test.dart`; edit `lib/api/bridge_client.dart`
(`abstract class FilesApi`, BridgeClient implements it), `lib/state/gallery_providers.dart` only if the api provider type must widen.
- Models: `DriveFolder`, `DriveFile` (+ `isPhoto/isVideo` by extension, `displayName`), `FolderContents`, `SearchHit`.
- Providers: `folderPathProvider` (stack of {id,name}), `folderContentsProvider(parentId)`, `fileSortProvider`
  (key name|date|size, ascending bool; persisted with shared_preferences if already a dependency, else in-memory and note it),
  `fileSearchProvider(query)` (debounced 300 ms by the screen, not the provider).
- Sorting is pure Dart (`sortFolderContents`) with tests: folders first, case-insensitive name, stable ties.
- Tests: JSON parsing against fixtures in `test/fixtures/`, sort rules, error -> `BridgeException`.

## Task 3: Files screen: browse, breadcrumb, sort (Flutter)
Files: create `lib/ui/files_screen.dart`, `lib/ui/file_row.dart`, `test/files_screen_test.dart`; edit `lib/ui/app_shell.dart` (tab 4 of 5:
Home | Photos | Albums | Files | Settings, lazy), `test/shell_home_test.dart` for the new tab count.
- Glass theme from `theme.dart`; `ListView.builder`; folders first; breadcrumb row (tap a crumb to jump); system back pops a folder first.
- Row: icon by type (folder, photo, video, doc, archive, other), name, "size - date", lock icon if encrypted.
- Sort sheet (name/date/size, asc/desc). Pull to refresh. Empty and error states like Albums, with Retry.
- Photo/video rows: small thumbnail via existing `thumbnailFetcherProvider` for visible rows only; tap opens the existing viewer
  for that item when it is a gallery item, otherwise falls through to the details sheet (Task 5).
- Tests: root list, enter folder, breadcrumb jump, back pops, sort change reorders, empty, error+Retry.

## Task 4: Search (Flutter)
Files: edit `lib/ui/files_screen.dart`; create `test/files_search_test.dart`.
- Search icon in the header expands a field; 300 ms debounce; min 2 characters; results list reuses `FileRow`; tapping a folder
  hit navigates into it, a file hit opens details. Clear/close returns to the folder view with the stack intact.
- Tests: debounce (fake async), min length, result tap navigation, empty result state.

## Task 5: Bridge generic download (Go) - spike first
Files: create `backend/mobilebridge/download.go`, `download_test.go`; edit `engine.go`.
- Step A (read-only spike, 30 min cap, written to the task report): confirm how to reuse `fileservice.StartResumableDownload`
  with a destination under the app cache dir (no chooser) and how progress is reported (request id). Decide the route shape.
- Step B: `POST /v1/files/download {msg_id}` -> `{id}`; `GET /v1/files/download/{id}` -> `{state: running|done|failed|cancelled, bytes, total, path, error}`;
  `POST /v1/files/download/{id}/cancel`. One download at a time (409 if busy). Destination is a fresh file under `<cacheDir>/downloads/`
  with a sanitised name (no path separators, no `..`); old files pruned on start and by "Clear cache". Encrypted files: if the engine
  needs the vault password, return `{state: failed, error: "needs_password"}` instead of prompting.
- Tests: fake downloader: success, progress, cancel, busy, bad id, name sanitising, encrypted needs_password.
- If Step A shows this is not feasible without large engine changes: STOP, report, do not improvise.

## Task 6: Details sheet + download + open (Flutter)
Files: create `lib/ui/file_details_sheet.dart`, `lib/state/download_controller.dart`, tests; edit `pubspec.yaml` (one of `open_filex` or
`share_plus`; pick `open_filex` for "Open with", add Android `FileProvider` only if the plugin needs it), `android/app/src/main/AndroidManifest.xml`.
- Sheet: name, size, uploaded date, encrypted, Download button; > 100 MB asks to confirm. Progress bar, Cancel, then "Open" opens the
  file from the app cache with the Android chooser. Errors shown inline; `needs_password` shows "Encrypted - not supported yet".
- Tests: fake FilesApi: progress updates, cancel, failure, needs_password, big-file confirm.

## Task 7: Live check, docs, changelog
- Run the desktop bridge binary on the VPS with recorded fixtures only; curl `folder`, `search`, `storage`; no real tokens in output.
- Update `flutter_app/README` (Files tab, read-only note) and write `flutter_app/changelogs/8.md`.
- Full gates; `flutter analyze` clean; all tests pass.

## Review and release (Cody)
- Per task: read `git diff`, run gates, code-review skill (SHIP/BLOCK). After Task 7: whole-range review, then ask Shadman to push.
- Push needs his ok; release 8 via workflow with `version=8`; GitHub Actions run must be green on the exact commit.
