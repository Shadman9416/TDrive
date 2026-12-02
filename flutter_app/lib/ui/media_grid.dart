import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/gallery.dart';
import '../models/images.dart';
import '../state/gallery_providers.dart';
import '../state/gallery_source.dart';

/// Plain 4-column thumbnail grid, newest first, backed by a [GallerySource].
class MediaGrid extends ConsumerStatefulWidget {
  final GallerySource source;
  final ImageSession session;
  final void Function(int index, GalleryItem item)? onTap;
  final VoidCallback? onReload;

  const MediaGrid({
    super.key,
    required this.source,
    required this.session,
    this.onTap,
    this.onReload,
  });

  @override
  ConsumerState<MediaGrid> createState() => _MediaGridState();
}

class _MediaGridState extends ConsumerState<MediaGrid> {
  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    if (source.totalCount == 0) {
      return const Center(child: Text('No photos in this album'));
    }
    final thumb = ref.watch(thumbnailBuilderProvider);
    final placeholder = Theme.of(context).colorScheme.surfaceContainerHighest;

    return ListenableBuilder(
      listenable: source,
      builder: (context, _) {
        return Column(
          children: [
            if (source.stale)
              MaterialBanner(
                content: const Text('Album updated'),
                actions: [
                  TextButton(
                    onPressed: widget.onReload,
                    child: const Text('Reload'),
                  ),
                ],
              ),
            ListenableBuilder(
              listenable: ref.read(thumbnailFetcherProvider),
              builder: (context, _) =>
                  ref.read(thumbnailFetcherProvider).pausedNow
                  ? const MaterialBanner(
                      content: Text(
                        'Telegram is limiting requests. Thumbnails will continue shortly.',
                      ),
                      actions: [SizedBox.shrink()],
                    )
                  : const SizedBox.shrink(),
            ),
            if (source.error != null && !source.stale)
              MaterialBanner(
                content: const Text('Could not load photos'),
                actions: [
                  TextButton(
                    onPressed: () => source.request(0),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            Expanded(
              child: Scrollbar(
                interactive: true,
                child: GridView.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    mainAxisSpacing: 2,
                    crossAxisSpacing: 2,
                  ),
                  itemCount: source.totalCount,
                  itemBuilder: (context, index) {
                    final item = source.peek(index);
                    if (item == null) {
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => source.request(index),
                      );
                      return ColoredBox(color: placeholder);
                    }
                    return GestureDetector(
                      onTap: () => widget.onTap?.call(index, item),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          thumb(
                            context,
                            widget.session.thumbnailUrl(item),
                            isVideo: item.isVideo,
                          ),
                          if (item.isVideo)
                            const Positioned(
                              right: 4,
                              bottom: 4,
                              child: Icon(
                                Icons.play_circle_fill,
                                size: 20,
                                color: Colors.white,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
