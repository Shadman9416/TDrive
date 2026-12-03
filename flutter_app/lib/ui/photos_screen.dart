import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/images.dart';
import '../state/gallery_providers.dart';
import '../state/sync_controller.dart';
import '../state/gallery_source.dart';
import 'media_grid.dart';
import 'viewer_screen.dart';

/// Opens the viewer over the whole main timeline at [index].
Future<void> openMainViewer(
  BuildContext context,
  WidgetRef ref,
  int index,
) async {
  final api = ref.read(galleryApiProvider);
  final messenger = ScaffoldMessenger.of(context);
  final GallerySource source;
  final ImageSession session;
  try {
    session = await ref.read(imageSessionProvider.future);
    final tl = await api.timeline();
    source = GallerySource(
      timeline: tl,
      loadPage: (cursor, limit) => api.page(cursor: cursor, limit: limit),
    );
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(e is BridgeException ? e.message : 'Could not open'),
      ),
    );
    return;
  }
  if (!context.mounted) {
    source.dispose();
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          ViewerScreen(source: source, session: session, initialIndex: index),
    ),
  );
  source.dispose();
}

class PhotosScreen extends ConsumerStatefulWidget {
  const PhotosScreen({super.key});

  @override
  ConsumerState<PhotosScreen> createState() => _PhotosScreenState();
}

class _PhotosScreenState extends ConsumerState<PhotosScreen> {
  GallerySource? _source;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final api = ref.read(galleryApiProvider);
    try {
      final tl = await api.timeline();
      if (!mounted) return;
      final current = _source?.timeline;
      if (silent &&
          current != null &&
          current.generation == tl.generation &&
          current.totalCount == tl.totalCount) {
        return; // nothing new: keep the grid and its scroll position
      }
      _source?.dispose();
      setState(() {
        _source = GallerySource(
          timeline: tl,
          loadPage: (cursor, limit) => api.page(cursor: cursor, limit: limit),
        );
        _loading = false;
      });
    } catch (e) {
      if (!mounted || silent) return; // a quiet refresh never replaces the grid
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _source?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // New items arrived: rebuild the grid from the refreshed library.
    ref.listen(libraryVersionProvider, (_, _) => _load(silent: true));
    final session = ref.watch(imageSessionProvider);
    Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      final e = _error;
      body = _Retry(
        message: e is BridgeException ? e.message : e.toString(),
        onRetry: _load,
      );
    } else {
      body = session.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => _Retry(
          message: e is BridgeException ? e.message : e.toString(),
          onRetry: () => ref.invalidate(imageSessionProvider),
        ),
        data: (s) => MediaGrid(
          source: _source!,
          session: s,
          onReload: _load,
          onTap: (index, item) => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ViewerScreen(
                source: _source!,
                session: s,
                initialIndex: index,
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Photos')),
      body: body,
    );
  }
}

class _Retry extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _Retry({required this.message, required this.onRetry});
  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(message),
        const SizedBox(height: 16),
        ElevatedButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    ),
  );
}
