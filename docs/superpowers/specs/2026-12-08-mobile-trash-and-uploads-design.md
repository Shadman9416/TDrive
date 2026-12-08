# Mobile Trash, Multi-Select Delete, and File/Folder Uploads

**Date:** 2026-12-08
**Branch:** `custom/flutter-gallery`
**Scope:** Go mobile bridge (`backend/mobilebridge`) and Flutter mobile app (`flutter_app`)

## Goals

1. Let users move files and folders to Trash from the Flutter mobile app (single-item and long-press multi-select), view Trash, restore items, and permanently delete or empty Trash.
2. Let users upload any file type and entire folders from the phone via the Files tab into the currently open folder, matching the original TDrive app's safety guarantees.
3. Preserve a clean, minimal dark UI with Material icons and zero permanent per-row action clutter.
4. Stay gentle on Telegram rate limits by reusing the backend's Trash-first lifecycle, single-operation folder trash, bounded upload semaphore, and automatic flood-wait handling.

## Non-Goals

- Background auto-backup of the camera roll.
- Editing `flutter_app/pubspec.yaml` or `android/` directly from the agent (the user will add the file-picker dependency before wiring the phone picker).

## User Experience

### 1. Deleting Items (Trash-First)

- **Single item:** Open any file's details sheet (from Files or from the Photo viewer info button) and tap **Move to Trash**. No trash icons appear on resting list rows or grid tiles.
- **Multi-select:** Long-press a file, folder, or photo in **Files** or **Photos** to enter selection mode.
  - Checkboxes appear only while selecting.
  - The top app bar switches to a selection bar showing the selected count, a close button, and a **Move to Trash** button.
  - Supports selecting files, folders, or a mix of both in Files, and photos/videos in Photos.
- **Single-operation folder delete:** Deleting a folder emits one trash operation on the folder itself (not per file), hiding the subtree without touching Telegram bodies.
- **Safety gates:** Encrypted files/folders require an unlocked vault; shared drives require ownership.

### 2. Trash View

- **Entry point:** A clean Trash icon button in the **Files** tab app bar.
- **Instant local list:** Reads directly from local state without blocking on Telegram. Shows original name, original folder path, size, type icon, and remaining retention countdown.
- **Actions:**
  - Tap an item to open a bottom sheet with **Restore** and **Delete permanently**.
  - **Smart restore:** Restores to the original folder (or root if that folder is gone) and automatically numbers colliding names (e.g. `notes (2).txt`). Guards against drive switches.
  - Top bar action **Empty Trash** (when non-empty), which purges items one by one and stops on the first failure so any remaining items accurately reflect what did not finish.
  - Permanent delete and Empty Trash always require an explicit confirmation dialog explaining that data will be removed from Telegram.

### 3. Uploading Files & Folders

- **Entry point:** A single `+` button in the **Files** tab.
- **Picker sheet:** Tapping `+` opens a clean bottom sheet with two Material-icon options:
  - **Upload files** (any file type, single or multiple selection)
  - **Upload folder** (preserves folder structure under the currently open folder)
- **Pre-upload folder scan:** Before starting a folder upload, the bridge scans the folder without mutating anything and shows a compact confirmation summary: file count, subfolder count, total size, and any empty or oversized files that will be skipped. If a folder with the same name exists, offers **Skip duplicates** or **Keep both**.
- **Progress, keep-awake & control:**
  - Uploads target the folder currently open in the Files tab (or root at "All files").
  - Keeps the phone screen awake while an upload is active so screen-off doesn't interrupt transfers.
  - A compact progress banner in Files shows active upload progress (file count, percentage, current item) and a **Cancel** button.
  - Tapping the banner opens a summary sheet showing completed, skipped, and failed items (distinguishing safe-to-retry failures from uncertain/accepted sends so duplicates are never sent).
  - Refreshes the current folder and Photos timeline automatically on completion.

## Rate-Limit & Data Safety

- **Trash-first delete:** Moving items to Trash emits lightweight trash operations and does not delete Telegram message bodies immediately.
- **Controlled purge:** Permanent deletion and Empty Trash delegate to `FileService.PurgeObject`, deleting only planned body messages in bounded batches.
- **Bounded uploads:** Mobile uploads delegate to `FileService` upload (`UploadWithFailures`) and folder-import (`PlanImport` / `RunImport`) pipelines, sharing the global upload semaphore and waiting out Telegram `FLOOD_WAIT` cooldowns automatically.
- **Mobile staging & cleanup:** Picked files are staged cleanly for the engine and temporary copies are released after completion.
- **Foreground-only:** Mobile uploads run while the app is open; no background daemon promises are made.

## Architecture & Bridge Surface

### Go Mobile Bridge (`backend/mobilebridge`)

1. **Trash & Delete routes** (backed by `FileService` and `FolderService`):
   - `POST /v1/files/trash` — move one or more file `msg_id`s and/or `folder_id`s to Trash.
   - `GET /v1/trash` — list trashed items for the active drive (pure local read).
   - `POST /v1/trash/restore` — restore a trashed `object_id` (channel-scoped).
   - `POST /v1/trash/purge` — permanently delete a trashed `object_id`.
   - `POST /v1/trash/empty` — purge all trashed items for the active drive, stopping on first failure.

2. **Upload manager & routes** (mirroring `DownloadManager`):
   - `POST /v1/uploads/plan` — scan a local folder path (`PlanImport`) and return file/folder counts, total size, skipped counts, and collision info.
   - `POST /v1/uploads/files` — start uploading one or more local file paths into `parent_id`.
   - `POST /v1/uploads/folder` — start importing a local folder path into `parent_id` with chosen conflict policy.
   - `GET /v1/uploads/{id}` — poll upload job state (`running`, `done`, `cancelled`, `failed`), file counts, bytes/progress, and failure summary.
   - `POST /v1/uploads/{id}/cancel` — cancel an active upload job.

### Flutter App (`flutter_app`)

- Extend `BridgeClient` with `TrashApi` and `UploadsApi`.
- Add Riverpod controllers for selection state, Trash list/actions, and active upload polling.
- Update `FilesScreen`, `PhotosScreen`, `FileDetailsSheet`, and add `TrashScreen`, folder-scan confirmation sheet, and upload progress banner/sheet.

## Dependency Prerequisite

- Picking arbitrary files and folders on Android/iOS requires adding `file_picker` (and optionally `wakelock_plus` for keep-awake, or keeping screen awake via existing platform support) to `flutter_app/pubspec.yaml` (read-only for the agent).
- Phase 1 (Trash & Multi-Select Delete) requires **zero** new dependencies.
- Phase 2 (File & Folder Uploads) requires the user to add `file_picker` before Flutter picker integration.

## Verification

- **Automated (server):** Go unit tests for `mobilebridge` trash and upload endpoints; Flutter widget/unit tests for multi-select, Trash screen, folder-scan sheet, and upload progress UI; `run_gate(project="tdrive")`.
- **Not proven on server (must test on phone):** Real Telegram sync after trashing/restoring, actual Telegram message removal on permanent delete/Empty Trash, Android file & folder picker permissions, keep-awake behavior, and real upload speed/flood-wait behavior on a live account.
