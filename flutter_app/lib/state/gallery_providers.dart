import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/gallery.dart';
import '../models/images.dart';
import '../ui/network_thumb.dart';
import 'thumbnail_fetcher.dart';

/// Overridden with the BridgeClient in main, like the other API providers.
final mediaApiProvider = Provider<MediaApi>(
  (ref) => throw UnimplementedError('override in main'),
);

/// Thumbnail capability for the active drive. No auto retry: the grid asks
/// for a fresh one (once) when an image fails.
final imageSessionProvider = FutureProvider<ImageSession>(
  (ref) => ref.watch(galleryApiProvider).openImages(),
  retry: (retryCount, error) => null,
);

typedef ThumbnailBuilder = Widget Function(
  BuildContext context,
  String url, {
  required bool isVideo,
});

/// One fetcher for the whole app: it owns the request limit, the Telegram
/// rate-limit pause and the in-memory thumbnail cache.
final thumbnailFetcherProvider = Provider<ThumbnailFetcher>((ref) {
  final f = ThumbnailFetcher(
    Dio(),
    onSessionExpired: () => ref.read(imageRefreshProvider).requestRefresh(),
  );
  ref.onDispose(f.dispose);
  return f;
});

/// Production thumbnails. Tests override this so no network is touched.
final thumbnailBuilderProvider = Provider<ThumbnailBuilder>((ref) {
  final fetcher = ref.read(thumbnailFetcherProvider);
  return (context, url, {required isVideo}) => NetworkThumb(
    key: ValueKey(url),
    url: url,
    fetcher: fetcher,
    isVideo: isVideo,
  );
});

/// Fetches a fresh image capability when thumbnails start failing (expired
/// after a drive switch or engine restart), at most once per 30 seconds so a
/// genuinely broken photo cannot cause a retry storm.
class ImageRefresher {
  final Ref _ref;
  DateTime? _last;
  ImageRefresher(this._ref);

  void requestRefresh() {
    final now = DateTime.now();
    if (_last != null && now.difference(_last!) < const Duration(seconds: 30)) {
      return;
    }
    _last = now;
    _ref.invalidate(imageSessionProvider);
  }
}

final imageRefreshProvider = Provider<ImageRefresher>(ImageRefresher.new);

final albumsProvider = FutureProvider.autoDispose<List<GalleryFolder>>(
  (ref) => ref.watch(galleryApiProvider).folders(),
  retry: (retryCount, error) => null,
);
