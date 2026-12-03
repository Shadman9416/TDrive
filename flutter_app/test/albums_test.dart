import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/cache.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/state/gallery_providers.dart';
import 'package:tdrive_flutter/ui/albums_screen.dart';
import 'package:tdrive_flutter/ui/settings_screen.dart';

GalleryItem it(int i) => GalleryItem(
  name: 'p$i.jpg',
  size: 1,
  msgId: 1000 + i,
  parentId: '',
  uploadTime: 0,
  uploaderId: 0,
  contentMsgId: 0,
  contentHash: '',
  revision: 1,
);

GalleryFolder folder(String id, String name, int n, int cover) => GalleryFolder(
  folderId: id,
  name: name,
  itemCount: n,
  latestUploadTime: 1,
  coverMsgId: cover,
  coverRevision: 1,
  coverName: 'c.jpg',
);

class FakeGallery implements GalleryApi {
  List<GalleryFolder> list;
  bool fail = false;
  final pageCalls = <String?>[];
  FakeGallery(this.list);

  @override
  Future<List<GalleryFolder>> folders() async {
    if (fail) throw const BridgeException('unavailable', 'No drive');
    return list;
  }

  @override
  Future<GalleryTimeline> folderTimeline(String id) async =>
      const GalleryTimeline(
        channelId: 1,
        generation: 'g',
        totalCount: 30,
        pageSize: 20,
        buckets: [],
        anchors: [],
      );

  @override
  Future<GalleryPage> folderPage(
    String id, {
    String? cursor,
    int limit = 100,
  }) async {
    pageCalls.add(cursor);
    final start = cursor == null ? 0 : int.parse(cursor);
    final end = (start + limit).clamp(0, 30);
    return GalleryPage(
      generation: 'g',
      startIndex: start,
      anchorOffset: 0,
      items: [for (var i = start; i < end; i++) it(i)],
      nextCursor: end < 30 ? '$end' : '',
    );
  }

  @override
  Future<ImageSession> openImages() async =>
      const ImageSession(baseUrl: 'http://x/g/t', token: 't', channelId: 1);

  @override
  Future<GalleryTimeline> timeline() async => throw UnimplementedError();
  @override
  Future<GalleryPage> page({String? cursor, int limit = 100}) async =>
      throw UnimplementedError();
}

class FakeCache implements CacheApi {
  int clears = 0;
  @override
  Future<CacheUsage> cacheUsage() async =>
      const CacheUsage(usedBytes: 42 * 1024 * 1024, maxBytes: 1, entries: 3);
  @override
  Future<void> clearCache() async => clears++;
}

Widget host(FakeGallery g, FakeCache c, {Widget home = const AlbumsScreen()}) =>
    ProviderScope(
      overrides: [
        galleryApiProvider.overrideWithValue(g),
        cacheApiProvider.overrideWithValue(c),
        thumbnailBuilderProvider.overrideWithValue(
          (context, url, {required isVideo}) =>
              ColoredBox(key: ValueKey(url), color: Colors.teal),
        ),
      ],
      child: MaterialApp(home: home),
    );

void main() {
  testWidgets('lists albums with names, counts and covers', (t) async {
    final g = FakeGallery([
      folder('', '', 5, 1005),
      folder('f1', 'Trip', 12, 2000),
    ]);
    await t.pumpWidget(host(g, FakeCache()));
    await t.pumpAndSettle();
    expect(find.text('All photos'), findsOneWidget);
    expect(find.text('Trip'), findsOneWidget);
    expect(find.text('12 items'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('http://x/g/t/2000/thumbnail?revision=1')),
      findsOneWidget,
    );
  });

  testWidgets('empty and error states', (t) async {
    final g = FakeGallery([]);
    await t.pumpWidget(host(g, FakeCache()));
    await t.pumpAndSettle();
    expect(find.text('No albums yet'), findsOneWidget);

    final bad = FakeGallery([])..fail = true;
    await t.pumpWidget(host(bad, FakeCache()));
    await t.pumpAndSettle();
    expect(find.text('No drive'), findsOneWidget);
    bad.fail = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(find.text('No albums yet'), findsOneWidget);
  });

  testWidgets('opening an album requests only its first page; back returns', (
    t,
  ) async {
    final g = FakeGallery([folder('f1', 'Trip', 30, 2000)]);
    await t.pumpWidget(host(g, FakeCache()));
    await t.pumpAndSettle();
    await t.tap(find.text('Trip'));
    await t.pumpAndSettle();
    expect(find.text('Trip'), findsOneWidget); // app bar title
    expect(g.pageCalls.first, isNull);
    expect(
      find.byKey(const ValueKey('http://x/g/t/1000/thumbnail?revision=1')),
      findsOneWidget,
    );
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('Albums'), findsOneWidget);
  });

  testWidgets('clear cache: shows size, cancel does nothing, confirm clears', (
    t,
  ) async {
    final c = FakeCache();
    await t.pumpWidget(
      host(
        FakeGallery([folder('f1', 'Trip', 3, 1)]),
        c,
        home: const SettingsScreen(embedded: true),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Clear'));
    await t.pumpAndSettle();
    expect(find.textContaining('Using 42 MB'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(c.clears, 0);

    await t.tap(find.text('Clear'));
    await t.pumpAndSettle();
    await t.tap(find.text('Clear').last);
    await t.pumpAndSettle();
    expect(c.clears, 1);
  });
}
