import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/files.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/state/files_providers.dart';
import 'package:tdrive_flutter/state/gallery_providers.dart';
import 'package:tdrive_flutter/state/thumbnail_fetcher.dart';
import 'package:tdrive_flutter/ui/file_details_sheet.dart';
import 'package:tdrive_flutter/ui/file_row.dart';
import 'package:tdrive_flutter/ui/files_screen.dart';
import 'package:tdrive_flutter/ui/theme.dart';
import 'package:tdrive_flutter/ui/viewer_screen.dart';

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

class _FakeImageAdapter implements HttpClientAdapter {
  static final _png1x1 = Uint8List.fromList(const [
    0x89,
    0x50,
    0x4e,
    0x47,
    0x0d,
    0x0a,
    0x1a,
    0x0a,
    0x00,
    0x00,
    0x00,
    0x0d,
    0x49,
    0x48,
    0x44,
    0x52,
    0x00,
    0x00,
    0x00,
    0x01,
    0x00,
    0x00,
    0x00,
    0x01,
    0x08,
    0x06,
    0x00,
    0x00,
    0x00,
    0x1f,
    0x15,
    0xc4,
    0x89,
    0x00,
    0x00,
    0x00,
    0x0b,
    0x49,
    0x44,
    0x41,
    0x54,
    0x78,
    0x9c,
    0x63,
    0x60,
    0x00,
    0x02,
    0x00,
    0x00,
    0x05,
    0x00,
    0x01,
    0x7a,
    0x5e,
    0xab,
    0x3f,
    0x00,
    0x00,
    0x00,
    0x00,
    0x49,
    0x45,
    0x4e,
    0x44,
    0xae,
    0x42,
    0x60,
    0x82,
  ]);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromBytes(_png1x1, 200);

  @override
  void close({bool force = false}) {}
}

ThumbnailFetcher _fakeFetcher() {
  final dio = Dio()..httpClientAdapter = _FakeImageAdapter();
  return ThumbnailFetcher(dio, waitScale: 0.01);
}

Widget _host(
  FakeFilesApi api, {
  void Function(DriveFile)? onFileTap,
  ThumbnailFetcher? fetcher,
}) => ProviderScope(
  overrides: [
    filesApiProvider.overrideWithValue(api),
    imageSessionProvider.overrideWith(
      (ref) async =>
          const ImageSession(baseUrl: 'http://x', token: 't', channelId: 1),
    ),
    thumbnailBuilderProvider.overrideWithValue(
      (context, url, {required isVideo}) => const SizedBox(),
    ),
    if (fetcher != null) thumbnailFetcherProvider.overrideWithValue(fetcher),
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
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('gallery view toggles to a grid and back, and is remembered', (
      t,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final api = FakeFilesApi({
        '': DriveContents(
          folders: const [DriveFolder(id: 'f1', name: 'Work')],
          files: [
            _file(msgId: 1, name: 'notes.txt'),
            _file(msgId: 2, name: 'pic.jpg'),
          ],
        ),
      });
      await t.pumpWidget(_host(api));
      await t.pumpAndSettle();
      expect(find.byType(GridView), findsNothing);

      await t.tap(find.byTooltip('Gallery view'));
      await t.pumpAndSettle();
      expect(find.byType(GridView), findsOneWidget);
      expect(find.text('Work'), findsOneWidget);
      expect(find.text('notes.txt'), findsOneWidget);
      expect(find.text('1.5 KB · 3 Dec 2026'), findsNothing); // no list rows

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('files_view_mode'), 'gallery');

      await t.tap(find.byTooltip('List view'));
      await t.pumpAndSettle();
      expect(find.byType(GridView), findsNothing);
      expect(prefs.getString('files_view_mode'), 'list');
    });

    testWidgets('starts in gallery view when that was saved', (t) async {
      SharedPreferences.setMockInitialValues({'files_view_mode': 'gallery'});
      final api = FakeFilesApi({
        '': DriveContents(files: [_file(msgId: 1, name: 'notes.txt')]),
      });
      await t.pumpWidget(_host(api));
      await t.pumpAndSettle();
      expect(find.byType(GridView), findsOneWidget);
    });

    testWidgets('tapping a grid tile opens the file', (t) async {
      SharedPreferences.setMockInitialValues({'files_view_mode': 'gallery'});
      DriveFile? tapped;
      final api = FakeFilesApi({
        '': DriveContents(files: [_file(msgId: 1, name: 'notes.txt')]),
      });
      await t.pumpWidget(_host(api, onFileTap: (f) => tapped = f));
      await t.pumpAndSettle();
      await t.tap(find.text('notes.txt'));
      expect(tapped?.msgId, 1);
    });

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

    testWidgets('tapping a .jpg opens ViewerScreen without onFileTap', (
      t,
    ) async {
      final fetcher = _fakeFetcher();
      addTearDown(fetcher.dispose);
      final api = FakeFilesApi({
        '': DriveContents(
          files: [
            _file(msgId: 1, name: 'a.jpg'),
            _file(msgId: 2, name: 'b.jpg'),
            _file(msgId: 3, name: 'doc.pdf'),
          ],
        ),
      });

      await t.pumpWidget(_host(api, fetcher: fetcher));
      await t.pumpAndSettle();

      await t.tap(find.text('b.jpg'));
      await t.pumpAndSettle();
      await t.pump(const Duration(milliseconds: 500));

      expect(find.byType(ViewerScreen), findsOneWidget);
      expect(find.textContaining('2 / 2'), findsOneWidget);
    });

    testWidgets('tapping a .pdf opens FileDetailsSheet and not ViewerScreen', (
      t,
    ) async {
      final api = FakeFilesApi({
        '': DriveContents(files: [_file(msgId: 10, name: 'report.pdf')]),
      });

      await t.pumpWidget(_host(api));
      await t.pumpAndSettle();

      await t.tap(find.text('report.pdf'));
      await t.pumpAndSettle();

      expect(find.byType(FileDetailsSheet), findsOneWidget);
      expect(find.byType(ViewerScreen), findsNothing);
    });

    testWidgets('viewer Details button opens FileDetailsSheet', (t) async {
      final fetcher = _fakeFetcher();
      addTearDown(fetcher.dispose);
      final api = FakeFilesApi({
        '': DriveContents(files: [_file(msgId: 7, name: 'holiday.jpg')]),
      });

      await t.pumpWidget(_host(api, fetcher: fetcher));
      await t.pumpAndSettle();

      await t.tap(find.text('holiday.jpg'));
      await t.pumpAndSettle();
      await t.pump(const Duration(milliseconds: 500));

      expect(find.byType(ViewerScreen), findsOneWidget);
      expect(find.byTooltip('Details'), findsOneWidget);

      await t.tap(find.byTooltip('Details'));
      await t.pumpAndSettle();

      expect(find.byType(FileDetailsSheet), findsOneWidget);
      expect(find.text('holiday.jpg'), findsOneWidget);
    });
  });
}
