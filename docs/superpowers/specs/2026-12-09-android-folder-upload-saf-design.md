# Android Folder Upload via Storage Access Framework (SAF)

**Date:** 2026-12-09
**Branch:** `custom/flutter-gallery`
**Scope:** Flutter mobile app (`flutter_app`) and Android native bridge (`flutter_app/android`)

## Problem

On Android 11+, `FilePicker.getDirectoryPath()` returns a raw filesystem path (e.g. `/storage/emulated/0/.../88060`) without granting direct POSIX read permission. When TDrive passes that path to the Go engine (`POST /v1/uploads/plan`), `os.Stat` / `filepath.WalkDir` fails with permission denied. Because the pre-upload scan sheet does not display `plan.errorCount` / `plan.errors`, the user sees `0 files, 0 subfolders, 0 B` with a disabled **Start upload** button.

## Goals

1. Let Android users pick any folder (internal storage, Downloads, DCIM, or SD card) and upload its full directory tree without requiring `MANAGE_EXTERNAL_STORAGE` or any new `pubspec.yaml` / Gradle dependencies.
2. Keep pre-upload scanning fast and zero-copy so cancelling the preview never copies files.
3. Stage files into app-private cache only after the user taps **Start upload**, hand the staged folder to the existing Go upload pipeline (preserving Telegram rate limiting, conflict policy, and progress polling), and clean up the staged copy on completion, failure, cancellation, or next startup.
4. Surface scan errors clearly in the pre-upload confirmation sheet so unreadable folders never fail silently as `0 files`.

## Non-Goals

- Changing the Go upload engine or adding new Telegram API calls.
- Adding new Flutter or Android dependencies (`pubspec.yaml` and `build.gradle.kts` stay untouched).
- Adding `MANAGE_EXTERNAL_STORAGE` permission.

## Design

### 1. Android Native SAF Bridge (`MainActivity.kt`)

Expose a `MethodChannel("com.jeetraj.tdrive/folder_saf")` using Android's built-in `Intent.ACTION_OPEN_DOCUMENT_TREE`, `DocumentsContract`, and `ContentResolver` (no external libraries):

- **`pickFolder`**: Opens `ACTION_OPEN_DOCUMENT_TREE` and returns `{"uri": "<treeUri>", "name": "<displayName>"}` or `null` if cancelled.
- **`scanFolder(uri)`**: Runs on a background executor. Recursively walks the granted document tree via `DocumentsContract.buildChildDocumentsUriUsingTree`, counting:
  - uploadable files (`size > 0` and within the 2 GiB safety cap, matching backend limits),
  - subfolders,
  - total bytes,
  - empty (`0 B`) files,
  - oversized files,
  - ignored/virtual entries,
  - item limit exceeded (capped at 10,000 items to match backend `maxImportItems`),
  - `errorCount` and up to 20 error descriptions.
  Returns the exact fields needed to construct `UploadPlan`.
- **`stageFolder(uri, name)`**: Runs on a background executor with an `AtomicBoolean` cancel flag.
  - Checks available space in `cacheDir` before copying (returning a clear `insufficient_space` error if free space is too low).
  - Copies non-empty uploadable files and subfolders into `<cacheDir>/tdrive_folder_stage/<runId>/<safeFolderName>/...` using buffered streaming (64 KiB buffer, no whole-file RAM loads).
  - Sanitizes display names to prevent path traversal (`..`, `/`, `\`).
  - Checks the cancel flag between files and during reads; if cancelled or failed, deletes the partial staging directory immediately.
  - Returns the absolute path to the staged `<safeFolderName>` directory.
- **`cancelStaging`**: Sets the cancel flag so an in-progress copy stops promptly.
- **`clearStagedFolders`**: Deletes `<cacheDir>/tdrive_folder_stage` completely.

### 2. Flutter Platform & Upload Controller

- Extend `MobileUploadPlatform` with:
  - `pickFolder()` returning a `PickedFolder` (`path` or Android `uri` + `name`).
  - `scanFolder(PickedFolder)` — on Android SAF URIs, calls `scanFolder` over the channel; on direct paths (non-Android / tests), delegates to `uploadsApi.planFolderUpload(path)`.
  - `stageFolder(PickedFolder)` — on Android SAF URIs, stages to cache and returns the local folder path; on direct paths, returns the path immediately.
  - `cancelFolderStaging()` and `clearTempFiles()` (which also clears staged folders).
- In `UploadController.startFolder(...)`:
  - Accept a `PickedFolder`.
  - Keep the screen awake and show the active upload banner (`Preparing upload · Screen kept awake`) while staging runs, so the user sees immediate feedback and can cancel during staging.
  - Once staged, call the existing `uploadsApi.startFolderUpload(stagedPath, ...)`.
  - Clean up staged folders on upload completion, failure, cancellation, and startup.

### 3. Pre-Upload Preview Sheet (`upload_sheets.dart`)

- When `plan.errorCount > 0`, show a clear amber `_NoticeBox` explaining how many items could not be read (and when `plan.files == 0 && plan.errorCount > 0`, explain that the folder could not be read).

## Verification

- **Automated (server):** Run `run_gate(project="tdrive", scope="flutter")` covering `flutter analyze` and updated/new widget & unit tests in `flutter_app/test/upload_test.dart` (verifying SAF scan/stage flow, cancellation during staging, cleanup, and error notice display).
- **Not proven on server (must test on phone):** Real Android folder picker (`ACTION_OPEN_DOCUMENT_TREE`), reading folders from internal storage/Downloads/SD card, staging copy speed and free-space handling, cancellation mid-stage, and live upload to Telegram.
