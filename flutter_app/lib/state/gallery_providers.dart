import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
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
final thumbnailBuilderProvider = Provider<ThumbnailBuilder>(
  (ref) =>
      (context, url, {required isVideo}) => Image.network(
        url,
        fit: BoxFit.cover,
        cacheWidth: 256,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const _BrokenTile(),
      ),
);

class _BrokenTile extends StatelessWidget {
  const _BrokenTile();
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: const Center(child: Icon(Icons.broken_image_outlined, size: 20)),
  );
}
