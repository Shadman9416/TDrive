import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/state/gallery_providers.dart';
import 'package:tdrive_flutter/state/gallery_source.dart';
import 'package:tdrive_flutter/state/thumbnail_fetcher.dart';
import 'package:dio/dio.dart';
import 'package:tdrive_flutter/ui/media_grid.dart';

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

int pagesRequested = 0;

GallerySource src(int total, {String gen = 'g'}) {
  pagesRequested = 0;
  return GallerySource(
    timeline: tl(total),
    loadPage: (cursor, limit) async {
      pagesRequested++;
      final start = cursor == null ? 0 : int.parse(cursor);
      final end = (start + limit).clamp(0, total);
      return GalleryPage(
        generation: gen,
        startIndex: start,
        anchorOffset: 0,
        items: [for (var i = start; i < end; i++) it(i, video: i == 1)],
        nextCursor: end < total ? '$end' : '',
      );
    },
  );
}

Widget host(Widget child) => ProviderScope(
  overrides: [
    thumbnailBuilderProvider.overrideWithValue(
      (context, url, {required isVideo}) =>
          ColoredBox(key: ValueKey(url), color: Colors.teal),
    ),
  ],
  child: MaterialApp(home: Scaffold(body: child)),
);

void main() {
  testWidgets('10,000 photos: only visible pages are requested', (t) async {
    final s = src(10000);
    await t.pumpWidget(host(MediaGrid(source: s, session: session)));
    await t.pump();
    await t.pump();
    expect(pagesRequested, lessThanOrEqualTo(3));
    expect(
      find.byKey(
        const ValueKey('http://x/gallery/t/1000/thumbnail?revision=1'),
      ),
      findsOneWidget,
    );
    s.dispose();
  });

  testWidgets('video shows a play badge', (t) async {
    final s = src(30);
    await t.pumpWidget(host(MediaGrid(source: s, session: session)));
    await t.pump();
    await t.pump();
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    s.dispose();
  });

  testWidgets('tap reports index and item', (t) async {
    final s = src(30);
    int? idx;
    GalleryItem? got;
    await t.pumpWidget(
      host(
        MediaGrid(
          source: s,
          session: session,
          onTap: (i, item) {
            idx = i;
            got = item;
          },
        ),
      ),
    );
    await t.pump();
    await t.pump();
    await t.tap(
      find.byKey(
        const ValueKey('http://x/gallery/t/1002/thumbnail?revision=1'),
      ),
    );
    expect(idx, 2);
    expect(got!.msgId, 1002);
    s.dispose();
  });

  testWidgets('stale source shows banner with reload', (t) async {
    final s = src(30, gen: 'changed');
    var reloaded = false;
    await t.pumpWidget(
      host(
        MediaGrid(source: s, session: session, onReload: () => reloaded = true),
      ),
    );
    await t.pump();
    await t.pump();
    expect(find.text('Album updated'), findsOneWidget);
    await t.tap(find.text('Reload'));
    expect(reloaded, isTrue);
    s.dispose();
  });

  testWidgets('empty album says so', (t) async {
    final s = src(0);
    await t.pumpWidget(host(MediaGrid(source: s, session: session)));
    expect(find.text('No photos in this album'), findsOneWidget);
    s.dispose();
  });

  testWidgets('rate-limit banner shows while paused and disappears after', (
    t,
  ) async {
    final f = ThumbnailFetcher(Dio());
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          thumbnailFetcherProvider.overrideWithValue(f),
          thumbnailBuilderProvider.overrideWithValue(
            (context, url, {required isVideo}) =>
                ColoredBox(key: ValueKey(url), color: Colors.teal),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: MediaGrid(source: src(50), session: session),
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.textContaining('Telegram is limiting'), findsNothing);
    f.debugPause(const Duration(milliseconds: 200));
    await t.pump();
    expect(find.textContaining('Telegram is limiting'), findsOneWidget);
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Telegram is limiting'), findsNothing);
  });
}
