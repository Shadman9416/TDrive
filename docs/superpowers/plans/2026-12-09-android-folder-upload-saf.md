# Implementation Plan: Android Folder Upload via SAF

**Spec:** `docs/superpowers/specs/2026-12-09-android-folder-upload-saf-design.md`
**Branch:** `custom/flutter-gallery`

## Steps

1. **Android SAF Bridge (`flutter_app/android/app/src/main/kotlin/com/jeetraj/tdrive_flutter/MainActivity.kt`)**
   - Add `MethodChannel("com.jeetraj.tdrive/folder_saf")` with `pickFolder`, `scanFolder`, `stageFolder`, `cancelStaging`, and `clearStagedFolders` using built-in `DocumentsContract` and `ContentResolver` on a background executor.
   - Stream file copies with a 64 KiB buffer, sanitize filenames, check free space before staging, and remove partial staged folders on cancel/error.

2. **Flutter Upload Platform & Controller (`flutter_app/lib/state/upload_controller.dart`, `flutter_app/lib/ui/files_screen.dart`)**
   - Introduce `PickedFolder` (direct path or Android SAF URI + name) and wire `DefaultMobileUploadPlatform` to the SAF channel on Android.
   - Update `FilesScreen` to scan via the platform/bridge cleanly and pass `PickedFolder` into `UploadController.startFolder`.
   - Stage on demand inside `UploadController.startFolder` while showing the active upload banner ("Preparing upload"), support cancelling during staging, and clear staged folders on finish/cancel/error.

3. **Scan Error Feedback (`flutter_app/lib/ui/upload_sheets.dart`)**
   - Display a notice box in the folder scan confirmation sheet whenever `plan.errorCount > 0`.

4. **Tests & Gate (`flutter_app/test/upload_test.dart`)**
   - Add unit/widget tests for Android SAF folder scan/stage flow, staging cancellation, cleanup, and scan-error display in the preview sheet.
   - Run `run_gate(project="tdrive", scope="flutter")` and confirm it passes.
