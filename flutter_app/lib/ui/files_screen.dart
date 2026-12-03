import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/files.dart';
import '../models/images.dart';
import '../state/files_providers.dart';
import '../state/gallery_providers.dart';
import '../state/sync_controller.dart';
import '../state/gallery_source.dart';
import 'file_details_sheet.dart';
import 'file_row.dart';
import 'theme.dart';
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
          onInfo: (item) {
            final target = media.firstWhere(
              (m) => m.msgId == item.msgId,
              orElse: () => file,
            );
            showFileDetailsSheet(viewerContext, target);
          },
        ),
      ),
    );
  } finally {
    source.dispose();
  }
}

/// File manager tab displaying folders and files with breadcrumb navigation.
class FilesScreen extends ConsumerWidget {
  final void Function(DriveFile file)? onFileTap;

  const FilesScreen({super.key, this.onFileTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = ref.watch(folderPathProvider);
    final parentId = currentParentId(path);
    final contents = ref.watch(sortedFolderContentsProvider(parentId));
    final sessionAsync = ref.watch(imageSessionProvider);
    final thumbBuilder = ref.watch(thumbnailBuilderProvider);
    final mode = ref.watch(filesViewModeProvider);

    final session = switch (sessionAsync) {
      AsyncData(:final value) => value,
      _ => null,
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('Files'),
        actions: [
          IconButton(
            icon: Icon(
              mode == FilesViewMode.list
                  ? Icons.grid_view_rounded
                  : Icons.view_list_rounded,
            ),
            tooltip: mode == FilesViewMode.list ? 'Gallery view' : 'List view',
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
          _BreadcrumbBar(path: path),
          Expanded(
            child: PopScope(
              canPop: path.isEmpty,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) {
                  ref.read(folderPathProvider.notifier).pop();
                }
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
                  onFileTap: onFileTap,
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

  const _BreadcrumbBar({required this.path});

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
              onTap: path.isEmpty ? null : notifier.reset,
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
                onTap: i == path.length - 1 ? null : () => notifier.popTo(i),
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

  const _FolderContentsView({
    required this.mode,
    required this.parentId,
    required this.contents,
    required this.session,
    required this.thumbBuilder,
    required this.onFileTap,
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
                  return _GridTile(
                    label: folder.name,
                    semantics: 'Folder ${folder.name}',
                    onTap: () => ref
                        .read(folderPathProvider.notifier)
                        .push(folder.id, folder.name),
                    child: const Icon(
                      Icons.folder_rounded,
                      size: 44,
                      color: AppColors.accent,
                    ),
                  );
                }
                final file = contents.files[index - folderCount];
                final isMedia = file.isPhoto || file.isVideo;
                void open() {
                  if (onFileTap != null) {
                    onFileTap!(file);
                  } else {
                    openFileOrViewer(context, ref, file, contents.files);
                  }
                }

                if (isMedia && session != null) {
                  return _GridTile(
                    semantics:
                        '${file.isVideo ? 'Video' : 'Photo'} ${file.name}',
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
                  row = FileRow(
                    title: folder.name,
                    subtitle: 'Folder',
                    leading: const Icon(
                      Icons.folder_rounded,
                      color: AppColors.accent,
                    ),
                    trailing: const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.muted,
                    ),
                    onTap: () => ref
                        .read(folderPathProvider.notifier)
                        .push(folder.id, folder.name),
                  );
                } else {
                  final file = contents.files[index - folderCount];
                  final showThumb =
                      (file.isPhoto || file.isVideo) && session != null;
                  row = FileRow(
                    title: file.name,
                    subtitle:
                        '${formatBytes(file.displaySize)} · ${formatDate(file.uploadTime)}',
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
                    onTap: () {
                      if (onFileTap != null) {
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

  const _GridTile({
    required this.child,
    required this.semantics,
    required this.onTap,
    this.label,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semantics,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: AppColors.surface),
              if (label == null) child else Center(child: child),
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
