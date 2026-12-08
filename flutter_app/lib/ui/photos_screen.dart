import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/files.dart';
import '../models/gallery.dart';
import '../models/images.dart';
import '../state/gallery_providers.dart';
import '../state/sync_controller.dart';
import '../state/gallery_source.dart';
import '../state/trash_providers.dart';
import 'file_details_sheet.dart';
import 'media_grid.dart';
import 'theme.dart';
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
  final Set<int> _selectedIds = {};
  bool _trashing = false;

  void _toggleSelected(int msgId) {
    setState(() {
      if (!_selectedIds.remove(msgId)) {
        _selectedIds.add(msgId);
      }
    });
  }

  Future<void> _trashSelected() async {
    if (_selectedIds.isEmpty || _trashing) return;
    final ids = _selectedIds.toList();
    setState(() => _trashing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final count = await ref
          .read(trashActionsProvider)
          .moveToTrash(fileIds: ids);
      if (!mounted) return;
      setState(() {
        _selectedIds.clear();
        _trashing = false;
      });
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Moved $count ${count == 1 ? 'item' : 'items'} to Trash',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _trashing = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e is BridgeException
                ? e.message
                : 'Could not move items to Trash',
          ),
        ),
      );
    }
  }

  DriveFile _toDriveFile(GalleryItem item) => DriveFile(
    msgId: item.msgId,
    name: item.name,
    size: item.size,
    parentId: item.parentId,
    uploadTime: DateTime.fromMillisecondsSinceEpoch(
      item.uploadTime * 1000,
      isUtc: true,
    ),
    encrypted: item.encrypted,
    plaintextSize: item.plaintextSize,
    revision: item.revision,
  );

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
          selectedMsgIds: _selectedIds,
          onReload: _load,
          onLongPress: (_, item) => _toggleSelected(item.msgId),
          onTap: (index, item) {
            if (_selectedIds.isNotEmpty) {
              _toggleSelected(item.msgId);
              return;
            }
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (viewerContext) => ViewerScreen(
                  source: _source!,
                  session: s,
                  initialIndex: index,
                  onInfo: (viewed) async {
                    final trashed = await showFileDetailsSheet(
                      viewerContext,
                      _toDriveFile(viewed),
                    );
                    if (trashed == true && viewerContext.mounted) {
                      Navigator.of(viewerContext).pop();
                    }
                  },
                ),
              ),
            );
          },
        ),
      );
    }
    final selecting = _selectedIds.isNotEmpty;
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selecting) {
          setState(() => _selectedIds.clear());
        }
      },
      child: Scaffold(
        appBar: selecting
            ? AppBar(
                backgroundColor: AppColors.surface,
                leading: IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Clear selection',
                  onPressed: () => setState(() => _selectedIds.clear()),
                ),
                title: Text(
                  '${_selectedIds.length} selected',
                  style: const TextStyle(fontSize: 20),
                ),
                actions: [
                  IconButton(
                    icon: _trashing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(
                            Icons.delete_outline_rounded,
                            color: AppColors.danger,
                          ),
                    tooltip: 'Move to Trash',
                    onPressed: _trashing ? null : _trashSelected,
                  ),
                ],
              )
            : AppBar(title: const Text('Photos')),
        body: body,
      ),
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
