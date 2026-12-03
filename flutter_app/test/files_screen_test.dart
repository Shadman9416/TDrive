import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/files.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/state/files_providers.dart';
import 'package:tdrive_flutter/state/gallery_providers.dart';
import 'package:tdrive_flutter/ui/file_row.dart';
import 'package:tdrive_flutter/ui/files_screen.dart';
import 'package:tdrive_flutter/ui/theme.dart';

class FakeFilesApi implements FilesApi {
  final Map<String, DriveContents> tree;
  bool failNext = false;

  FakeFilesApi(this.tree);

  @override
  Future<DriveContents> folderContents(String parentId) async {
    if (failNext) {
      failNext = false;
      throw const BridgeException('unavailable', 'Could not load folder');
    }
    return tree[parentId] ?? const DriveContents();
  }

  @override
  Future<int> storageUsed() async => 0;
}

DriveFile _file({
  required int msgId,
  required String name,
  int size = 1024,
  String parentId = '',
  bool encrypted = false,
  int plaintextSize = 0,
}) => DriveFile(
  msgId: msgId,
  name: name,
  size: size,
  parentId: parentId,
  uploadTime: DateTime.utc(2026, 12, 3),
  encrypted: encrypted,
  plaintextSize: plaintextSize,
  revision: 1,
);

Widget _host(FakeFilesApi api, {void Function(DriveFile)? onFileTap}) =>
    ProviderScope(
      overrides: [
        filesApiProvider.overrideWithValue(api),
        imageSessionProvider.overrideWith(
          (ref) async =>
              const ImageSession(baseUrl: 'http://x', token: 't', channelId: 1),
        ),
        thumbnailBuilderProvider.overrideWithValue(
          (context, url, {required isVideo}) => const SizedBox(),
        ),
      ],
      child: MaterialApp(
        theme: buildTheme(),
        home: FilesScreen(onFileTap: onFileTap),
      ),
    );

void main() {
  group('file_row helpers', () {
    test('formatBytes formats B, KB, MB, GB', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(512), '512 B');
      expect(formatBytes(1024), '1.0 KB');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(1024 * 1024 * 2), '2.0 MB');
      expect(formatBytes(1024 * 1024 * 1024 * 3), '3.0 GB');
    });

    test('formatDate formats as day short-month year', () {
      expect(formatDate(DateTime.utc(2026, 12, 3)), '3 Dec 2026');
      expect(formatDate(DateTime.utc(2025, 1, 15)), '15 Jan 2025');
    });

    test('fileIconFor maps known extensions and falls back', () {
      expect(fileIconFor('pdf'), Icons.picture_as_pdf_rounded);
      expect(fileIconFor('DOCX'), Icons.description_rounded);
      expect(fileIconFor('md'), Icons.description_rounded);
      expect(fileIconFor('zip'), Icons.folder_zip_rounded);
      expect(fileIconFor('mp3'), Icons.audiotrack_rounded);
      expect(fileIconFor('csv'), Icons.table_chart_rounded);
      expect(fileIconFor('apk'), Icons.android_rounded);
      expect(fileIconFor('unknown'), Icons.insert_drive_file_rounded);
    });
  });

  group('FilesScreen', () {
    testWidgets('root list shows folders before files', (t) async {
      final api = FakeFilesApi({
        '': DriveContents(
          folders: const [DriveFolder(id: 'f1', name: 'Work')],
          files: [
            _file(msgId: 1, name: 'notes.txt', size: 1536),
            _file(
              msgId: 2,
              name: 'secret.pdf',
              size: 2048,
              encrypted: true,
              plaintextSize: 1024,
            ),
          ],
        ),
      });

      await t.pumpWidget(_host(api));
      await t.pumpAndSettle();

      expect(find.text('Work'), findsOneWidget);
      expect(find.text('notes.txt'), findsOneWidget);
      expect(find.text('1.5 KB · 3 Dec 2026'), findsOneWidget);
      expect(find.text('secret.pdf'), findsOneWidget);
      expect(find.byIcon(Icons.lock_rounded), findsOneWidget);

      final folderTop = t.getTopLeft(find.text('Work')).dy;
      final fileTop = t.getTopLeft(find.text('notes.txt')).dy;
      expect(folderTop, lessThan(fileTop));
    });

    testWidgets(
      'tapping folder shows children and breadcrumb; All files returns to root',
      (t) async {
        final api = FakeFilesApi({
          '': const DriveContents(
            folders: [DriveFolder(id: 'f1', name: 'Docs')],
          ),
          'f1': DriveContents(
            folders: const [
              DriveFolder(id: 'f2', name: '2026', parentId: 'f1'),
            ],
            files: [_file(msgId: 10, name: 'tax.pdf', parentId: 'f1')],
          ),
        });

        await t.pumpWidget(_host(api));
        await t.pumpAndSettle();

        await t.tap(find.text('Docs'));
        await t.pumpAndSettle();

        expect(find.text('All files'), findsOneWidget);
        expect(find.text('Docs'), findsOneWidget);
        expect(find.text('2026'), findsOneWidget);
        expect(find.text('tax.pdf'), findsOneWidget);

        await t.tap(find.text('All files'));
        await t.pumpAndSettle();

        expect(find.text('tax.pdf'), findsNothing);
        expect(find.text('Docs'), findsOneWidget);
      },
    );

    testWidgets('system back pops a folder before leaving', (t) async {
      final api = FakeFilesApi({
        '': const DriveContents(
          folders: [DriveFolder(id: 'f1', name: 'Docs')],
        ),
        'f1': DriveContents(files: [_file(msgId: 10, name: 'inside.txt')]),
      });

      await t.pumpWidget(_host(api));
      await t.pumpAndSettle();

      await t.tap(find.text('Docs'));
      await t.pumpAndSettle();
      expect(find.text('inside.txt'), findsOneWidget);

      await t.binding.handlePopRoute();
      await t.pumpAndSettle();

      expect(find.text('inside.txt'), findsNothing);
      expect(find.text('Docs'), findsOneWidget);
    });

    testWidgets('changing sort to Size descending reorders files', (t) async {
      final api = FakeFilesApi({
        '': DriveContents(
          files: [
            _file(msgId: 1, name: 'alpha.txt', size: 100),
            _file(msgId: 2, name: 'zebra.bin', size: 5000),
          ],
        ),
      });

      await t.pumpWidget(_host(api));
      await t.pumpAndSettle();

      expect(
        t.getTopLeft(find.text('alpha.txt')).dy,
        lessThan(t.getTopLeft(find.text('zebra.bin')).dy),
      );

      await t.tap(find.byTooltip('Sort'));
      await t.pumpAndSettle();

      await t.tap(find.text('Descending'));
      await t.pumpAndSettle();
      await t.tap(find.text('Size'));
      await t.pumpAndSettle();

      expect(
        t.getTopLeft(find.text('zebra.bin')).dy,
        lessThan(t.getTopLeft(find.text('alpha.txt')).dy),
      );
    });

    testWidgets('empty folder shows empty message', (t) async {
      final api = FakeFilesApi({'': const DriveContents()});

      await t.pumpWidget(_host(api));
      await t.pumpAndSettle();

      expect(find.text('This folder is empty'), findsOneWidget);
    });

    testWidgets('error shows Retry and second tap loads', (t) async {
      final api = FakeFilesApi({
        '': DriveContents(files: [_file(msgId: 1, name: 'ok.txt')]),
      })..failNext = true;

      await t.pumpWidget(_host(api));
      await t.pumpAndSettle();

      expect(find.text('Could not load folder'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();

      expect(find.text('ok.txt'), findsOneWidget);
    });

    testWidgets('file tap calls onFileTap with that file', (t) async {
      final target = _file(msgId: 42, name: 'report.pdf', size: 2048);
      DriveFile? tapped;
      final api = FakeFilesApi({
        '': DriveContents(files: [target]),
      });

      await t.pumpWidget(_host(api, onFileTap: (f) => tapped = f));
      await t.pumpAndSettle();

      await t.tap(find.text('report.pdf'));
      await t.pumpAndSettle();

      expect(tapped, isNotNull);
      expect(tapped!.msgId, 42);
      expect(tapped!.name, 'report.pdf');
    });
  });
}
