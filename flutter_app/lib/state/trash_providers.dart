import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/trash.dart';
import 'files_providers.dart';
import 'gallery_providers.dart';
import 'home_providers.dart';
import 'sync_controller.dart';

/// Overridden with the BridgeClient in main, like the other API providers.
final trashApiProvider = Provider<TrashApi>(
  (ref) => throw UnimplementedError('override in main'),
);

/// Current Trash contents for the active drive (pure local read).
final trashItemsProvider = FutureProvider.autoDispose<List<TrashEntry>>(
  (ref) => ref.watch(trashApiProvider).listTrash(),
  retry: (retryCount, error) => null,
);

/// Coordinates Trash mutations and refreshes affected library providers.
class TrashActions {
  final Ref _ref;

  const TrashActions(this._ref);

  Future<int> moveToTrash({
    List<int> fileIds = const [],
    List<String> folderIds = const [],
  }) async {
    final count = await _ref
        .read(trashApiProvider)
        .moveToTrash(fileIds: fileIds, folderIds: folderIds);
    _refreshAll();
    return count;
  }

  Future<void> restore(String objectId) async {
    await _ref.read(trashApiProvider).restoreFromTrash(objectId);
    _refreshAll();
  }

  Future<void> purge(String objectId) async {
    await _ref.read(trashApiProvider).purgeFromTrash(objectId);
    if (!_ref.mounted) return;
    _ref.invalidate(trashItemsProvider);
  }

  Future<int> emptyTrash() async {
    final purged = await _ref.read(trashApiProvider).emptyTrash();
    if (!_ref.mounted) return purged;
    _ref.invalidate(trashItemsProvider);
    return purged;
  }

  void _refreshAll() {
    if (!_ref.mounted) return;
    _ref.invalidate(trashItemsProvider);
    _ref.invalidate(folderContentsProvider);
    _ref.invalidate(albumsProvider);
    _ref.invalidate(recentPageProvider);
    _ref.invalidate(timelineProvider);
    _ref.read(libraryVersionProvider.notifier).bump();
  }
}

final trashActionsProvider = Provider<TrashActions>(TrashActions.new);
