# Flutter P5: file manager (step 1, read-only) - design

Status: DRAFT, awaiting Shadman's approval. Every "call" below is Cody's (Shadman delegated technical choices).

## Intent
The original app has a drive file manager (folders, files, sort, search). The Flutter app has only the gallery.
Add the same file manager, in stages. This is step 1: look around the drive and get files out of it.
Nothing in step 1 changes the drive, so a bug cannot lose or damage his files.

## Scope (step 1)
- Browse: folders and files of the active drive, one folder at a time, with a breadcrumb path and back.
- Sort: name, date, size, ascending/descending (remembered on the phone).
- Search: by name across the whole drive (engine `Search`).
- File details: name, size, upload date, encrypted flag.
- Get a file: download to the phone and hand it to Android (open with / share / save). Progress and cancel.
- Open photos and videos found in Files in the existing viewer (reuse, no new viewer).

## Not in step 1 (each its own plan later)
- Upload, new folder, rename, move, delete, trash, share-out links, encryption password / vault, photo backup.
- Encrypted files: listed with a lock icon; download of encrypted files only if the engine already decrypts
  without a vault password prompt, otherwise shown as "needs password (later step)".

## Placement
New bottom-bar tab "Files": Home | Photos | Albums | Files | Settings. Built lazily like the other tabs.
Same dark glass theme (`theme.dart`). Restyle nothing else.

## Design

### Bridge (Go, `backend/mobilebridge`)
New routes behind the existing token auth, same style as `gallery.go`:
- `GET /v1/files/folder?parent=<id>` -> `{folders:[{id,name,parent_id}], files:[{msg_id,name,size,parent_id,upload_time,encrypted,plaintext_size}]}`
  from `read.Service.FolderContentsContext`. `parent` empty = root.
- `GET /v1/files/search?q=&limit=` -> hits `{type,id,name,parent_id,size}` from `read.Service.Search`.
- `GET /v1/files/storage` -> `{used_bytes}` (optional; Home may show it later).
- File bytes: reuse the loopback range stream used for video (`media.go` Open/token). If `Open` rejects
  non-media files, add a `kind=file` open that streams any file. Read-only; no new write path.
- Engine interface gets a small `FilesReader` (same pattern as `GalleryReader`); fakes in tests.

### Flutter (`flutter_app/lib`)
- `models/files.dart`, `api/bridge_client.dart` (+3 calls), `state/files_providers.dart` (folder stack, sort,
  search query), `ui/files_screen.dart`, `ui/file_row.dart`, `ui/file_details_sheet.dart`.
- Folder navigation is a stack inside the Files tab (back button pops a folder before leaving the tab).
- Lists are lazy (`ListView.builder`), folders first, then files. Empty and error states match the other screens.
- Photo/video rows show a small cached thumbnail via the existing `thumbnailFetcher`; other types show a type icon.
  Thumbnails are fetched only for visible rows and obey the existing 429 pacing.
- Download: stream to the app cache dir with progress, then Android share/open sheet. Plugins: `path_provider`
  (already likely present), `open_filex` or `share_plus` (one of them; pick at implementation). Cancel stops the stream.

### Data / rate limits
- Folder listing and search read the local projection (SQLite), not Telegram, so they cost no Telegram calls.
- Only thumbnails and file bytes touch Telegram; both go through the existing limiter.

## Risks
- Android scoped storage: saving to the public Downloads folder needs MediaStore; step 1 uses cache + share sheet to avoid permissions.
- Large files over mobile data: show size and confirm above 100 MB.
- The media stream route may assume media types; may need a small generic-file variant.
- Encrypted files (see above).

## Gates
- Go: `go test ./backend/mobilebridge/...` with fake FilesReader; `go vet`.
- Flutter: `flutter analyze`, `flutter test` (fake API: nested folders, sort, search, empty, error, download progress/cancel).
- Live check on the VPS desktop bridge binary with curl against the new routes (recorded fixtures only, no real tokens in logs).
- Mobile: GitHub Actions run green on the exact commit before SHIP. Release with changelog `changelogs/8.md`.

## Plan shape (to be written after approval)
1. Bridge routes + tests. 2. Dart models/client/providers + tests. 3. Files screen (browse, sort, breadcrumb). 4. Search.
5. Details + download + open. 6. Tab wiring, polish, live check, changelog.
