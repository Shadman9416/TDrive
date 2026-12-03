import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/cache.dart';
import '../models/gallery.dart';
import '../models/images.dart';
import '../state/gallery_providers.dart';
import '../state/sync_controller.dart';
import '../state/home_providers.dart';
import 'album_screen.dart';
import 'albums_screen.dart' show albumTitle;
import 'photos_screen.dart' show openMainViewer;
import 'settings_screen.dart' show cacheUsageProvider;
import 'theme.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  String _greeting(int hour) {
    if (hour < 12) return 'Good morning';
    if (hour < 18) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timelineAsync = ref.watch(timelineProvider);
    final recentAsync = ref.watch(recentPageProvider);
    final albumsAsync = ref.watch(albumsProvider);
    final sessionAsync = ref.watch(imageSessionProvider);
    final cacheAsync = ref.watch(cacheUsageProvider);
    final thumbBuilder = ref.watch(thumbnailBuilderProvider);

    final session = switch (sessionAsync) {
      AsyncData(:final value) => value,
      _ => null,
    };

    final recentItems = switch (recentAsync) {
      AsyncData(:final value) => value.items,
      _ => const <GalleryItem>[],
    };

    final videoEntries = <({int index, GalleryItem item})>[
      for (var i = 0; i < recentItems.length; i++)
        if (recentItems[i].isVideo) (index: i, item: recentItems[i]),
    ];

    final greeting = _greeting(DateTime.now().hour);

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: AppColors.accent,
          backgroundColor: AppColors.surface,
          onRefresh: () async {
            await ref.read(librarySyncProvider).syncForRefresh();
            ref.invalidate(recentPageProvider);
            ref.invalidate(albumsProvider);
            ref.invalidate(timelineProvider);
            ref.invalidate(cacheUsageProvider);
            try {
              await ref.read(recentPageProvider.future);
            } catch (_) {
              // error state is rendered by the section itself
            }
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 110),
                sliver: SliverList.list(
                  children: [
                    Text(
                      greeting,
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        letterSpacing: -0.6,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    timelineAsync.when(
                      data: (timeline) => Text(
                        '${timeline.totalCount} items',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.muted,
                        ),
                      ),
                      loading: () => const Text(
                        'Loading...',
                        style: TextStyle(fontSize: 13, color: AppColors.muted),
                      ),
                      error: (_, _) => const SizedBox.shrink(),
                    ),
                    const SizedBox(height: 24),
                    _Section(
                      title: 'Recent',
                      onSeeAll: () =>
                          ref.read(shellTabProvider.notifier).select(1),
                      child: recentAsync.when(
                        data: (page) {
                          if (page.items.isEmpty) {
                            return const _EmptyMessage('No photos yet');
                          }
                          final entries = <({int index, GalleryItem item})>[
                            for (
                              var i = 0;
                              i < page.items.length && i < 12;
                              i++
                            )
                              (index: i, item: page.items[i]),
                          ];
                          return _Strip(
                            entries: entries,
                            session: session,
                            thumbBuilder: thumbBuilder,
                            onTap: (index) =>
                                openMainViewer(context, ref, index),
                          );
                        },
                        loading: () => const _LoadingStrip(
                          height: 132,
                          width: 132,
                          radius: 16,
                        ),
                        error: (_, _) => _ErrorRetry(
                          message: 'Could not load recent photos',
                          onRetry: () => ref.invalidate(recentPageProvider),
                        ),
                      ),
                    ),
                    if (videoEntries.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      _Section(
                        title: 'Videos',
                        child: _Strip(
                          entries: videoEntries.take(12).toList(),
                          session: session,
                          thumbBuilder: thumbBuilder,
                          onTap: (index) => openMainViewer(context, ref, index),
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    _Section(
                      title: 'Albums',
                      onSeeAll: () =>
                          ref.read(shellTabProvider.notifier).select(2),
                      child: albumsAsync.when(
                        data: (folders) {
                          if (folders.isEmpty) {
                            return const _EmptyMessage('No albums yet');
                          }
                          return SizedBox(
                            height: 170,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: folders.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 12),
                              itemBuilder: (context, i) {
                                final folder = folders[i];
                                return _AlbumCard(
                                  folder: folder,
                                  session: session,
                                  thumbBuilder: thumbBuilder,
                                  onTap: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) =>
                                            AlbumScreen(folder: folder),
                                      ),
                                    );
                                  },
                                );
                              },
                            ),
                          );
                        },
                        loading: () => const _LoadingStrip(
                          height: 170,
                          width: 130,
                          radius: 20,
                          boxHeight: 130,
                        ),
                        error: (_, _) => _ErrorRetry(
                          message: 'Could not load albums',
                          onRetry: () => ref.invalidate(albumsProvider),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    _StorageCard(
                      cacheAsync: cacheAsync,
                      onTap: () =>
                          ref.read(shellTabProvider.notifier).select(4),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.onSeeAll});

  final String title;
  final Widget child;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text,
                ),
              ),
            ),
            if (onSeeAll != null)
              TextButton(
                onPressed: onSeeAll,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.accent,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: const Size(48, 48),
                ),
                child: const Text('See all'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip({
    required this.entries,
    required this.session,
    required this.thumbBuilder,
    required this.onTap,
  });

  final List<({int index, GalleryItem item})> entries;
  final ImageSession? session;
  final Widget Function(BuildContext, String url, {required bool isVideo})
  thumbBuilder;
  final void Function(int index) onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 132,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final entry = entries[i];
          final item = entry.item;
          return Semantics(
            button: true,
            label: item.isVideo ? 'Video ${item.name}' : 'Photo ${item.name}',
            excludeSemantics: true,
            child: GestureDetector(
              onTap: () => onTap(entry.index),
              child: SizedBox(
                width: 132,
                height: 132,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (session != null)
                        thumbBuilder(
                          context,
                          session!.thumbnailUrl(item),
                          isVideo: item.isVideo,
                        )
                      else
                        const ColoredBox(color: AppColors.surface2),
                      if (item.isVideo)
                        Positioned(
                          left: 8,
                          bottom: 8,
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: const Icon(
                              Icons.play_arrow,
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({
    required this.folder,
    required this.session,
    required this.thumbBuilder,
    required this.onTap,
  });

  final GalleryFolder folder;
  final ImageSession? session;
  final Widget Function(BuildContext, String url, {required bool isVideo})
  thumbBuilder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hasCover = folder.coverMsgId > 0 && session != null;

    return Semantics(
      button: true,
      label: 'Album ${folder.name}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 130,
          height: 170,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 130,
                height: 130,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: hasCover
                      ? thumbBuilder(
                          context,
                          session!.coverUrl(folder),
                          isVideo: false,
                        )
                      : const ColoredBox(
                          color: AppColors.surface2,
                          child: Center(
                            child: Icon(
                              Icons.photo_album_outlined,
                              color: AppColors.muted,
                              size: 32,
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                albumTitle(folder),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  color: AppColors.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${folder.itemCount} items',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StorageCard extends StatelessWidget {
  const _StorageCard({required this.cacheAsync, required this.onTap});

  final AsyncValue<CacheUsage> cacheAsync;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final subtitle = cacheAsync.when(
      data: (u) => '${u.label} · ${u.entries} entries',
      loading: () => 'Loading...',
      error: (_, _) => 'Unavailable',
    );

    final progress = switch (cacheAsync) {
      AsyncData(:final value) when value.maxBytes > 0 =>
        (value.usedBytes / value.maxBytes).clamp(0.0, 1.0),
      _ => 0.0,
    };

    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Thumbnail cache',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text,
                      ),
                    ),
                  ),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                  backgroundColor: AppColors.surface2,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    AppColors.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadingStrip extends StatelessWidget {
  const _LoadingStrip({
    required this.height,
    required this.width,
    required this.radius,
    this.boxHeight,
  });

  final double height;
  final double width;
  final double radius;
  final double? boxHeight;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 4,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, _) => Align(
          alignment: Alignment.topLeft,
          child: Container(
            width: width,
            height: boxHeight ?? height,
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(radius),
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorRetry extends StatelessWidget {
  const _ErrorRetry({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            message,
            style: const TextStyle(fontSize: 13, color: AppColors.muted),
          ),
        ),
        TextButton(
          onPressed: onRetry,
          style: TextButton.styleFrom(foregroundColor: AppColors.accent),
          child: const Text('Retry'),
        ),
      ],
    );
  }
}

class _EmptyMessage extends StatelessWidget {
  const _EmptyMessage(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Text(
      message,
      style: const TextStyle(fontSize: 13, color: AppColors.muted),
    );
  }
}
