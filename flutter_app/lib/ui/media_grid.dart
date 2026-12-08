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
  final void Function(int index, GalleryItem item)? onLongPress;
  final Set<int> selectedMsgIds;
  final VoidCallback? onReload;
  final String emptyMessage;

  const MediaGrid({
    super.key,
    required this.source,
    required this.session,
    this.onTap,
    this.onLongPress,
    this.selectedMsgIds = const {},
    this.onReload,
    this.emptyMessage = 'No photos yet',
  });

  @override
  ConsumerState<MediaGrid> createState() => _MediaGridState();
}

class _MediaGridState extends ConsumerState<MediaGrid> {
  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    if (source.totalCount == 0) {
      return Center(child: Text(widget.emptyMessage));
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
                    mainAxisSpacing: 3,
                    crossAxisSpacing: 3,
                  ),
                  padding: const EdgeInsets.fromLTRB(3, 0, 3, 110),
                  itemCount: source.totalCount,
                  itemBuilder: (context, index) {
                    final item = source.peek(index);
                    if (item == null) {
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => source.request(index),
                      );
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: ColoredBox(color: placeholder),
                      );
                    }
                    final selecting = widget.selectedMsgIds.isNotEmpty;
                    final selected = widget.selectedMsgIds.contains(item.msgId);
                    return Semantics(
                      button: true,
                      selected: selecting ? selected : null,
                      label: item.isVideo
                          ? 'Video ${item.name}'
                          : 'Photo ${item.name}',
                      excludeSemantics: true,
                      child: GestureDetector(
                        onTap: () => widget.onTap?.call(index, item),
                        onLongPress: widget.onLongPress == null
                            ? null
                            : () => widget.onLongPress!(index, item),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              thumb(
                                context,
                                widget.session.thumbnailUrl(item),
                                isVideo: item.isVideo,
                              ),
                              if (selected)
                                ColoredBox(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.primary.withValues(alpha: 0.28),
                                ),
                              if (selecting)
                                Positioned(
                                  top: 5,
                                  left: 5,
                                  child: Icon(
                                    selected
                                        ? Icons.check_circle_rounded
                                        : Icons.radio_button_unchecked_rounded,
                                    size: 20,
                                    color: selected
                                        ? Theme.of(context).colorScheme.primary
                                        : Colors.white70,
                                  ),
                                ),
                              if (item.isVideo)
                                Positioned(
                                  left: 6,
                                  bottom: 6,
                                  child: Container(
                                    padding: const EdgeInsets.fromLTRB(
                                      4,
                                      3,
                                      8,
                                      3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black54,
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: const Icon(
                                      Icons.play_arrow_rounded,
                                      size: 14,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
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
