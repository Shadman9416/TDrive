import 'dart:async';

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
import 'package:tdrive_flutter/ui/video_slide.dart';
import 'package:video_player/video_player.dart';

const testSession = ImageSession(
  baseUrl: 'http://127.0.0.1/gallery/tok',
  token: 'tok',
  channelId: 1,
);

final testItem = GalleryItem(
  name: 'clip.mp4',
  size: 100,
  msgId: 42,
  parentId: '',
  uploadTime: 0,
  uploaderId: 0,
  contentMsgId: 42,
  contentHash: 'hash',
  revision: 1,
);

const testStream = MediaStream(
  token: 'stream-token-1',
  url: 'http://127.0.0.1/stream/1',
  hlsUrl: '',
  thumbnailUrl: 'http://127.0.0.1/thumb/1',
  mimeType: 'video/mp4',
  name: 'clip.mp4',
  supportsRange: true,
);

class FakeMediaApi implements MediaApi {
  int openCalls = 0;
  int closeCalls = 0;
  final List<String> closedTokens = [];
  Object? openError;
  Completer<void>? openGate;

  @override
  Future<MediaStream> openMedia(int msgId) async {
    openCalls++;
    if (openGate != null) await openGate!.future;
    if (openError != null) throw openError!;
    return testStream;
  }

  @override
  Future<void> closeMedia(String token) async {
    closeCalls++;
    closedTokens.add(token);
  }
}

class CountingController extends VideoPlayerController {
  CountingController(super.url) : super.networkUrl();

  int initCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int disposeCalls = 0;
  Object? initError;

  @override
  Future<void> initialize() async {
    initCalls++;
    if (initError != null) {
      value = value.copyWith(errorDescription: 'init failed');
      throw initError!;
    }
    value = value.copyWith(
      duration: const Duration(seconds: 10),
      isInitialized: true,
    );
    notifyListeners();
  }

  @override
  Future<void> play() async {
    playCalls++;
    value = value.copyWith(isPlaying: true);
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    value = value.copyWith(isPlaying: false);
    notifyListeners();
  }

  final seeks = <Duration>[];

  @override
  Future<void> seekTo(Duration position) async {
    seeks.add(position);
    value = value.copyWith(position: position);
    notifyListeners();
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    super.dispose();
  }
}

ThumbnailFetcher mkFetcher() {
  final dio = Dio();
  return ThumbnailFetcher(dio);
}

Widget host(Widget child, {required MediaApi mediaApi}) {
  final fetcher = mkFetcher();
  addTearDown(fetcher.dispose);
  return ProviderScope(
    overrides: [
      mediaApiProvider.overrideWithValue(mediaApi),
      thumbnailFetcherProvider.overrideWithValue(fetcher),
    ],
    child: MaterialApp(home: Scaffold(body: child)),
  );
}

Future<void> settle(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 50));
  await t.pump(const Duration(milliseconds: 50));
  await t.pump();
}

void main() {
  testWidgets('does not call openMedia before play is tapped', (t) async {
    final media = FakeMediaApi();
    await t.pumpWidget(
      host(
        VideoSlide(item: testItem, session: testSession, active: true),
        mediaApi: media,
      ),
    );
    await settle(t);

    expect(media.openCalls, 0);
    expect(find.byKey(const Key('video_play_button')), findsOneWidget);
  });

  testWidgets('tapping play opens stream once even on double tap', (t) async {
    final media = FakeMediaApi();
    late CountingController controller;

    await t.pumpWidget(
      host(
        VideoSlide(
          item: testItem,
          session: testSession,
          active: true,
          factory: (url) => controller = CountingController(url),
        ),
        mediaApi: media,
      ),
    );
    await settle(t);

    final playBtn = find.byKey(const Key('video_play_button'));
    await t.tap(playBtn);
    await t.tap(playBtn); // double tap
    await settle(t);

    expect(media.openCalls, 1);
    expect(controller.initCalls, 1);
    expect(controller.playCalls, 1);
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(find.byKey(const Key('video_play_toggle')), findsOneWidget);
  });

  testWidgets('active=false disposes controller and calls closeMedia once', (
    t,
  ) async {
    final media = FakeMediaApi();
    late CountingController controller;

    Widget buildSlide(bool active) => host(
      VideoSlide(
        item: testItem,
        session: testSession,
        active: active,
        factory: (url) => controller = CountingController(url),
      ),
      mediaApi: media,
    );

    await t.pumpWidget(buildSlide(true));
    await settle(t);

    await t.tap(find.byKey(const Key('video_play_button')));
    await settle(t);

    expect(media.openCalls, 1);
    expect(media.closeCalls, 0);
    expect(controller.disposeCalls, 0);

    // Rebuild with active: false
    await t.pumpWidget(buildSlide(false));
    await settle(t);

    expect(controller.pauseCalls, greaterThanOrEqualTo(1));
    expect(controller.disposeCalls, 1);
    expect(media.closeCalls, 1);
    expect(media.closedTokens, [testStream.token]);
    expect(find.byKey(const Key('video_play_button')), findsOneWidget);
  });

  testWidgets('disposing the widget closes the stream once', (t) async {
    final media = FakeMediaApi();
    late CountingController controller;

    await t.pumpWidget(
      host(
        VideoSlide(
          item: testItem,
          session: testSession,
          active: true,
          factory: (url) => controller = CountingController(url),
        ),
        mediaApi: media,
      ),
    );
    await settle(t);

    await t.tap(find.byKey(const Key('video_play_button')));
    await settle(t);

    expect(media.openCalls, 1);
    expect(media.closeCalls, 0);
    expect(controller.disposeCalls, 0);

    await t.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await settle(t);

    expect(controller.pauseCalls, greaterThanOrEqualTo(1));
    expect(controller.disposeCalls, 1);
    expect(media.closeCalls, 1);
    expect(media.closedTokens, [testStream.token]);
  });

  testWidgets('initialization error shows error state and closes stream', (
    t,
  ) async {
    final media = FakeMediaApi();
    late CountingController controller;

    await t.pumpWidget(
      host(
        VideoSlide(
          item: testItem,
          session: testSession,
          active: true,
          factory: (url) {
            controller = CountingController(url)..initError = Exception('boom');
            return controller;
          },
        ),
        mediaApi: media,
      ),
    );
    await settle(t);

    await t.tap(find.byKey(const Key('video_play_button')));
    await settle(t);

    expect(media.openCalls, 1);
    expect(controller.initCalls, 1);
    expect(controller.disposeCalls, 1);
    expect(media.closeCalls, 1);
    expect(media.closedTokens, [testStream.token]);
    expect(find.text("Can't play this video"), findsOneWidget);
    expect(find.widgetWithText(ElevatedButton, 'Retry'), findsOneWidget);

    // Tapping Retry tries again
    await t.tap(find.widgetWithText(ElevatedButton, 'Retry'));
    await settle(t);
    expect(media.openCalls, 2);
  });

  testWidgets(
    'swipe away and back while openMedia is pending closes the stale stream',
    (t) async {
      final media = FakeMediaApi()..openGate = Completer<void>();
      var created = 0;

      Widget buildSlide(bool active) => host(
        VideoSlide(
          item: testItem,
          session: testSession,
          active: active,
          factory: (url) {
            created++;
            return CountingController(url);
          },
        ),
        mediaApi: media,
      );

      await t.pumpWidget(buildSlide(true));
      await settle(t);
      await t.tap(find.byKey(const Key('video_play_button')));
      await t.pump();
      expect(media.openCalls, 1);

      await t.pumpWidget(buildSlide(false));
      await settle(t);
      await t.pumpWidget(buildSlide(true));
      await settle(t);
      media.openGate!.complete();
      await settle(t);

      expect(created, 0, reason: 'stale open must not start playback');
      expect(media.closeCalls, 1);
      expect(media.closedTokens, [testStream.token]);
    },
  );

  testWidgets('seek slider scrubs and double tap skips 10 seconds', (t) async {
    final media = FakeMediaApi();
    late CountingController controller;
    await t.pumpWidget(
      host(
        VideoSlide(
          item: testItem,
          session: testSession,
          active: true,
          factory: (url) => controller = CountingController(url),
        ),
        mediaApi: media,
      ),
    );
    await settle(t);
    await t.tap(find.byKey(const Key('video_play_button')));
    await settle(t);

    // Scrub: drag the slider thumb to the right.
    final slider = find.byKey(const Key('video_seek_slider'));
    expect(slider, findsOneWidget);
    await t.drag(slider, const Offset(150, 0));
    await settle(t);
    expect(controller.seeks, isNotEmpty);
    expect(controller.seeks.last, greaterThan(Duration.zero));

    // Double tap on the right half skips forward, left half back.
    controller.seeks.clear();
    await t.pump(const Duration(seconds: 1));
    final fwd = find.byKey(const Key('video_seek_forward_zone'));
    await t.tap(fwd);
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(fwd);
    await settle(t);
    expect(controller.seeks.length, 1);
    expect(find.text('+10s'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));

    controller.seeks.clear();
    final back = find.byKey(const Key('video_seek_back_zone'));
    await t.tap(back);
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(back);
    await settle(t);
    expect(controller.seeks.length, 1);
    expect(find.text('-10s'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });
}
