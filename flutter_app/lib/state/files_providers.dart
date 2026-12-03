import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/bridge_client.dart';
import '../models/files.dart';

/// Overridden with the BridgeClient in main, like the other API providers.
final filesApiProvider = Provider<FilesApi>(
  (ref) => throw UnimplementedError('override in main'),
);

/// Contents of the folder identified by [parentId] (empty string for root).
final folderContentsProvider = FutureProvider.autoDispose
    .family<DriveContents, String>(
      (ref, parentId) => ref.watch(filesApiProvider).folderContents(parentId),
      retry: (retryCount, error) => null,
    );

/// Sort field for file manager listings.
enum FileSortKey { name, date, size }

/// Sort configuration for file manager listings.
class FileSort {
  /// Field to sort files by.
  final FileSortKey key;

  /// Whether sorting is ascending (true) or descending (false).
  final bool ascending;

  /// Creates a [FileSort].
  const FileSort({this.key = FileSortKey.name, this.ascending = true});

  /// Returns a copy with the specified fields replaced.
  FileSort copyWith({FileSortKey? key, bool? ascending}) =>
      FileSort(key: key ?? this.key, ascending: ascending ?? this.ascending);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FileSort && other.key == key && other.ascending == ascending);

  @override
  int get hashCode => Object.hash(key, ascending);
}

/// Manages the active [FileSort] state.
class FileSortNotifier extends Notifier<FileSort> {
  @override
  FileSort build() => const FileSort();

  /// Updates the active sort configuration.
  void set(FileSort s) => state = s;
}

// TODO: persist across launches (needs shared_preferences)
/// Active sort configuration for file manager listings.
final fileSortProvider = NotifierProvider<FileSortNotifier, FileSort>(
  FileSortNotifier.new,
);

/// A single breadcrumb segment in the folder navigation stack.
typedef PathEntry = ({String id, String name});

/// Manages the current folder navigation stack (empty list means root).
class FolderPathNotifier extends Notifier<List<PathEntry>> {
  @override
  List<PathEntry> build() => const [];

  /// Navigates into a child folder with [id] and [name].
  void push(String id, String name) {
    state = [...state, (id: id, name: name)];
  }

  /// Pops the path to [index] inclusive, or clears to root when [index] is -1.
  void popTo(int index) {
    if (index < 0) {
      state = const [];
      return;
    }
    final end = index + 1;
    state = end >= state.length ? List.of(state) : state.sublist(0, end);
  }

  /// Pops the last folder from the path if non-empty.
  void pop() {
    if (state.isEmpty) return;
    state = state.sublist(0, state.length - 1);
  }

  /// Resets navigation back to root.
  void reset() {
    state = const [];
  }
}

/// Current folder navigation stack.
final folderPathProvider =
    NotifierProvider<FolderPathNotifier, List<PathEntry>>(
      FolderPathNotifier.new,
    );

/// Returns the folder ID at the top of [path], or empty string for root.
String currentParentId(List<PathEntry> path) =>
    path.isEmpty ? '' : path.last.id;

/// Returns a sorted copy of [c] according to [s] without mutating [c].
///
/// Folders are always placed before files in UI listings and sorted
/// case-insensitively by name in the direction of [FileSort.ascending].
/// Files are sorted by [FileSort.key] in the direction of [FileSort.ascending],
/// with ties broken by case-insensitive ascending name, then [DriveFile.msgId].
DriveContents sortDriveContents(DriveContents c, FileSort s) {
  final folders = List<DriveFolder>.of(c.folders)
    ..sort((a, b) {
      final cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return s.ascending ? cmp : -cmp;
    });

  final files = List<DriveFile>.of(c.files)
    ..sort((a, b) {
      var cmp = switch (s.key) {
        FileSortKey.name => a.name.toLowerCase().compareTo(
          b.name.toLowerCase(),
        ),
        FileSortKey.date => a.uploadTime.compareTo(b.uploadTime),
        FileSortKey.size => a.displaySize.compareTo(b.displaySize),
      };
      if (!s.ascending) {
        cmp = -cmp;
      }
      if (cmp != 0) return cmp;
      final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (nameCmp != 0) return nameCmp;
      return a.msgId.compareTo(b.msgId);
    });

  return DriveContents(folders: folders, files: files);
}

/// [folderContentsProvider] already sorted by [fileSortProvider]. Sorting runs
/// only when the folder or the sort changes, not on every widget rebuild.
final sortedFolderContentsProvider = Provider.autoDispose
    .family<AsyncValue<DriveContents>, String>((ref, parentId) {
      final sort = ref.watch(fileSortProvider);
      return ref
          .watch(folderContentsProvider(parentId))
          .whenData((c) => sortDriveContents(c, sort));
    });

/// How the Files tab lays out a folder.
enum FilesViewMode { list, gallery }

const _viewModeKey = 'files_view_mode';

/// The chosen [FilesViewMode]; starts as list and restores the saved choice.
class FilesViewModeNotifier extends Notifier<FilesViewMode> {
  bool _touched = false;

  @override
  FilesViewMode build() {
    _restore();
    return FilesViewMode.list;
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_viewModeKey);
      if (!ref.mounted || _touched) return;
      if (saved == FilesViewMode.gallery.name) state = FilesViewMode.gallery;
    } catch (_) {
      // No storage: the choice just won't survive a restart.
    }
  }

  Future<void> set(FilesViewMode mode) async {
    _touched = true;
    state = mode;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_viewModeKey, mode.name);
    } catch (_) {}
  }
}

final filesViewModeProvider =
    NotifierProvider<FilesViewModeNotifier, FilesViewMode>(
      FilesViewModeNotifier.new,
    );
