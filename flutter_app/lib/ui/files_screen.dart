import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/files.dart';
import '../models/images.dart';
import '../state/files_providers.dart';
import '../state/gallery_providers.dart';
import '../state/sync_controller.dart';
import '../state/gallery_source.dart';
import '../state/trash_providers.dart';
import '../state/upload_controller.dart';
import 'file_details_sheet.dart';
import 'file_row.dart';
import 'theme.dart';
import 'trash_screen.dart';
import 'upload_sheets.dart';
import 'viewer_screen.dart';

/// Opens [file] in the full-screen media viewer when it is a photo or video,
/// allowing the user to swipe through media in [siblings], or opens the file
/// details sheet otherwise.
Future<void> openFileOrViewer(
  BuildContext context,
  WidgetRef ref,
  DriveFile file,
  List<DriveFile> siblings,
) async {
  if (!file.isPhoto && !file.isVideo) {
    await showFileDetailsSheet(context, file);
    return;
  }

  final media = siblings.where((f) => f.isPhoto || f.isVideo).toList();
  final index = media.indexWhere((f) => f.msgId == file.msgId);
  if (index < 0) {
    await showFileDetailsSheet(context, file);
    return;
  }

  var session = ref.read(imageSessionProvider).value;
  if (session == null) {
    try {
      session = await ref.read(imageSessionProvider.future);
    } catch (_) {
      if (context.mounted) {
        await showFileDetailsSheet(context, file);
      }
      return;
    }
  }
  if (!context.mounted) return;

  final source = GallerySource.fromItems(
    media.map((f) => f.toGalleryItem()).toList(),
  );
  try {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (viewerContext) => ViewerScreen(
          source: source,
          session: session!,
          initialIndex: index,
          onInfo: (item) async {
            final target = media.firstWhere(
              (m) => m.msgId == item.msgId,
              orElse: () => file,
            );
            final trashed = await showFileDetailsSheet(viewerContext, target);
            if (trashed == true && viewerContext.mounted) {
              Navigator.of(viewerContext).pop();
            }
          },
        ),
      ),
    );
  } finally {
    source.dispose();
  }
}

/// File manager tab displaying folders and files with breadcrumb navigation,
/// long-press multi-select, and Trash access.
class FilesScreen extends ConsumerStatefulWidget {
  final void Function(DriveFile file)? onFileTap;

  const FilesScreen({super.key, this.onFileTap});

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  final Set<int> _selectedFileIds = {};
  final Set<String> _selectedFolderIds = {};
  bool _trashing = false;

  bool get _selecting =>
      _selectedFileIds.isNotEmpty || _selectedFolderIds.isNotEmpty;

  int get _selectedCount => _selectedFileIds.length + _selectedFolderIds.length;

  void _clearSelection() {
    if (!_selecting) return;
    setState(() {
      _selectedFileIds.clear();
      _selectedFolderIds.clear();
    });
  }

  void _toggleFile(int msgId) {
    setState(() {
      if (!_selectedFileIds.remove(msgId)) {
        _selectedFileIds.add(msgId);
      }
    });
  }

  void _toggleFolder(String folderId) {
    setState(() {
      if (!_selectedFolderIds.remove(folderId)) {
        _selectedFolderIds.add(folderId);
      }
    });
  }

  void _selectAll(DriveContents data) {
    setState(() {
      for (final f in data.folders) {
        _selectedFolderIds.add(f.id);
      }
      for (final f in data.files) {
        _selectedFileIds.add(f.msgId);
      }
    });
  }

  Future<void> _trashSelected() async {
    if (!_selecting || _trashing) return;
    final fileIds = _selectedFileIds.toList();
    final folderIds = _selectedFolderIds.toList();
    setState(() => _trashing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final count = await ref
          .read(trashActionsProvider)
          .moveToTrash(fileIds: fileIds, folderIds: folderIds);
      if (!mounted) return;
      setState(() {
        _selectedFileIds.clear();
        _selectedFolderIds.clear();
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

  Future<void> _onUploadPressed({
    required String parentId,
    required String destName,
    required List<DriveFolder> existingFolders,
  }) async {
    final upload = ref.read(uploadControllerProvider);
    if (upload.isRunning) {
      await showUploadSummarySheet(
        context,
        upload: upload,
        onCancel: () => ref.read(uploadControllerProvider.notifier).cancel(),
      );
      return;
    }

    final choice = await showUploadMenuSheet(
      context,
      destinationName: destName,
    );
    if (choice == null || !mounted) return;

    final platform = ref.read(mobileUploadPlatformProvider);
    final messenger = ScaffoldMessenger.of(context);

    if (choice == UploadChoice.files) {
      final paths = await platform.pickFiles();
      if (paths.isEmpty || !mounted) return;
      await ref
          .read(uploadControllerProvider.notifier)
          .startFiles(paths, parentId: parentId, destName: destName);
      return;
    }

    final pickedFolder = await platform.pickFolder();
    if (pickedFolder == null || pickedFolder.isEmpty || !mounted) return;

    try {
      final plan =
          await platform.scanPickedFolder(pickedFolder) ??
          await ref
              .read(uploadsApiProvider)
              .planFolderUpload(pickedFolder.path!);
      if (!mounted) return;
      final collides = existingFolders.any(
        (f) => f.name.toLowerCase() == plan.name.toLowerCase(),
      );
      final decision = await showFolderScanSheet(
        context,
        plan: plan,
        destinationName: destName,
        folderAlreadyExists: collides,
      );
      if (decision == null || !mounted) return;
      await ref
          .read(uploadControllerProvider.notifier)
          .startFolder(
            pickedFolder,
            folderName: plan.name,
            parentId: parentId,
            destName: destName,
            conflict: decision.conflictPolicy,
            totalFiles: plan.files,
            skipped: plan.skippedCount,
            expectedBytes: plan.bytes,
          );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e is BridgeException ? e.message : 'Could not scan folder',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = ref.watch(folderPathProvider);
    final parentId = currentParentId(path);
    final destName = path.isEmpty ? 'All files' : path.last.name;
    final contents = ref.watch(sortedFolderContentsProvider(parentId));
    final sessionAsync = ref.watch(imageSessionProvider);
    final thumbBuilder = ref.watch(thumbnailBuilderProvider);
    final mode = ref.watch(filesViewModeProvider);
    final trashCount = ref.watch(trashItemsProvider).asData?.value.length ?? 0;
    final upload = ref.watch(uploadControllerProvider);

    final session = switch (sessionAsync) {
      AsyncData(:final value) => value,
      _ => null,
    };

    return Scaffold(
      floatingActionButton: _selecting
          ? null
          : Padding(
              padding: const EdgeInsets.only(bottom: 78),
              child: FloatingActionButton(
                tooltip: 'Upload',
                backgroundColor: AppColors.accent,
                foregroundColor: Colors.white,
                onPressed: () => _onUploadPressed(
                  parentId: parentId,
                  destName: destName,
                  existingFolders: contents.asData?.value.folders ?? const [],
                ),
                child: const Icon(Icons.add_rounded, size: 28),
              ),
            ),
      appBar: _selecting
          ? AppBar(
              backgroundColor: AppColors.surface,
              leading: IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Clear selection',
                onPressed: _clearSelection,
              ),
              title: Text(
                '$_selectedCount selected',
                style: const TextStyle(fontSize: 20),
              ),
              actions: [
                if (contents.asData?.value != null)
                  IconButton(
                    icon: const Icon(Icons.done_all_rounded),
                    tooltip: 'Select all',
                    onPressed: () => _selectAll(contents.asData!.value),
                  ),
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
          : AppBar(
              title: const Text('Files'),
              actions: [
                IconButton(
                  icon: Badge(
                    isLabelVisible: trashCount > 0,
                    label: Text('$trashCount'),
                    backgroundColor: AppColors.accent,
                    child: const Icon(Icons.delete_outline_rounded),
                  ),
                  tooltip: 'Trash',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const TrashScreen(),
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(
                    mode == FilesViewMode.list
                        ? Icons.grid_view_rounded
                        : Icons.view_list_rounded,
                  ),
                  tooltip: mode == FilesViewMode.list
                      ? 'Gallery view'
                      : 'List view',
                  onPressed: () => ref
                      .read(filesViewModeProvider.notifier)
                      .set(
                        mode == FilesViewMode.list
                            ? FilesViewMode.gallery
                            : FilesViewMode.list,
                      ),
                ),
                IconButton(
                  icon: const Icon(Icons.sort_rounded),
                  tooltip: 'Sort',
                  onPressed: () => _showSortSheet(context),
                ),
              ],
            ),
      body: Column(
        children: [
          _BreadcrumbBar(path: path, onNavigate: _clearSelection),
          UploadProgressBanner(
            upload: upload,
            onCancel: () =>
                ref.read(uploadControllerProvider.notifier).cancel(),
            onDismiss: () =>
                ref.read(uploadControllerProvider.notifier).dismiss(),
            onTap: () => showUploadSummarySheet(
              context,
              upload: upload,
              onCancel: () =>
                  ref.read(uploadControllerProvider.notifier).cancel(),
            ),
          ),
          Expanded(
            child: PopScope(
              canPop: !_selecting && path.isEmpty,
              onPopInvokedWithResult: (didPop, _) {
                if (didPop) return;
                if (_selecting) {
                  _clearSelection();
                  return;
                }
                ref.read(folderPathProvider.notifier).pop();
              },
              child: contents.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          e is BridgeException ? e.message : e.toString(),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: () =>
                              ref.invalidate(folderContentsProvider(parentId)),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
                data: (data) => _FolderContentsView(
                  mode: mode,
                  parentId: parentId,
                  contents: data,
                  session: session,
                  thumbBuilder: thumbBuilder,
                  onFileTap: widget.onFileTap,
                  selectionMode: _selecting,
                  selectedFileIds: _selectedFileIds,
                  selectedFolderIds: _selectedFolderIds,
                  onToggleFile: _toggleFile,
                  onToggleFolder: _toggleFolder,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showSortSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface2,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const _SortSheet(),
    );
  }
}

class _BreadcrumbBar extends ConsumerWidget {
  final List<PathEntry> path;
  final VoidCallback? onNavigate;

  const _BreadcrumbBar({required this.path, this.onNavigate});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(folderPathProvider.notifier);

    return SizedBox(
      height: 48,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            _CrumbButton(
              label: 'All files',
              isCurrent: path.isEmpty,
              onTap: path.isEmpty
                  ? null
                  : () {
                      onNavigate?.call();
                      notifier.reset();
                    },
            ),
            for (var i = 0; i < path.length; i++) ...[
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 2),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: AppColors.muted,
                ),
              ),
              _CrumbButton(
                label: path[i].name,
                isCurrent: i == path.length - 1,
                onTap: i == path.length - 1
                    ? null
                    : () {
                        onNavigate?.call();
                        notifier.popTo(i);
                      },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CrumbButton extends StatelessWidget {
  final String label;
  final bool isCurrent;
  final VoidCallback? onTap;

  const _CrumbButton({
    required this.label,
    required this.isCurrent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                color: isCurrent ? AppColors.text : AppColors.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FolderContentsView extends ConsumerWidget {
  final String parentId;
  final DriveContents contents;
  final ImageSession? session;
  final ThumbnailBuilder thumbBuilder;
  final void Function(DriveFile file)? onFileTap;
  final FilesViewMode mode;
  final bool selectionMode;
  final Set<int> selectedFileIds;
  final Set<String> selectedFolderIds;
  final void Function(int msgId) onToggleFile;
  final void Function(String folderId) onToggleFolder;

  const _FolderContentsView({
    required this.mode,
    required this.parentId,
    required this.contents,
    required this.session,
    required this.thumbBuilder,
    required this.onFileTap,
    required this.selectionMode,
    required this.selectedFileIds,
    required this.selectedFolderIds,
    required this.onToggleFile,
    required this.onToggleFolder,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folderCount = contents.folders.length;
    final totalCount = folderCount + contents.files.length;

    return RefreshIndicator(
      onRefresh: () async {
        await ref.read(librarySyncProvider).syncForRefresh();
        ref.invalidate(folderContentsProvider(parentId));
        try {
          await ref.read(folderContentsProvider(parentId).future);
        } catch (_) {
          // error state is rendered by the screen itself
        }
      },
      child: totalCount == 0
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 120),
              children: const [
                SizedBox(height: 160),
                Center(
                  child: Text(
                    'This folder is empty',
                    style: TextStyle(color: AppColors.muted),
                  ),
                ),
              ],
            )
          : mode == FilesViewMode.gallery
          ? GridView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 120),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
              ),
              itemCount: totalCount,
              itemBuilder: (context, index) {
                if (index < folderCount) {
                  final folder = contents.folders[index];
                  final selected = selectedFolderIds.contains(folder.id);
                  return _GridTile(
                    label: folder.name,
                    semantics: 'Folder ${folder.name}',
                    selectionMode: selectionMode,
                    selected: selected,
                    onLongPress: () => onToggleFolder(folder.id),
                    onTap: () {
                      if (selectionMode) {
                        onToggleFolder(folder.id);
                      } else {
                        ref
                            .read(folderPathProvider.notifier)
                            .push(folder.id, folder.name);
                      }
                    },
                    child: const Icon(
                      Icons.folder_rounded,
                      size: 44,
                      color: AppColors.accent,
                    ),
                  );
                }
                final file = contents.files[index - folderCount];
                final selected = selectedFileIds.contains(file.msgId);
                final isMedia = file.isPhoto || file.isVideo;
                void open() {
                  if (selectionMode) {
                    onToggleFile(file.msgId);
                  } else if (onFileTap != null) {
                    onFileTap!(file);
                  } else {
                    openFileOrViewer(context, ref, file, contents.files);
                  }
                }

                if (isMedia && session != null) {
                  return _GridTile(
                    semantics:
                        '${file.isVideo ? 'Video' : 'Photo'} ${file.name}',
                    selectionMode: selectionMode,
                    selected: selected,
                    onLongPress: () => onToggleFile(file.msgId),
                    onTap: open,
                    badge: file.isVideo
                        ? const Icon(
                            Icons.play_arrow_rounded,
                            size: 16,
                            color: Colors.white,
                          )
                        : null,
                    child: SizedBox.expand(
                      child: thumbBuilder(
                        context,
                        session!.thumbnailUrlFor(file.msgId, file.revision),
                        isVideo: file.isVideo,
                      ),
                    ),
                  );
                }
                return _GridTile(
                  label: file.name,
                  semantics: file.name,
                  selectionMode: selectionMode,
                  selected: selected,
                  onLongPress: () => onToggleFile(file.msgId),
                  onTap: open,
                  child: Icon(
                    fileIconFor(file.extension),
                    size: 40,
                    color: AppColors.muted,
                  ),
                );
              },
            )
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 120),
              itemCount: totalCount,
              itemBuilder: (context, index) {
                final Widget row;
                if (index < folderCount) {
                  final folder = contents.folders[index];
                  final selected = selectedFolderIds.contains(folder.id);
                  row = FileRow(
                    title: folder.name,
                    subtitle: 'Folder',
                    selectionMode: selectionMode,
                    selected: selected,
                    leading: const Icon(
                      Icons.folder_rounded,
                      color: AppColors.accent,
                    ),
                    trailing: const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.muted,
                    ),
                    onLongPress: () => onToggleFolder(folder.id),
                    onTap: () {
                      if (selectionMode) {
                        onToggleFolder(folder.id);
                      } else {
                        ref
                            .read(folderPathProvider.notifier)
                            .push(folder.id, folder.name);
                      }
                    },
                  );
                } else {
                  final file = contents.files[index - folderCount];
                  final selected = selectedFileIds.contains(file.msgId);
                  final showThumb =
                      (file.isPhoto || file.isVideo) && session != null;
                  row = FileRow(
                    title: file.name,
                    subtitle:
                        '${formatBytes(file.displaySize)} · ${formatDate(file.uploadTime)}',
                    selectionMode: selectionMode,
                    selected: selected,
                    leading: showThumb
                        ? SizedBox.expand(
                            child: thumbBuilder(
                              context,
                              session!.thumbnailUrlFor(
                                file.msgId,
                                file.revision,
                              ),
                              isVideo: file.isVideo,
                            ),
                          )
                        : Icon(
                            fileIconFor(file.extension),
                            color: AppColors.muted,
                          ),
                    trailing: file.encrypted
                        ? const Icon(
                            Icons.lock_rounded,
                            size: 18,
                            color: AppColors.muted,
                          )
                        : null,
                    onLongPress: () => onToggleFile(file.msgId),
                    onTap: () {
                      if (selectionMode) {
                        onToggleFile(file.msgId);
                      } else if (onFileTap != null) {
                        onFileTap!(file);
                      } else {
                        openFileOrViewer(context, ref, file, contents.files);
                      }
                    },
                  );
                }

                return Padding(
                  padding: EdgeInsets.only(
                    bottom: index < totalCount - 1 ? 10 : 0,
                  ),
                  child: row,
                );
              },
            ),
    );
  }
}

class _SortSheet extends ConsumerWidget {
  const _SortSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = ref.watch(fileSortProvider);
    final notifier = ref.read(fileSortProvider.notifier);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Sort by',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.text,
              ),
            ),
            const SizedBox(height: 12),
            _SortKeyRow(
              label: 'Name',
              selected: sort.key == FileSortKey.name,
              onTap: () {
                notifier.set(sort.copyWith(key: FileSortKey.name));
                Navigator.of(context).pop();
              },
            ),
            _SortKeyRow(
              label: 'Date',
              selected: sort.key == FileSortKey.date,
              onTap: () {
                notifier.set(sort.copyWith(key: FileSortKey.date));
                Navigator.of(context).pop();
              },
            ),
            _SortKeyRow(
              label: 'Size',
              selected: sort.key == FileSortKey.size,
              onTap: () {
                notifier.set(sort.copyWith(key: FileSortKey.size));
                Navigator.of(context).pop();
              },
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment<bool>(value: true, label: Text('Ascending')),
                ButtonSegment<bool>(value: false, label: Text('Descending')),
              ],
              selected: {sort.ascending},
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) {
                  notifier.set(sort.copyWith(ascending: selection.first));
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SortKeyRow extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SortKeyRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: selected ? AppColors.accent : AppColors.muted,
                ),
                const SizedBox(width: 12),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: AppColors.text,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One square cell of the gallery view: a thumbnail or an icon, with an
/// optional name underneath for items that have no picture.
class _GridTile extends StatelessWidget {
  final Widget child;
  final String? label;
  final String semantics;
  final Widget? badge;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selectionMode;
  final bool selected;

  const _GridTile({
    required this.child,
    required this.semantics,
    required this.onTap,
    this.onLongPress,
    this.selectionMode = false,
    this.selected = false,
    this.label,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selectionMode ? selected : null,
      label: semantics,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: AppColors.surface),
              if (label == null) child else Center(child: child),
              if (selected)
                ColoredBox(color: AppColors.accent.withValues(alpha: 0.24)),
              if (selectionMode)
                Positioned(
                  top: 6,
                  left: 6,
                  child: Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color: selected ? AppColors.accent : Colors.white70,
                  ),
                ),
              if (label != null)
                Positioned(
                  left: 6,
                  right: 6,
                  bottom: 6,
                  child: Text(
                    label!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12, color: AppColors.text),
                  ),
                ),
              if (badge != null)
                Positioned(
                  left: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: badge,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
