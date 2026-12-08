import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/files.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/models/trash.dart';
import 'package:tdrive_flutter/models/uploads.dart';
import 'package:tdrive_flutter/state/files_providers.dart';
import 'package:tdrive_flutter/state/gallery_providers.dart';
import 'package:tdrive_flutter/state/trash_providers.dart';
import 'package:tdrive_flutter/state/upload_controller.dart';
import 'package:tdrive_flutter/ui/files_screen.dart';

class _FakeUploadsApi implements UploadsApi {
  UploadPlan nextPlan = const UploadPlan(
    name: 'Work',
    files: 3,
    folders: 1,
    bytes: 4096,
    empty: 1,
  );
  UploadStatus nextStatus = const UploadStatus(
    id: 'up-1',
    kind: 'folder',
    title: 'Uploading "Work"',
    state: UploadState.done,
    total: 3,
    done: 3,
    skipped: 1,
  );

  List<String>? startedFiles;
  String? startedFolder;
  String? startedConflict;
  String? startedParent;
  int cancelCalls = 0;

  @override
  Future<UploadPlan> planFolderUpload(String path, {bool encrypt = false}) async =>
      nextPlan;

  @override
  Future<String> startFilesUpload(
    List<String> paths, {
    String parentId = '',
    bool encrypt = false,
  }) async {
    startedFiles = paths;
    startedParent = parentId;
    return 'up-1';
  }

  @override
  Future<String> startFolderUpload(
    String path, {
    String parentId = '',
    bool encrypt = false,
    String conflict = '',
  }) async {
    startedFolder = path;
    startedParent = parentId;
    startedConflict = conflict;
    return 'up-1';
  }

  @override
  Future<UploadStatus> uploadStatus(String id) async => nextStatus;

  @override
  Future<void> cancelUpload(String id) async {
    cancelCalls++;
  }
}

class _FakePlatform implements MobileUploadPlatform {
  List<String> filesToPick = const ['/tmp/report.pdf'];
  String? folderToPick = '/tmp/Work';
  final List<bool> keepAwakeCalls = [];
  int clearCalls = 0;

  @override
  Future<List<String>> pickFiles() async => filesToPick;

  @override
  Future<String?> pickFolder() async => folderToPick;

  @override
  Future<void> clearTempFiles() async {
    clearCalls++;
  }

  @override
  Future<void> setKeepAwake(bool enabled) async {
    keepAwakeCalls.add(enabled);
  }
}

class _FakeFilesApi implements FilesApi {
  final DriveContents contents;
  _FakeFilesApi(this.contents);

  @override
  Future<DriveContents> folderContents(String parentId) async => contents;

  @override
  Future<int> storageUsed() async => 0;
}

class _FakeTrashApi implements TrashApi {
  @override
  Future<List<TrashEntry>> listTrash() async => const [];

  @override
  Future<int> moveToTrash({
    List<int> fileIds = const [],
    List<String> folderIds = const [],
  }) async => 0;

  @override
  Future<void> restoreFromTrash(String objectId) async {}

  @override
  Future<void> purgeFromTrash(String objectId) async {}

  @override
  Future<int> emptyTrash() async => 0;
}

void main() {
  test('UploadPlan and UploadStatus parse JSON cleanly', () {
    final plan = UploadPlan.fromJson({
      'name': 'Photos',
      'files': 4,
      'folders': 2,
      'bytes': 8192,
      'empty': 1,
      'oversize': 0,
      'ignored': 0,
      'limit_exceeded': false,
      'error_count': 0,
      'errors': [],
    });
    expect(plan.name, 'Photos');
    expect(plan.files, 4);
    expect(plan.skippedCount, 1);

    final status = UploadStatus.fromJson({
      'id': 'u1',
      'kind': 'files',
      'title': 'Uploading 2 files',
      'state': 'running',
      'total': 4,
      'done': 2,
      'skipped': 0,
      'failed': 0,
      'current_name': 'a.pdf',
      'error': '',
    });
    expect(status.state, UploadState.running);
    expect(status.fraction, 0.5);
  });

  testWidgets('FilesScreen + button scans and uploads a colliding folder with conflict policy', (
    tester,
  ) async {
    final uploadsApi = _FakeUploadsApi();
    final platform = _FakePlatform();
    final filesApi = _FakeFilesApi(
      const DriveContents(folders: [DriveFolder(id: 'd:work', name: 'Work')]),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          filesApiProvider.overrideWithValue(filesApi),
          trashApiProvider.overrideWithValue(_FakeTrashApi()),
          uploadsApiProvider.overrideWithValue(uploadsApi),
          mobileUploadPlatformProvider.overrideWithValue(platform),
          imageSessionProvider.overrideWith(
            (ref) async => const ImageSession(
              baseUrl: 'http://127.0.0.1:1',
              token: 't',
              channelId: 1,
            ),
          ),
        ],
        child: const MaterialApp(home: FilesScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Tap + upload FAB
    await tester.tap(find.byTooltip('Upload'));
    await tester.pumpAndSettle();
    expect(find.text('Upload files'), findsOneWidget);
    expect(find.text('Upload folder'), findsOneWidget);

    // Choose Upload folder -> shows scan summary with empty notice + duplicate policy
    await tester.tap(find.text('Upload folder'));
    await tester.pumpAndSettle();
    expect(find.text('Ready to upload "Work"'), findsOneWidget);
    expect(find.textContaining('1 empty file'), findsOneWidget);
    expect(find.text('Keep both'), findsOneWidget);

    await tester.tap(find.text('Keep both'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start upload'));
    await tester.pumpAndSettle();

    expect(uploadsApi.startedFolder, '/tmp/Work');
    expect(uploadsApi.startedConflict, 'keep-both');
    expect(platform.keepAwakeCalls, contains(true));
    expect(platform.keepAwakeCalls, contains(false));
    expect(find.text('Upload complete'), findsOneWidget);
  });
}
