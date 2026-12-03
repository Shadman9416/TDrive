import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/gallery.dart';
import '../state/gallery_providers.dart';
import 'album_screen.dart';
import 'theme.dart';

String albumTitle(GalleryFolder f) => f.name.isEmpty ? 'All photos' : f.name;

class AlbumsScreen extends ConsumerWidget {
  const AlbumsScreen({super.key});

  static const _coverHeights = [190.0, 140.0, 170.0, 130.0];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albums = ref.watch(albumsProvider);
    final session = ref.watch(imageSessionProvider);
    final thumb = ref.watch(thumbnailBuilderProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Albums')),
      body: albums.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(e is BridgeException ? e.message : e.toString()),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => ref.invalidate(albumsProvider),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
        data: (list) {
          if (list.isEmpty) {
            return const Center(child: Text('No albums yet'));
          }

          final left = <Widget>[];
          final right = <Widget>[];
          for (var i = 0; i < list.length; i++) {
            final f = list[i];
            final column = i.isEven ? left : right;
            if (column.isNotEmpty) {
              column.add(const SizedBox(height: 16));
            }
            column.add(
              _AlbumCard(
                folder: f,
                coverHeight: _coverHeights[i % _coverHeights.length],
                cover: session.maybeWhen(
                  data: (s) => f.coverMsgId > 0
                      ? thumb(context, s.coverUrl(f), isVideo: false)
                      : const _NoCover(),
                  orElse: () => const _NoCover(),
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => AlbumScreen(folder: f),
                  ),
                ),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(albumsProvider);
              try {
                await ref.read(albumsProvider.future);
              } catch (_) {
                // error state is rendered by the screen itself
              }
            },
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 110),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: left,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: right,
                    ),
                  ),
                ],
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
    required this.coverHeight,
    required this.cover,
    required this.onTap,
  });

  final GalleryFolder folder;
  final double coverHeight;
  final Widget cover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: SizedBox(
              height: coverHeight,
              width: double.infinity,
              child: cover,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            albumTitle(folder),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.text,
            ),
          ),
          Text(
            '${folder.itemCount} items',
            style: const TextStyle(fontSize: 12, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}

class _NoCover extends StatelessWidget {
  const _NoCover();

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: AppColors.surface2,
    child: Center(
      child: Icon(Icons.photo_album_outlined, color: AppColors.muted),
    ),
  );
}
