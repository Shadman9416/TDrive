import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/downloads.dart';
import 'package:tdrive_flutter/models/files.dart';
import 'package:tdrive_flutter/state/download_controller.dart';
import 'package:tdrive_flutter/ui/file_details_sheet.dart';
import 'package:tdrive_flutter/ui/theme.dart';

class _FakeDownloadsApi implements DownloadsApi {
  final List<DownloadStatus> statuses;
  Object? startError;
  int startCalls = 0;
  final List<String> cancelledIds = [];

  _FakeDownloadsApi([List<DownloadStatus>? statuses])
    : statuses = List.of(statuses ?? const []);

  @override
  Future<String> startDownload(int msgId) async {
    startCalls++;
    if (startError != null) {
      throw startError!;
    }
    return 'dl-1';
  }

  @override
  Future<DownloadStatus> downloadStatus(String id) async {
    if (statuses.isEmpty) {
      return const DownloadStatus(state: DownloadState.running);
    }
    if (statuses.length == 1) {
      return statuses.first;
    }
    return statuses.removeAt(0);
  }

  @override
  Future<void> cancelDownload(String id) async {
    cancelledIds.add(id);
  }
}

DriveFile _file({
  int msgId = 42,
  String name = 'report.pdf',
  int size = 2048,
  bool encrypted = false,
  int plaintextSize = 0,
}) => DriveFile(
  msgId: msgId,
  name: name,
  size: size,
  uploadTime: DateTime.utc(2026, 12, 3),
  encrypted: encrypted,
  plaintextSize: plaintextSize,
);

Widget _host(
  DriveFile file, {
  required _FakeDownloadsApi api,
  Future<OpenResultLite> Function(String path)? openFile,
}) => ProviderScope(
  overrides: [
    downloadsApiProvider.overrideWithValue(api),
    downloadPollIntervalProvider.overrideWithValue(
      const Duration(milliseconds: 10),
    ),
    if (openFile != null) openFileProvider.overrideWithValue(openFile),
  ],
  child: MaterialApp(
    theme: buildTheme(),
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () => showFileDetailsSheet(context, file),
            child: const Text('Show details'),
          ),
        ),
      ),
    ),
  ),
);

Future<void> _openSheet(WidgetTester t) async {
  await t.tap(find.text('Show details'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('displays file metadata rows', (t) async {
    final api = _FakeDownloadsApi();
    await t.pumpWidget(
      _host(
        _file(
          name: 'secret.pdf',
          size: 4096,
          encrypted: true,
          plaintextSize: 2048,
        ),
        api: api,
      ),
    );
    await _openSheet(t);

    expect(find.text('secret.pdf'), findsOneWidget);
    expect(find.text('Size'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);
    expect(find.text('Uploaded'), findsOneWidget);
    expect(find.text('3 Dec 2026'), findsOneWidget);
    expect(find.text('Type'), findsOneWidget);
    expect(find.text('PDF'), findsOneWidget);
    expect(find.text('Encrypted'), findsOneWidget);
    expect(find.text('Yes'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
  });

  testWidgets('a new sheet never shows another file\'s download', (t) async {
    final api = _FakeDownloadsApi(); // downloads stay running
    final a = _file(msgId: 1, name: 'a.pdf');
    final b = _file(msgId: 2, name: 'b.pdf');
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          downloadsApiProvider.overrideWithValue(api),
          downloadPollIntervalProvider.overrideWithValue(
            const Duration(milliseconds: 10),
          ),
        ],
        child: MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => showFileDetailsSheet(context, a),
                    child: const Text('Open A'),
                  ),
                  ElevatedButton(
                    onPressed: () => showFileDetailsSheet(context, b),
                    child: const Text('Open B'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open A'));
    await t.pumpAndSettle();
    await t.tap(find.text('Download'));
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Download'), findsNothing); // A is downloading

    await t.tapAt(const Offset(10, 10)); // dismiss A's sheet
    await t.pumpAndSettle();
    await t.tap(find.text('Open B'));
    await t.pumpAndSettle();

    expect(find.text('b.pdf'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget); // B starts clean
  });

  testWidgets('download shows progress then Open button and calls openFile', (
    t,
  ) async {
    final api = _FakeDownloadsApi([
      const DownloadStatus(
        state: DownloadState.running,
        bytes: 512,
        total: 2048,
      ),
      const DownloadStatus(
        state: DownloadState.done,
        bytes: 2048,
        total: 2048,
        path: '/tmp/cache/report.pdf',
      ),
    ]);
    String? openedPath;

    await t.pumpWidget(
      _host(
        _file(size: 2048),
        api: api,
        openFile: (path) async {
          openedPath = path;
          return (opened: true, message: '');
        },
      ),
    );
    await _openSheet(t);

    await t.tap(find.text('Download'));
    await t.pump();

    await t.pump(const Duration(milliseconds: 10));
    expect(find.text('512 B of 2.0 KB'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    await t.pump(const Duration(milliseconds: 10));
    await t.pump();

    expect(find.text('Open'), findsOneWidget);
    expect(
      find.text(
        'Saved in app cache. It is removed automatically after 24 hours.',
      ),
      findsOneWidget,
    );

    await t.tap(find.text('Open'));
    await t.pump();
    expect(openedPath, '/tmp/cache/report.pdf');
  });

  testWidgets(
    'large file >= 100 MB shows confirmation dialog and Cancel aborts',
    (t) async {
      final api = _FakeDownloadsApi();
      await t.pumpWidget(_host(_file(size: 100 * 1024 * 1024), api: api));
      await _openSheet(t);

      await t.tap(find.text('Download'));
      await t.pumpAndSettle();

      expect(find.text('Download 100.0 MB?'), findsOneWidget);

      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();

      expect(api.startCalls, 0);
      expect(find.text('Download'), findsOneWidget);
    },
  );

  testWidgets('failed download shows error and Try again button', (t) async {
    final api = _FakeDownloadsApi([
      const DownloadStatus(
        state: DownloadState.failed,
        error: 'Network timeout',
      ),
    ]);

    await t.pumpWidget(_host(_file(), api: api));
    await _openSheet(t);

    await t.tap(find.text('Download'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 10));
    await t.pump();

    expect(find.text('Network timeout'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('open failure shows inline message in danger color', (t) async {
    final api = _FakeDownloadsApi([
      const DownloadStatus(
        state: DownloadState.done,
        bytes: 2048,
        total: 2048,
        path: '/tmp/cache/report.pdf',
      ),
    ]);

    await t.pumpWidget(
      _host(
        _file(),
        api: api,
        openFile: (_) async =>
            (opened: false, message: 'No app can open this file'),
      ),
    );
    await _openSheet(t);

    await t.tap(find.text('Download'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 10));
    await t.pump();

    await t.tap(find.text('Open'));
    await t.pump();

    final errorFinder = find.text('No app can open this file');
    expect(errorFinder, findsOneWidget);
    final textWidget = t.widget<Text>(errorFinder);
    expect(textWidget.style?.color, AppColors.danger);
  });

  testWidgets('dismissing sheet while running cancels download', (t) async {
    final api = _FakeDownloadsApi([
      const DownloadStatus(
        state: DownloadState.running,
        bytes: 128,
        total: 2048,
      ),
    ]);

    await t.pumpWidget(_host(_file(), api: api));
    await _openSheet(t);

    await t.tap(find.text('Download'));
    await t.pump();

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();

    expect(api.cancelledIds, ['dl-1']);
  });
}
