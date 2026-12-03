import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/models/media.dart';
import 'package:tdrive_flutter/state/gallery_providers.dart';
import 'package:tdrive_flutter/state/thumbnail_fetcher.dart';
import 'package:tdrive_flutter/ui/network_thumb.dart';
import 'package:tdrive_flutter/ui/video_slide.dart';
import 'package:video_player/video_player.dart';

class _Adapter implements HttpClientAdapter {
  int requests = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    if (options.uri.path.contains('404')) {
      return ResponseBody.fromBytes(Uint8List(0), 404);
    }
    final png = Uint8List.fromList([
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
      0x0a,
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
    ]);
    return ResponseBody.fromBytes(
      png,
      200,
      headers: {
        'content-type': ['image/png'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class FakeMediaApi implements MediaApi {
  final MediaStream stream;
  FakeMediaApi(this.stream);

  @override
  Future<MediaStream> openMedia(int msgId) async => stream;

  @override
  Future<void> closeMedia(String token) async {}
}

class FakeController extends VideoPlayerController {
  FakeController(super.url) : super.networkUrl();

  @override
  Future<void> initialize() async {
    value = value.copyWith(
      duration: const Duration(seconds: 5),
      isInitialized: true,
    );
    notifyListeners();
  }

  @override
  Future<void> play() async {
    value = value.copyWith(isPlaying: true);
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    value = value.copyWith(isPlaying: false);
    notifyListeners();
  }

  @override
  Future<void> dispose() async {
    super.dispose();
  }
}

void main() {
  testWidgets(
    'video tile with 404 thumbnail shows Icons.videocam and no broken tile',
    (t) async {
      final adapter = _Adapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final fetcher = ThumbnailFetcher(dio);
      addTearDown(fetcher.dispose);

      await t.pumpWidget(
        ProviderScope(
          overrides: [thumbnailFetcherProvider.overrideWithValue(fetcher)],
          child: MaterialApp(
            home: Scaffold(
              body: NetworkThumb(
                url: 'http://test/404.jpg',
                fetcher: fetcher,
                isVideo: true,
              ),
            ),
          ),
        ),
      );

      await t.pump(const Duration(milliseconds: 200));
      await t.pump();

      expect(find.byIcon(Icons.videocam), findsOneWidget);
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
    },
  );

  testWidgets('image tile with 404 thumbnail still shows BrokenTile', (
    t,
  ) async {
    final adapter = _Adapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final fetcher = ThumbnailFetcher(dio);
    addTearDown(fetcher.dispose);

    await t.pumpWidget(
      ProviderScope(
        overrides: [thumbnailFetcherProvider.overrideWithValue(fetcher)],
        child: MaterialApp(
          home: Scaffold(
            body: NetworkThumb(
              url: 'http://test/404.jpg',
              fetcher: fetcher,
              isVideo: false,
            ),
          ),
        ),
      ),
    );

    await t.pump(const Duration(milliseconds: 200));
    await t.pump();

    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    expect(find.byIcon(Icons.videocam), findsNothing);
  });

  testWidgets('poster URL is fetched once and second open served from memory', (
    t,
  ) async {
    final adapter = _Adapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final fetcher = ThumbnailFetcher(dio);
    addTearDown(fetcher.dispose);

    const session = ImageSession(
      baseUrl: 'http://test',
      token: 'tok',
      channelId: 1,
    );
    const item = GalleryItem(
      name: 'v.mp4',
      size: 10,
      msgId: 1,
      parentId: '',
      uploadTime: 0,
      uploaderId: 0,
      contentMsgId: 1,
      contentHash: 'h',
      revision: 1,
    );
    const mediaStream = MediaStream(
      token: 'tok1',
      url: 'http://test/stream',
      hlsUrl: '',
      thumbnailUrl: 'http://test/poster.png',
      mimeType: 'video/mp4',
      name: 'v.mp4',
      supportsRange: true,
    );

    final mediaApi = FakeMediaApi(mediaStream);

    Widget buildSlide() => ProviderScope(
      overrides: [
        thumbnailFetcherProvider.overrideWithValue(fetcher),
        mediaApiProvider.overrideWithValue(mediaApi),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: VideoSlide(
            item: item,
            session: session,
            active: true,
            factory: (url) => FakeController(url),
          ),
        ),
      ),
    );

    await t.pumpWidget(buildSlide());
    await t.pump();

    await t.tap(find.byKey(const Key('video_play_button')));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump();

    expect(adapter.requests, 1);

    await t.pumpWidget(
      ProviderScope(
        overrides: [
          thumbnailFetcherProvider.overrideWithValue(fetcher),
          mediaApiProvider.overrideWithValue(mediaApi),
        ],
        child: const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      ),
    );
    await t.pump();

    await t.pumpWidget(buildSlide());
    await t.pump();

    await t.tap(find.byKey(const Key('video_play_button')));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump();

    expect(adapter.requests, 1);
  });
}
