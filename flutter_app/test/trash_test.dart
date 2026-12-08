import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/downloads.dart';
import 'package:tdrive_flutter/models/files.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/models/trash.dart';
import 'package:tdrive_flutter/state/download_controller.dart';
import 'package:tdrive_flutter/state/files_providers.dart';
import 'package:tdrive_flutter/state/gallery_providers.dart';
import 'package:tdrive_flutter/state/trash_providers.dart';
import 'package:tdrive_flutter/ui/file_details_sheet.dart';
import 'package:tdrive_flutter/ui/files_screen.dart';
import 'package:tdrive_flutter/ui/trash_screen.dart';

class _FakeTrashApi implements TrashApi {
  List<TrashEntry> items;
  final List<({List<int> fileIds, List<String> folderIds})> moves = [];
  final List<String> restored = [];
  final List<String> purged = [];
  int emptyCalls = 0;

  _FakeTrashApi([List<TrashEntry>? initial]) : items = initial ?? [];

  @override
  Future<List<TrashEntry>> listTrash() async => List.of(items);

  @override
  Future<int> moveToTrash({
    List<int> fileIds = const [],
    List<String> folderIds = const [],
  }) async {
    moves.add((fileIds: fileIds, folderIds: folderIds));
    return fileIds.length + folderIds.length;
  }

  @override
  Future<void> restoreFromTrash(String objectId) async {
    restored.add(objectId);
    items.removeWhere((e) => e.objectId == objectId);
  }

  @override
  Future<void> purgeFromTrash(String objectId) async {
    purged.add(objectId);
    items.removeWhere((e) => e.objectId == objectId);
  }

  @override
  Future<int> emptyTrash() async {
    emptyCalls++;
    final count = items.length;
    items.clear();
    return count;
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

class _FakeDownloadsApi implements DownloadsApi {
  @override
  Future<String> startDownload(int msgId) async => 'dl-1';

  @override
  Future<DownloadStatus> downloadStatus(String id) async =>
      const DownloadStatus(state: DownloadState.running, bytes: 0, total: 100);

  @override
  Future<void> cancelDownload(String id) async {}
}

void main() {
  test('TrashEntry parses JSON and computes remaining days', () {
    final now = DateTime.utc(2026, 12, 8);
    final entry = TrashEntry.fromJson({
      'object_id': 'f:42',
      'kind': 'file',
      'name': 'report.pdf',
      'parent_path': 'Work',
      'size': 2048,
      'deleted_at': now.millisecondsSinceEpoch ~/ 1000,
      'purge_after':
          now.add(const Duration(days: 15)).millisecondsSinceEpoch ~/ 1000,
      'revision': 2,
      'encrypted': false,
    });
    expect(entry.objectId, 'f:42');
    expect(entry.isFolder, isFalse);
    expect(entry.parentPath, 'Work');
    expect(entry.daysRemaining(now), 15);
  });

  testWidgets('TrashScreen supports restore, permanent delete, and empty Trash', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 12, 8);
    final api = _FakeTrashApi([
      TrashEntry(
        objectId: 'f:1',
        kind: 'file',
        name: 'draft.txt',
        parentPath: 'Work',
        size: 512,
        deletedAt: now,
        purgeAfter: now.add(const Duration(days: 20)),
      ),
      TrashEntry(
        objectId: 'd:2',
        kind: 'folder',
        name: 'Archive',
        deletedAt: now,
        purgeAfter: now.add(const Duration(days: 25)),
      ),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [trashApiProvider.overrideWithValue(api)],
        child: const MaterialApp(home: TrashScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('draft.txt'), findsOneWidget);
    expect(find.text('Archive'), findsOneWidget);

    // Restore draft.txt via bottom sheet
    await tester.tap(find.text('draft.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(api.restored, ['f:1']);

    // Empty Trash with confirmation
    await tester.tap(find.text('Empty Trash'));
    await tester.pumpAndSettle();
    expect(find.text('Empty Trash?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Empty Trash'));
    await tester.pumpAndSettle();
    expect(api.emptyCalls, 1);
    expect(find.text('Trash is empty'), findsOneWidget);
  });

  testWidgets('FileDetailsSheet moves a single file to Trash', (tester) async {
    final trashApi = _FakeTrashApi();
    final file = DriveFile(
      msgId: 77,
      name: 'invoice.pdf',
      size: 1024,
      uploadTime: DateTime.utc(2026, 12, 1),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          trashApiProvider.overrideWithValue(trashApi),
          downloadsApiProvider.overrideWithValue(_FakeDownloadsApi()),
        ],
        child: MaterialApp(
          home: Scaffold(body: FileDetailsSheet(file: file)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Move to Trash'));
    await tester.pumpAndSettle();

    expect(trashApi.moves.length, 1);
    expect(trashApi.moves.first.fileIds, [77]);
  });

  testWidgets('FilesScreen long-press multi-select moves files and folders to Trash', (
    tester,
  ) async {
    final trashApi = _FakeTrashApi();
    final filesApi = _FakeFilesApi(
      DriveContents(
        folders: const [DriveFolder(id: 'd:work', name: 'Work')],
        files: [
          DriveFile(
            msgId: 10,
            name: 'notes.pdf',
            size: 2048,
            uploadTime: DateTime.utc(2026, 12, 5),
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          filesApiProvider.overrideWithValue(filesApi),
          trashApiProvider.overrideWithValue(trashApi),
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

    // Long-press folder to enter selection mode, then tap file to add it
    await tester.longPress(find.text('Work'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    await tester.tap(find.text('notes.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.byTooltip('Move to Trash'));
    await tester.pumpAndSettle();

    expect(trashApi.moves.length, 1);
    expect(trashApi.moves.first.folderIds, ['d:work']);
    expect(trashApi.moves.first.fileIds, [10]);
  });
}
