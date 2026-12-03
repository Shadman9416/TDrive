import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/models/files.dart';
import 'package:tdrive_flutter/state/files_providers.dart';

DriveFile _file({
  required int msgId,
  required String name,
  int size = 100,
  int uploadSec = 1000,
  bool encrypted = false,
  int plaintextSize = 0,
}) => DriveFile(
  msgId: msgId,
  name: name,
  size: size,
  uploadTime: DateTime.fromMillisecondsSinceEpoch(
    uploadSec * 1000,
    isUtc: true,
  ),
  encrypted: encrypted,
  plaintextSize: plaintextSize,
);

void main() {
  group('sortDriveContents', () {
    test(
      'sorts folders and files case-insensitively without mutating input',
      () {
        final originalFolders = [
          const DriveFolder(id: '2', name: 'b'),
          const DriveFolder(id: '1', name: 'A'),
        ];
        final originalFiles = [
          _file(msgId: 2, name: 'b.txt'),
          _file(msgId: 1, name: 'A.txt'),
        ];
        final input = DriveContents(
          folders: originalFolders,
          files: originalFiles,
        );

        final asc = sortDriveContents(
          input,
          const FileSort(key: FileSortKey.name, ascending: true),
        );
        expect(asc.folders.map((f) => f.name), ['A', 'b']);
        expect(asc.files.map((f) => f.name), ['A.txt', 'b.txt']);

        final desc = sortDriveContents(
          input,
          const FileSort(key: FileSortKey.name, ascending: false),
        );
        expect(desc.folders.map((f) => f.name), ['b', 'A']);
        expect(desc.files.map((f) => f.name), ['b.txt', 'A.txt']);

        // Input lists remain untouched.
        expect(input.folders.map((f) => f.name), ['b', 'A']);
        expect(input.files.map((f) => f.name), ['b.txt', 'A.txt']);
      },
    );

    test(
      'sorts files by displaySize asc and desc with name/msgId tie-break',
      () {
        final f1 = _file(msgId: 10, name: 'b.bin', size: 200);
        final f2 = _file(
          msgId: 20,
          name: 'A.bin',
          size: 500,
          encrypted: true,
          plaintextSize: 200,
        );
        final f3 = _file(msgId: 5, name: 'a.bin', size: 200);
        final f4 = _file(msgId: 30, name: 'big.bin', size: 900);
        final input = DriveContents(files: [f1, f2, f3, f4]);

        final asc = sortDriveContents(
          input,
          const FileSort(key: FileSortKey.size, ascending: true),
        );
        // 200-byte files tie: 'a.bin'(5), 'A.bin'(20) case-insensitive tie -> msgId, then 'b.bin'(10)
        expect(asc.files.map((f) => f.msgId), [5, 20, 10, 30]);

        final desc = sortDriveContents(
          input,
          const FileSort(key: FileSortKey.size, ascending: false),
        );
        // Primary descending by size, ties still broken by name asc then msgId asc.
        expect(desc.files.map((f) => f.msgId), [30, 5, 20, 10]);
      },
    );

    test('sorts files by uploadTime asc and desc with tie-break', () {
      final f1 = _file(msgId: 2, name: 'b.txt', uploadSec: 100);
      final f2 = _file(msgId: 1, name: 'a.txt', uploadSec: 100);
      final f3 = _file(msgId: 3, name: 'new.txt', uploadSec: 300);
      final input = DriveContents(files: [f1, f3, f2]);

      final asc = sortDriveContents(
        input,
        const FileSort(key: FileSortKey.date, ascending: true),
      );
      expect(asc.files.map((f) => f.msgId), [1, 2, 3]);

      final desc = sortDriveContents(
        input,
        const FileSort(key: FileSortKey.date, ascending: false),
      );
      expect(desc.files.map((f) => f.msgId), [3, 1, 2]);
    });
  });

  group('folderPathProvider and currentParentId', () {
    test('push, popTo, pop, reset update state and currentParentId', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(folderPathProvider), isEmpty);
      expect(currentParentId(container.read(folderPathProvider)), '');

      final notifier = container.read(folderPathProvider.notifier);
      notifier.push('f1', 'Docs');
      notifier.push('f2', '2026');
      notifier.push('f3', 'Taxes');

      expect(container.read(folderPathProvider).map((e) => e.id), [
        'f1',
        'f2',
        'f3',
      ]);
      expect(currentParentId(container.read(folderPathProvider)), 'f3');

      notifier.popTo(0);
      expect(container.read(folderPathProvider).map((e) => e.id), ['f1']);
      expect(currentParentId(container.read(folderPathProvider)), 'f1');

      notifier.popTo(-1);
      expect(container.read(folderPathProvider), isEmpty);
      expect(currentParentId(container.read(folderPathProvider)), '');

      notifier.push('f1', 'Docs');
      notifier.push('f2', '2026');
      notifier.pop();
      expect(container.read(folderPathProvider).map((e) => e.id), ['f1']);

      notifier.pop();
      expect(container.read(folderPathProvider), isEmpty);
      // Popping when already empty is a no-op.
      notifier.pop();
      expect(container.read(folderPathProvider), isEmpty);

      notifier.push('f1', 'Docs');
      notifier.reset();
      expect(container.read(folderPathProvider), isEmpty);
    });
  });

  group('fileSortProvider', () {
    test('defaults to name ascending and updates via set()', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        container.read(fileSortProvider),
        const FileSort(key: FileSortKey.name, ascending: true),
      );

      const next = FileSort(key: FileSortKey.size, ascending: false);
      container.read(fileSortProvider.notifier).set(next);
      expect(container.read(fileSortProvider), next);
    });
  });

  group('sortedFolderContentsProvider', () {
    test('sorts once per folder/sort change, not on every read', () async {
      final api = _CountingApi({
        '': DriveContents(
          files: [
            _file(msgId: 2, name: 'b.txt'),
            _file(msgId: 1, name: 'a.txt'),
          ],
        ),
      });
      final container = ProviderContainer(
        overrides: [filesApiProvider.overrideWithValue(api)],
      );
      addTearDown(container.dispose);
      container.listen(sortedFolderContentsProvider(''), (_, _) {});
      await container.read(folderContentsProvider('').future);

      final first = container.read(sortedFolderContentsProvider('')).value!;
      final second = container.read(sortedFolderContentsProvider('')).value!;
      expect(identical(first, second), isTrue); // cached, not re-sorted
      expect(first.files.map((f) => f.name), ['a.txt', 'b.txt']);

      container
          .read(fileSortProvider.notifier)
          .set(const FileSort(key: FileSortKey.name, ascending: false));
      final third = container.read(sortedFolderContentsProvider('')).value!;
      expect(third.files.map((f) => f.name), ['b.txt', 'a.txt']);
    });
  });
}

class _CountingApi implements FilesApi {
  final Map<String, DriveContents> tree;
  _CountingApi(this.tree);
  @override
  Future<DriveContents> folderContents(String parentId) async =>
      tree[parentId] ?? const DriveContents();
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError();
}
