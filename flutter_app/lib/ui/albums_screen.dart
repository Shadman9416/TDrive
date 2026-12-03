import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/gallery.dart';
import '../state/gallery_providers.dart';
import '../state/sync_controller.dart';
import 'album_screen.dart';
import 'theme.dart';

String albumTitle(GalleryFolder f) => f.name.isEmpty ? 'All photos' : f.name;

class AlbumsScreen extends ConsumerWidget {
  const AlbumsScreen({super.key});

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

          return RefreshIndicator(
            onRefresh: () async {
              await ref.read(librarySyncProvider).syncForRefresh();
              ref.invalidate(albumsProvider);
              try {
                await ref.read(albumsProvider.future);
              } catch (_) {
                // error state is rendered by the screen itself
              }
            },
            child: GridView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 120),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 14,
                crossAxisSpacing: 14,
                childAspectRatio: 1,
              ),
              itemCount: list.length,
              itemBuilder: (context, i) {
                final f = list[i];
                return _AlbumCard(
                  folder: f,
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
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Square cover with the name and count laid over a soft bottom fade.
class _AlbumCard extends StatelessWidget {
  const _AlbumCard({
    required this.folder,
    required this.cover,
    required this.onTap,
  });

  final GalleryFolder folder;
  final Widget cover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${albumTitle(folder)}, ${folder.itemCount} items',
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          fit: StackFit.expand,
          children: [
            cover,
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.center,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xCC000000)],
                ),
              ),
            ),
            Positioned(
              left: 14,
              right: 14,
              bottom: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    albumTitle(folder),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${folder.itemCount} items',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xB3FFFFFF),
                    ),
                  ),
                ],
              ),
            ),
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: onTap),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoCover extends StatelessWidget {
  const _NoCover();

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: AppColors.surface2,
    child: Align(
      alignment: Alignment(0, -0.35),
      child: Icon(Icons.photo_album_outlined, size: 40, color: AppColors.muted),
    ),
  );
}
