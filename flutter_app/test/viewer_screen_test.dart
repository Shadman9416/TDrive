import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/state/gallery_providers.dart';
import 'package:tdrive_flutter/state/gallery_source.dart';
import 'package:tdrive_flutter/state/thumbnail_fetcher.dart';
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

Widget host(Widget child, ThumbnailFetcher f) => ProviderScope(
  overrides: [thumbnailFetcherProvider.overrideWithValue(f)],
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

    expect(find.text('3 / 5'), findsOneWidget);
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
    expect(find.text('1 / 5'), findsOneWidget);

    await t.drag(find.byType(PageView), const Offset(-700, 0));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 600));
    await settle(t);

    expect(find.text('2 / 5'), findsOneWidget);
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

  testWidgets('the cached thumbnail fills the viewer, not its tiny size', (
    t,
  ) async {
    final s = await loaded(3);
    addTearDown(s.dispose);
    final gate = Completer<void>();
    // Thumbnails answer at once; preview/original hang, so only the thumbnail
    // is on screen.
    final a = BlockingAdapter((o, n) async => ok());
    final dio = Dio()..httpClientAdapter = _ThumbOnly(a, gate);
    final f = ThumbnailFetcher(dio, waitScale: 0.01);
    addTearDown(f.dispose);
    await t.runAsync(() => f.fetch(session.thumbnailUrl(it(0)), CancelToken()));

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
    );
    await settle(t);

    final size = t.getSize(find.byType(Image).first);
    expect(size.shortestSide, greaterThan(300));
    gate.complete();
    await settle(t);
  });

  testWidgets('upgrades to the original photo and keeps it out of the cache', (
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

    expect(a.urls.any((u) => u.contains('/1000/preview')), isTrue);
    expect(a.urls.any((u) => u.contains('/1000/original')), isTrue);
    expect(f.cached(session.originalUrl(it(0))), isNull);
    expect(find.byKey(const Key('photo_full_loading')), findsNothing);
  });

  testWidgets('original refused keeps the preview, no error screen', (t) async {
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

    expect(find.text('Could not load photo'), findsNothing);
    expect(find.byType(Image), findsWidgets);
  });

  testWidgets('preview 404 but original works shows no error', (t) async {
    final s = await loaded(3);
    addTearDown(s.dispose);
    final a = BlockingAdapter(
      (o, n) async => o.uri.path.endsWith('/preview') ? status(404) : ok(),
    );
    final f = mk(a);
    addTearDown(f.dispose);

    await t.pumpWidget(
      host(ViewerScreen(source: s, session: session, initialIndex: 0), f),
    );
    await settle(t);
    await settle(t);

    expect(find.text('Could not load photo'), findsNothing);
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

    expect(find.text('Could not load photo'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}

/// Answers thumbnail URLs through [inner]; holds every other URL until [gate].
class _ThumbOnly implements HttpClientAdapter {
  final BlockingAdapter inner;
  final Completer<void> gate;
  _ThumbOnly(this.inner, this.gate);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (!options.uri.path.endsWith('/thumbnail')) await gate.future;
    return inner.fetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}
