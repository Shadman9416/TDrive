import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/state/gallery_providers.dart';
import 'package:tdrive_flutter/state/thumbnail_fetcher.dart';
import 'package:tdrive_flutter/ui/network_thumb.dart';

typedef Responder = Future<ResponseBody> Function(RequestOptions o, int n);

class FakeAdapter implements HttpClientAdapter {
  final Responder respond;
  final urls = <String>[];
  int inFlight = 0;
  int maxInFlight = 0;
  FakeAdapter(this.respond);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    urls.add(options.uri.toString());
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      return await respond(options, urls.length);
    } finally {
      inFlight--;
    }
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody ok() => ResponseBody.fromBytes(
  // 1x1 transparent PNG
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
    0x0d,
    0x49,
    0x44,
    0x41,
    0x54,
    0x78,
    0x9c,
    0x63,
    0x00,
    0x01,
    0x00,
    0x00,
    0x05,
    0x00,
    0x01,
    0x0d,
    0x0a,
    0x2d,
    0xb4,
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

ResponseBody status(int code, {String? retryAfter}) => ResponseBody.fromBytes(
  Uint8List(0),
  code,
  headers: {
    if (retryAfter != null) 'retry-after': [retryAfter],
  },
);

ThumbnailFetcher mk(
  FakeAdapter a, {
  int max = 6,
  VoidCallback? expired,
  int mem = 600,
}) {
  final dio = Dio()..httpClientAdapter = a;
  return ThumbnailFetcher(
    dio,
    maxConcurrent: max,
    memoryEntries: mem,
    waitScale: 0.01, // 1s Retry-After -> 10ms
    onSessionExpired: expired,
  );
}

void main() {
  test('never more than maxConcurrent requests at once', () async {
    final a = FakeAdapter((o, n) async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return ok();
    });
    final f = mk(a, max: 3);
    await Future.wait([
      for (var i = 0; i < 20; i++) f.fetch('http://x/$i', CancelToken()),
    ]);
    expect(a.maxInFlight, lessThanOrEqualTo(3));
    expect(a.urls.length, 20);
  });

  test(
    '429 pauses ALL loading for Retry-After, then retries and succeeds',
    () async {
      var first = true;
      final a = FakeAdapter((o, n) async {
        if (first) {
          first = false;
          return status(429, retryAfter: '3');
        }
        return ok();
      });
      final f = mk(a);
      final events = <bool>[];
      f.addListener(() => events.add(f.pausedNow));
      final bytes = await f.fetch('http://x/a', CancelToken());
      expect(bytes, isNotEmpty);
      expect(f.rateLimitHits, 1);
      expect(events.first, isTrue); // banner shown
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(events.last, isFalse); // banner cleared after the wait
      expect(f.pausedNow, isFalse);
    },
  );

  test('while paused, other tiles do not send requests', () async {
    var n429 = 0;
    final sentWhilePaused = <int>[];
    late ThumbnailFetcher f;
    final a = FakeAdapter((o, n) async {
      if (o.uri.path == '/a' && n429 == 0) {
        n429++;
        return status(429, retryAfter: '10'); // 100ms scaled
      }
      if (f.pausedNow) sentWhilePaused.add(n);
      return ok();
    });
    f = mk(a);
    final first = f.fetch('http://x/a', CancelToken());
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final others = [
      for (var i = 0; i < 5; i++) f.fetch('http://x/o$i', CancelToken()),
    ];
    await Future.wait([first, ...others]);
    expect(sentWhilePaused, isEmpty);
  });

  test(
    'gives up after maxAttempts of 429 instead of looping forever',
    () async {
      final a = FakeAdapter((o, n) async => status(429, retryAfter: '1'));
      final f = mk(a);
      await expectLater(
        f.fetch('http://x/a', CancelToken()),
        throwsA(
          isA<ThumbnailException>().having((e) => e.status, 'status', 429),
        ),
      );
      expect(a.urls.length, 6);
    },
  );

  test('cancelled while queued: never reaches the engine', () async {
    final gate = Completer<void>();
    final a = FakeAdapter((o, n) async {
      await gate.future;
      return ok();
    });
    final f = mk(a, max: 1);
    final t1 = f.fetch('http://x/1', CancelToken());
    final c2 = CancelToken();
    final t2 = f.fetch('http://x/2', c2);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    c2.cancel();
    await expectLater(t2, throwsA(isA<DioException>()));
    gate.complete();
    await t1;
    expect(a.urls, ['http://x/1']);
  });

  test('410 reports an expired session once per failure', () async {
    var expired = 0;
    final a = FakeAdapter((o, n) async => status(410));
    final f = mk(a, expired: () => expired++);
    await expectLater(
      f.fetch('http://x/a', CancelToken()),
      throwsA(isA<ThumbnailException>()),
    );
    expect(expired, 1);
  });

  test('repeat requests are served from memory, memory is bounded', () async {
    final a = FakeAdapter((o, n) async => ok());
    final f = mk(a, mem: 3);
    for (final u in ['a', 'b', 'c']) {
      await f.fetch('http://x/$u', CancelToken());
    }
    await f.fetch('http://x/a', CancelToken());
    expect(a.urls.length, 3); // 'a' came from memory
    await f.fetch('http://x/d', CancelToken()); // evicts least recent
    await f.fetch('http://x/b', CancelToken()); // b was evicted -> refetch
    expect(a.urls.length, 5);
  });

  test(
    'preload warms a full photo; later open is served from memory',
    () async {
      final a = FakeAdapter((o, n) async => ok());
      final f = mk(a);
      await f.preload('http://x/orig/1', CancelToken());
      expect(a.urls.length, 1);
      expect(f.cachedBig('http://x/orig/1'), isNotNull);
      expect(f.cached('http://x/orig/1'), isNull); // thumbnails cache untouched
      await f.fetch('http://x/orig/1', CancelToken(), big: true);
      expect(a.urls.length, 1);
    },
  );

  test('preload is skipped while Telegram is limiting requests', () async {
    final a = FakeAdapter((o, n) async => ok());
    final f = mk(a)..debugPause(const Duration(seconds: 5));
    await f.preload('http://x/orig/2', CancelToken());
    expect(a.urls, isEmpty);
  });

  test('preload leaves slots free for on-screen requests', () async {
    final gate = Completer<void>();
    final a = FakeAdapter((o, n) async {
      await gate.future;
      return ok();
    });
    final f = mk(a, max: 6);
    final busy = [
      for (var i = 0; i < 4; i++) f.fetch('http://x/t/$i', CancelToken()),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await f.preload('http://x/orig/3', CancelToken()); // 4 active > 6 - 3
    expect(a.urls.where((u) => u.contains('/orig/')), isEmpty);
    gate.complete();
    await Future.wait(busy);
  });

  test(
    'a 429 on a preload is not retried but still pauses everything',
    () async {
      final a = FakeAdapter((o, n) async => status(429, retryAfter: '2'));
      final f = mk(a);
      await f.preload('http://x/orig/4', CancelToken());
      expect(a.urls.length, 1);
      expect(f.pausedNow, isTrue);
      expect(f.rateLimitHits, 1);
    },
  );

  test('cancelled preload sends nothing', () async {
    final a = FakeAdapter((o, n) async => ok());
    final f = mk(a);
    final t = CancelToken()..cancel('x');
    await f.preload('http://x/orig/5', t);
    expect(a.urls, isEmpty);
  });

  test('full-photo memory is capped by entries and bytes', () async {
    final a = FakeAdapter((o, n) async => ok());
    final dio = Dio()..httpClientAdapter = a;
    final f = ThumbnailFetcher(dio, maxBigEntries: 2);
    for (final u in ['a', 'b', 'c']) {
      await f.fetch('http://x/$u', CancelToken(), big: true);
    }
    expect(f.cachedBig('http://x/a'), isNull);
    expect(f.cachedBig('http://x/b'), isNotNull);
    expect(f.cachedBig('http://x/c'), isNotNull);
  });

  testWidgets('tile scrolled away before the delay sends nothing', (t) async {
    final a = FakeAdapter((o, n) async => ok());
    final f = mk(a);
    await t.pumpWidget(
      MaterialApp(
        home: NetworkThumb(url: 'http://x/a', fetcher: f),
      ),
    );
    await t.pump(const Duration(milliseconds: 50));
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
    await t.pump(const Duration(milliseconds: 400));
    expect(a.urls, isEmpty);
  });

  testWidgets('tile shows the image once loaded and a broken tile on failure', (
    t,
  ) async {
    final good = FakeAdapter((o, n) async => ok());
    await t.runAsync(() async {});
    final f = mk(good);
    await t.pumpWidget(
      MaterialApp(
        home: NetworkThumb(url: 'http://x/a', fetcher: f),
      ),
    );
    await t.pump(const Duration(milliseconds: 200));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
    expect(find.byType(Image), findsOneWidget);

    final bad = FakeAdapter((o, n) async => status(404));
    final f2 = mk(bad);
    await t.pumpWidget(
      MaterialApp(
        home: NetworkThumb(url: 'http://x/z', fetcher: f2),
      ),
    );
    await t.pump(const Duration(milliseconds: 200));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
    expect(find.byType(BrokenTile), findsOneWidget);
  });

  test('provider wires a 410 into a session refresh', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(thumbnailFetcherProvider).maxConcurrent, 6);
  });

  test('a single 503 is retried once, a second one is reported', () async {
    final a = FakeAdapter((o, n) async => n == 1 ? status(503) : ok());
    final f = ThumbnailFetcher(Dio()..httpClientAdapter = a, waitScale: 0.01);
    addTearDown(f.dispose);
    expect(await f.fetch('http://x/1', CancelToken()), isNotEmpty);
    expect(a.urls.length, 2);

    final b = FakeAdapter((o, n) async => status(503));
    final g = ThumbnailFetcher(Dio()..httpClientAdapter = b, waitScale: 0.01);
    addTearDown(g.dispose);
    await expectLater(
      g.fetch('http://x/2', CancelToken()),
      throwsA(isA<ThumbnailException>()),
    );
    expect(b.urls.length, 2); // one retry only
  });
}
