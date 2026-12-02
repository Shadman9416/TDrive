import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/gallery.dart';
import '../models/images.dart';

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

/// Production thumbnails: decoded at cell size, kept gapless. Tests override
/// this so no network is touched.
final thumbnailBuilderProvider = Provider<ThumbnailBuilder>((ref) {
  return (context, url, {required isVideo}) => Image.network(
    url,
    fit: BoxFit.cover,
    cacheWidth: 256,
    gaplessPlayback: true,
    errorBuilder: (_, _, _) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => ref.read(imageRefreshProvider).requestRefresh(),
      );
      return const _BrokenTile();
    },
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

class _BrokenTile extends StatelessWidget {
  const _BrokenTile();
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: const Center(child: Icon(Icons.broken_image_outlined, size: 20)),
  );
}
