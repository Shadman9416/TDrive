import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/ui/timeline_screen.dart';

class FakeApi implements GalleryApi {
  @override
  Future<List<GalleryFolder>> folders() async => throw UnimplementedError();
  @override
  Future<GalleryTimeline> folderTimeline(String folderId) async =>
      throw UnimplementedError();
  @override
  Future<GalleryPage> folderPage(
    String folderId, {
    String? cursor,
    int limit = 100,
  }) async => throw UnimplementedError();
  @override
  Future<ImageSession> openImages() async => throw UnimplementedError();

  final GalleryTimeline? timelineResult;
  final Object? error;
  int calls = 0;

  FakeApi({this.timelineResult, this.error});

  @override
  Future<GalleryTimeline> timeline() async {
    calls++;
    if (error != null) {
      throw error!;
    }
    return timelineResult!;
  }

  @override
  Future<GalleryPage> page({String? cursor, int limit = 100}) {
    throw UnimplementedError();
  }
}

void main() {
  testWidgets('renders month headings from golden timeline', (tester) async {
    final raw = File('test/fixtures/timeline.json').readAsStringSync();
    final timeline = GalleryTimeline.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
    final fake = FakeApi(timelineResult: timeline);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [galleryApiProvider.overrideWithValue(fake)],
        child: const MaterialApp(home: TimelineScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('November 2026'), findsOneWidget);
    expect(find.text('October 2026'), findsOneWidget);
  });

  testWidgets('renders empty state when timeline has no photos', (
    tester,
  ) async {
    final fake = FakeApi(
      timelineResult: const GalleryTimeline(
        channelId: 1,
        generation: 'gen-1',
        totalCount: 0,
        pageSize: 100,
        buckets: [],
        anchors: [],
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [galleryApiProvider.overrideWithValue(fake)],
        child: const MaterialApp(home: TimelineScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No photos yet'), findsOneWidget);
  });

  testWidgets('renders error message and retries on tap', (tester) async {
    final fake = FakeApi(
      error: const BridgeException('unavailable', 'no active drive'),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [galleryApiProvider.overrideWithValue(fake)],
        child: const MaterialApp(home: TimelineScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('no active drive'), findsOneWidget);
    final retryButton = find.widgetWithText(ElevatedButton, 'Retry');
    expect(retryButton, findsOneWidget);

    await tester.tap(retryButton);
    await tester.pumpAndSettle();

    expect(fake.calls, 2);
  });
}
