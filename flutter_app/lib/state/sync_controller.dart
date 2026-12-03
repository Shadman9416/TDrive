import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import 'files_providers.dart';
import 'gallery_providers.dart';
import 'home_providers.dart';

/// Overridden with the BridgeClient in main, like the other API providers.
final syncApiProvider = Provider<SyncApi>(
  (ref) => throw UnimplementedError('override in main'),
);

/// Bumps after every successful sync so screens that hold their own copy of
/// the library (the Photos grid) can reload.
class LibraryVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final libraryVersionProvider = NotifierProvider<LibraryVersion, int>(
  LibraryVersion.new,
);

/// Pulls new photos, videos and albums from Telegram into the local library,
/// then refreshes everything that shows them. Overlapping calls share one run.
class LibrarySync {
  final Ref _ref;
  Future<bool>? _running;

  LibrarySync(this._ref);

  /// True when new data was pulled and the screens were refreshed. Failures
  /// (offline, Telegram busy) are not errors: the screens keep what they have.
  Future<bool> sync() =>
      _running ??= _run().whenComplete(() => _running = null);

  Future<bool> _run() async {
    try {
      await _ref
          .read(syncApiProvider)
          .syncNow()
          .timeout(const Duration(seconds: 60));
    } catch (_) {
      return false;
    }
    if (!_ref.mounted) return false;
    _ref.invalidate(albumsProvider);
    _ref.invalidate(recentPageProvider);
    _ref.invalidate(timelineProvider);
    _ref.invalidate(folderContentsProvider);
    _ref.read(libraryVersionProvider.notifier).bump();
    return true;
  }

  /// For pull-to-refresh: waits for the sync but only briefly, so a slow
  /// Telegram never leaves the spinner hanging. The sync keeps running and
  /// refreshes the screens itself when it finishes.
  Future<void> syncForRefresh() async {
    try {
      await sync().timeout(const Duration(seconds: 15));
    } catch (_) {}
  }

  /// Stops background syncing; best effort.
  Future<void> pause() async {
    try {
      await _ref.read(syncApiProvider).pauseSync();
    } catch (_) {}
  }
}

final librarySyncProvider = Provider<LibrarySync>(LibrarySync.new);
