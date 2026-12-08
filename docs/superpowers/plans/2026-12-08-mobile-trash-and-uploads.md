# Implementation Plan: Mobile Trash, Multi-Select Delete, and File/Folder Uploads

**Spec:** `docs/superpowers/specs/2026-12-08-mobile-trash-and-uploads-design.md`

## Phase 0: Interactive UI Mockup & Approval
1. Build an interactive HTML mockup matching TDrive Flutter's dark theme covering:
   - Files tab (clean rows, long-press multi-select bar, `+` upload sheet for Files & Folder, pre-upload folder scan summary, and compact upload progress banner).
   - File details sheet with **Move to Trash**.
   - Trash screen with retention info, **Restore**, **Delete permanently**, and **Empty Trash** dialogs.
2. Get user approval on the mockup before touching `flutter_app/lib/`.

## Phase 1: Delete, Multi-Select & Trash (No New Dependencies)
1. **Go mobile bridge (`backend/mobilebridge`):**
   - Add Trash/delete endpoints backed by `FileService` and `FolderService` (single-op folder trash, file trash, local Trash list, channel-scoped restore, single purge, stop-on-first-error Empty Trash).
   - Add Go unit tests covering success, empty trash, partial failure, and drive-switch guards.
2. **Flutter app (`flutter_app`):**
   - Add `TrashApi` methods and models in `bridge_client.dart` and `models/`.
   - Add **Move to Trash** to `FileDetailsSheet`.
   - Add long-press multi-select mode to `FilesScreen` and `PhotosScreen`.
   - Add `TrashScreen` accessible from the Files app bar (Restore, Delete permanently, Empty Trash with confirmations).
   - Refresh folder contents and gallery timeline after trash/restore actions.
   - Add Flutter widget/unit tests.
3. Run `run_gate(project="tdrive")` and report results + on-phone checklist.

## Phase 2: File & Folder Uploads (Requires `file_picker` Dependency)
1. **User prerequisite:** User adds `file_picker` (and optionally `wakelock_plus` for keep-awake) to `flutter_app/pubspec.yaml`.
2. **Go mobile bridge (`backend/mobilebridge`):**
   - Add `UploadManager` and `/v1/uploads/*` routes (`plan`, `files`, `folder`, status polling, cancel) reusing `FileService` `UploadWithFailures`, `PlanImport`, and `RunImport` pipelines.
   - Add Go unit tests for planning, upload lifecycle, and cancellation.
3. **Flutter app (`flutter_app`):**
   - Add `UploadsApi` and upload controller with status polling, keep-awake, and cancellation.
   - Add `+` upload button in `FilesScreen` opening the **Upload files** / **Upload folder** sheet and pre-upload folder scan summary (with duplicate policy).
   - Add compact upload progress banner + summary sheet, refreshing the folder/gallery on completion.
   - Add Flutter widget/unit tests.
4. Run `run_gate(project="tdrive")` and report results + on-phone checklist.
