import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/cache.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/state/gallery_providers.dart';
import 'package:tdrive_flutter/ui/app_shell.dart';

GalleryItem item(int i, {bool video = false}) => GalleryItem(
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

class FakeApi implements GalleryApi {
  final List<GalleryItem> items;
  final List<GalleryFolder> albums;
  bool failPage = false;
  int timelineCalls = 0;
  FakeApi(this.items, this.albums);

  @override
  Future<GalleryTimeline> timeline() async {
    timelineCalls++;
    return GalleryTimeline(
      channelId: 1,
      generation: 'g',
      totalCount: items.length,
      pageSize: 100,
      buckets: const [],
      anchors: const [],
    );
  }

  @override
  Future<GalleryPage> page({String? cursor, int limit = 100}) async {
    if (failPage) throw const BridgeException('unavailable', 'No drive');
    return GalleryPage(
      generation: 'g',
      startIndex: 0,
      anchorOffset: 0,
      items: items.take(limit).toList(),
      nextCursor: '',
    );
  }

  @override
  Future<List<GalleryFolder>> folders() async => albums;
  @override
  Future<GalleryTimeline> folderTimeline(String id) async => timeline();
  @override
  Future<GalleryPage> folderPage(
    String id, {
    String? cursor,
    int limit = 100,
  }) => page(cursor: cursor, limit: limit);
  @override
  Future<ImageSession> openImages() async =>
      const ImageSession(baseUrl: 'http://x/g/t', token: 't', channelId: 1);
}

class FakeCache implements CacheApi {
  @override
  Future<CacheUsage> cacheUsage() async =>
      const CacheUsage(usedBytes: 10, maxBytes: 100, entries: 3);
  @override
  Future<void> clearCache() async {}
}

GalleryFolder album(String name) => GalleryFolder(
  folderId: name,
  name: name,
  itemCount: 7,
  latestUploadTime: 1,
  coverMsgId: 0,
  coverRevision: 1,
  coverName: '',
);

Widget host(FakeApi api) => ProviderScope(
  overrides: [
    galleryApiProvider.overrideWithValue(api),
    cacheApiProvider.overrideWithValue(FakeCache()),
    thumbnailBuilderProvider.overrideWithValue(
      (context, url, {required isVideo}) =>
          ColoredBox(key: ValueKey(url), color: Colors.teal),
    ),
  ],
  child: const MaterialApp(home: AppShell()),
);

void main() {
  testWidgets('home shows greeting, count, recent, videos, albums, cache', (
    t,
  ) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = FakeApi(
      [item(0), item(1, video: true), item(2)],
      [album('Trip')],
    );
    await t.pumpWidget(host(api));
    await t.pumpAndSettle();
    expect(find.text('3 items'), findsOneWidget);
    expect(find.text('Recent'), findsOneWidget);
    expect(find.text('Videos'), findsOneWidget);
    expect(find.text('Trip'), findsOneWidget);
    expect(find.text('7 items'), findsOneWidget);
    expect(find.textContaining('3 entries'), findsOneWidget);
    // The video shows in Recent and in the Videos strip.
    expect(find.byIcon(Icons.play_arrow), findsNWidgets(2));
  });

  testWidgets('home empty states and no Videos section', (t) async {
    await t.pumpWidget(host(FakeApi([], [])));
    await t.pumpAndSettle();
    expect(find.text('No photos yet'), findsOneWidget);
    expect(find.text('No albums yet'), findsOneWidget);
    expect(find.text('Videos'), findsNothing);
  });

  testWidgets('home recent error shows retry that recovers', (t) async {
    final api = FakeApi([item(0)], [])..failPage = true;
    await t.pumpWidget(host(api));
    await t.pumpAndSettle();
    expect(find.text('Could not load recent photos'), findsOneWidget);
    api.failPage = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(find.text('Could not load recent photos'), findsNothing);
  });

  testWidgets('tabs build lazily and back returns to Home', (t) async {
    final api = FakeApi([item(0)], [album('Trip')]);
    await t.pumpWidget(host(api));
    await t.pumpAndSettle();
    expect(api.timelineCalls, 1); // Home only; Photos not built yet
    await t.tap(find.bySemanticsLabel('Photos'));
    await t.pumpAndSettle();
    expect(api.timelineCalls, 2);
    await t.tap(find.bySemanticsLabel('Albums'));
    await t.pumpAndSettle();
    expect(find.text('Trip'), findsWidgets);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Recent'), findsOneWidget);
  });

  testWidgets('See all on Recent opens the Photos tab', (t) async {
    final api = FakeApi([item(0)], []);
    await t.pumpWidget(host(api));
    await t.pumpAndSettle();
    await t.tap(find.text('See all').first);
    await t.pumpAndSettle();
    expect(api.timelineCalls, 2);
  });
}
