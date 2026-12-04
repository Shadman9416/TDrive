import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/downloads.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/state/download_controller.dart';
import 'package:tdrive_flutter/state/gallery_providers.dart';
import 'package:tdrive_flutter/state/gallery_source.dart';
import 'package:tdrive_flutter/state/thumbnail_fetcher.dart';
import 'package:tdrive_flutter/ui/file_row.dart' show formatBytes;
import 'package:tdrive_flutter/ui/viewer_screen.dart';

GalleryTimeline tl(int total) => GalleryTimeline(
  channelId: 1,
  generation: 'g',
  totalCount: total,
  pageSize: 20,
  buckets: const [],
  anchors: const [],
);

GalleryItem it(int i, {bool video = false}) => GalleryItem(
  name: video ? 'v$i.mp4' : 'p$i.jpg',
  size: 1,
  msgId: 1000 + i,
  parentId: '',
  uploadTime: 0,
  uploaderId: 0,
  contentMsgId: 0,
  contentHash: '',
  revision: 1,
);

const session = ImageSession(
  baseUrl: 'http://x/gallery/t',
  token: 't',
  channelId: 1,
);

/// A [GallerySource] whose page loader can be held open (gate) so [peek]
/// stays null, or served immediately.
GallerySource src(
  int total, {
  String gen = 'g',
  Completer<void>? gate,
  List<int> requestedPages = const [],
}) {
  return GallerySource(
    timeline: tl(total),
    loadPage: (cursor, limit) async {
      if (gate != null) await gate.future;
      final start = cursor == null ? 0 : int.parse(cursor);
      final end = (start + limit).clamp(0, total);
      return GalleryPage(
        generation: gen,
        startIndex: start,
        anchorOffset: 0,
        items: [for (var i = start; i < end; i++) it(i)],
        nextCursor: end < total ? '$end' : '',
      );
    },
  );
}

/// Preloads page 0 so [peek] returns items once the event loop drains.
Future<GallerySource> loaded(int total) async {
  final s = src(total);
  s.request(0);
  return s;
}

typedef Responder = Future<ResponseBody> Function(RequestOptions o, int n);

/// Dio adapter that can block (gate) and counts cancellations. When [gate] is
/// null, requests complete immediately via [respond].
class BlockingAdapter implements HttpClientAdapter {
  final Responder respond;
  final Completer<void>? gate;
  final urls = <String>[];
  int cancelled = 0;
  BlockingAdapter(this.respond, {this.gate});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    urls.add(options.uri.toString());
    final g = gate;
    if (g != null) {
      final done = Completer<void>();
      var wasCancelled = false;
      if (cancelFuture != null) {
        cancelFuture.whenComplete(() {
          wasCancelled = true;
          cancelled++;
          if (!done.isCompleted) done.complete();
        });
      }
      await Future.any([g.future, done.future]);
      if (wasCancelled) {
        throw DioException.requestCancelled(
          requestOptions: options,
          reason: 'cancelled',
        );
      }
    }
    return respond(options, urls.length);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody ok() => ResponseBody.fromBytes(
  Uint8List.fromList(const [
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
  ]),
  200,
);

ResponseBody status(int code) => ResponseBody.fromBytes(Uint8List(0), code);

ThumbnailFetcher mk(BlockingAdapter a) {
  final dio = Dio()..httpClientAdapter = a;
  return ThumbnailFetcher(dio, waitScale: 0.01);
}

Widget host(Widget child, ThumbnailFetcher f, {DownloadsApi? downloads}) =>
    ProviderScope(
      overrides: [
        thumbnailFetcherProvider.overrideWithValue(f),
        if (downloads != null)
          downloadsApiProvider.overrideWithValue(downloads),
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    );

/// Drives the fake clock so dio's timers and microtasks flush, then pumps.
Future<void> settle(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 50));
  await t.pump(const Duration(milliseconds: 50));
  await t.pump();
}

void main() {
  testWidgets("opens at initialIndex and shows 'n / total'", (t) async {
    final s = await loaded(5);
    addTearDown(s.dispose);
    final f = mk(BlockingAdapter((o, n) async => ok()));
    addTearDown(f.dispose);

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 2), f),
    );
    await settle(t);

    expect(find.textContaining('3 / 5'), findsOneWidget);
    // Glass top bar: one label, no file name.
    expect(find.text('p2.jpg'), findsNothing);
    expect(find.textContaining('1 B'), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
  });

  test('formatBytes picks a readable unit', () {
    expect(formatBytes(900), '900 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(86 * 1024 * 1024), '86.0 MB');
    expect(formatBytes(3 * 1024 * 1024 * 1024), '3.0 GB');
  });

  testWidgets('swiping advances the counter', (t) async {
    final s = await loaded(5);
    addTearDown(s.dispose);
    final f = mk(BlockingAdapter((o, n) async => ok()));
    addTearDown(f.dispose);

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
    );
    await settle(t);
    expect(find.textContaining('1 / 5'), findsOneWidget);

    await t.drag(find.byType(PageView), const Offset(-700, 0));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 600));
    await settle(t);

    expect(find.textContaining('2 / 5'), findsOneWidget);
  });

  testWidgets('page whose peek is null shows a spinner and requests it', (
    t,
  ) async {
    final gate = Completer<void>();
    final s = src(5, gate: gate); // page never loads -> peek stays null
    addTearDown(s.dispose);
    final f = mk(BlockingAdapter((o, n) async => ok()));
    addTearDown(f.dispose);

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
    );
    await t.pump();
    await t.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    gate.complete();
    await settle(t);
  });

  testWidgets('a 410 shows Photo changed and Retry', (t) async {
    final s = await loaded(5);
    addTearDown(s.dispose);
    final a = BlockingAdapter((o, n) async => status(410));
    final f = mk(a);
    addTearDown(f.dispose);

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();

    expect(find.text('Photo changed'), findsOneWidget);
    expect(find.widgetWithText(ElevatedButton, 'Retry'), findsOneWidget);
  });

  testWidgets('leaving the screen cancels in-flight fetches', (t) async {
    final s = await loaded(5);
    addTearDown(s.dispose);
    final gate = Completer<void>();
    final a = BlockingAdapter((o, n) async => ok(), gate: gate);
    final f = mk(a);
    addTearDown(f.dispose);

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
    );
    // Let the page's preview fetch reach the adapter and block on the gate.
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();

    // Leave the screen: the viewer (and its pages) are disposed.
    await t.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));

    expect(a.cancelled, greaterThanOrEqualTo(1));
  });

  testWidgets('opening a photo loads the original only, never the thumbnail', (
    t,
  ) async {
    final s = await loaded(3);
    addTearDown(s.dispose);
    final a = BlockingAdapter((o, n) async => ok());
    final f = mk(a);
    addTearDown(f.dispose);

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
    );
    await settle(t);
    await settle(t);

    expect(a.urls.any((u) => u.contains('/1000/original')), isTrue);
    expect(a.urls.any((u) => u.contains('/1000/thumbnail')), isFalse);
    expect(a.urls.any((u) => u.contains('/1000/preview')), isFalse);
    expect(f.cached(session.originalUrl(it(0))), isNull);
    expect(find.byKey(const Key('photo_loading')), findsNothing);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets(
    'a page that loads after the viewer opened replaces its spinner',
    (t) async {
      final gate = Completer<void>();
      final s = src(3, gate: gate); // nothing loaded yet: peek() is null
      addTearDown(s.dispose);
      final a = BlockingAdapter((o, n) async => ok());
      final f = mk(a);
      addTearDown(f.dispose);

      await t.pumpWidget(
        host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
      );
      await settle(t);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      gate.complete();
      await settle(t);
      await settle(t);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    },
  );

  testWidgets('shows only a spinner, no image, while the original loads', (
    t,
  ) async {
    final s = await loaded(3);
    addTearDown(s.dispose);
    final gate = Completer<void>();
    final a = BlockingAdapter((o, n) async => ok(), gate: gate);
    final f = mk(a);
    addTearDown(f.dispose);

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
    );
    await settle(t);

    expect(find.byKey(const Key('photo_loading')), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    gate.complete();
    await settle(t);
    await settle(t);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('original refused falls back to the preview, no error', (
    t,
  ) async {
    final s = await loaded(3);
    addTearDown(s.dispose);
    final a = BlockingAdapter(
      (o, n) async => o.uri.path.endsWith('/original') ? status(413) : ok(),
    );
    final f = mk(a);
    addTearDown(f.dispose);

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
    );
    await settle(t);
    await settle(t);

    expect(a.urls.any((u) => u.contains('/1000/preview')), isTrue);
    expect(find.text('Could not load photo'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets(
    'opening a photo preloads the next one; swiping shows it at once',
    (t) async {
      final s = await loaded(5);
      addTearDown(s.dispose);
      final a = BlockingAdapter((o, n) async => ok());
      final f = mk(a);
      addTearDown(f.dispose);

      await t.pumpWidget(
        host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
      );
      await settle(t);
      await settle(t);
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);

      expect(f.cachedBig(session.originalUrl(it(1))), isNotNull);
      expect(f.cachedBig(session.originalUrl(it(2))), isNotNull); // 2 ahead
      expect(f.cachedBig(session.originalUrl(it(3))), isNull); // no further
      final before = a.urls.length;

      await t.drag(find.byType(PageView), const Offset(-700, 0));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);
      expect(find.textContaining('2 / 5'), findsOneWidget);
      expect(find.byKey(const Key('photo_loading')), findsNothing);
      expect(find.byType(Image), findsAtLeastNWidgets(1));
      expect(a.urls.where((u) => u.contains('/1001/original')).length, 1);
      expect(a.urls.length >= before, isTrue);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('an unsupported format (415) explains itself, no Retry', (
    t,
  ) async {
    final s = await loaded(3);
    addTearDown(s.dispose);
    final f = mk(BlockingAdapter((o, n) async => status(415)));
    addTearDown(f.dispose);

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
    );
    await settle(t);
    await settle(t);

    expect(find.text("Can't preview this photo"), findsOneWidget);
    expect(find.byKey(const Key('photo_error_explain')), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Could not load photo'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  group('415 fallback (download and decode on the phone)', () {
    // 1x1 transparent PNG.
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
    );

    BlockingAdapter refusing() => BlockingAdapter((o, n) async {
      if (o.uri.path.contains('/original')) {
        return ResponseBody.fromString(
          '{"error":"unsupported","format":"heic"}',
          415,
        );
      }
      return status(404);
    });

    Future<void> settleReal(WidgetTester t) async {
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 600));
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
      }
      await t.pump();
    }

    testWidgets('a decodable download is shown instead of the error', (
      t,
    ) async {
      final dir = Directory.systemTemp.createTempSync('fallback');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/a.png')..writeAsBytesSync(png);
      final dl = _FakeDl(
        DownloadStatus(state: DownloadState.done, path: file.path),
      );
      final s = await loaded(3);
      addTearDown(s.dispose);
      final f = mk(refusing());
      addTearDown(f.dispose);

      await t.pumpWidget(
        host(
          ViewerScreen(source: s, session: session, initialIndex: 0),
          f,
          downloads: dl,
        ),
      );
      await settleReal(t);

      expect(dl.started, [1000]);
      expect(find.byType(Image), findsOneWidget);
      expect(find.textContaining("Can't preview"), findsNothing);
      expect(find.textContaining('Could not load'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('bytes the phone cannot decode keep the explanation', (
      t,
    ) async {
      final dir = Directory.systemTemp.createTempSync('fallback');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/a.jpg')..writeAsBytesSync([1, 2, 3, 4]);
      final dl = _FakeDl(
        DownloadStatus(state: DownloadState.done, path: file.path),
      );
      final s = await loaded(3);
      addTearDown(s.dispose);
      final f = mk(refusing());
      addTearDown(f.dispose);

      await t.pumpWidget(
        host(
          ViewerScreen(source: s, session: session, initialIndex: 0),
          f,
          downloads: dl,
        ),
      );
      await settleReal(t);

      expect(find.text("Can't preview this photo"), findsOneWidget);
      expect(find.textContaining('really a HEIC image'), findsOneWidget);
      expect(find.textContaining("your phone can't open"), findsOneWidget);
      expect(find.text('original: 415 (heic), preview: 404'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a failed or busy download shows the explanation', (t) async {
      final dl = _FakeDl(null)..startError = Exception('busy');
      final s = await loaded(3);
      addTearDown(s.dispose);
      final f = mk(refusing());
      addTearDown(f.dispose);

      await t.pumpWidget(
        host(
          ViewerScreen(source: s, session: session, initialIndex: 0),
          f,
          downloads: dl,
        ),
      );
      await settleReal(t);

      expect(find.text("Can't preview this photo"), findsOneWidget);
      expect(find.byKey(const Key('photo_fallback_loading')), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a file over 30 MB is never downloaded just to view', (
      t,
    ) async {
      final dl = _FakeDl(null);
      final big = GalleryItem(
        name: 'big.heic',
        size: 31 * 1024 * 1024,
        msgId: 5,
        parentId: '',
        uploadTime: 0,
        uploaderId: 0,
        contentMsgId: 0,
        contentHash: '',
        revision: 1,
      );
      final s = GallerySource.fromItems([big]);
      addTearDown(s.dispose);
      final f = mk(refusing());
      addTearDown(f.dispose);

      await t.pumpWidget(
        host(
          ViewerScreen(source: s, session: session, initialIndex: 0),
          f,
          downloads: dl,
        ),
      );
      await settleReal(t);

      expect(dl.started, isEmpty);
      expect(find.text("Can't preview this photo"), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('everything failing shows the error with Retry', (t) async {
    final s = await loaded(3);
    addTearDown(s.dispose);
    final f = mk(BlockingAdapter((o, n) async => status(404)));
    addTearDown(f.dispose);

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
    );
    await settle(t);
    await settle(t);

    expect(find.textContaining('Could not load photo'), findsOneWidget);
    expect(
      find.text('original: 404, preview: 404'),
      findsOneWidget,
    ); // the cause is shown, not hidden
    expect(find.text('Retry'), findsOneWidget);
  });
}

class _FakeDl implements DownloadsApi {
  final DownloadStatus? result;
  Object? startError;
  final started = <int>[];
  final cancelled = <String>[];
  _FakeDl(this.result);

  @override
  Future<String> startDownload(int msgId) async {
    started.add(msgId);
    if (startError != null) throw startError!;
    return 'dl-1';
  }

  @override
  Future<DownloadStatus> downloadStatus(String id) async =>
      result ?? const DownloadStatus(state: DownloadState.failed);

  @override
  Future<void> cancelDownload(String id) async => cancelled.add(id);
}
