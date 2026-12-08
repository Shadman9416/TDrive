import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/media_types.dart';
import '../models/trash.dart';
import '../state/trash_providers.dart';
import 'file_row.dart';
import 'theme.dart';

/// Displays trashed files and folders with Restore, Delete permanently, and
/// Empty Trash controls.
class TrashScreen extends ConsumerStatefulWidget {
  const TrashScreen({super.key});

  @override
  ConsumerState<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends ConsumerState<TrashScreen> {
  bool _busy = false;

  Future<void> _restore(TrashEntry entry) async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(trashActionsProvider).restore(entry.objectId);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Restored "${entry.name}"')),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e is BridgeException ? e.message : 'Could not restore item',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmAndPurge(TrashEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface2,
        title: const Text('Delete permanently?'),
        content: Text(
          '"${entry.name}" and its stored data will be permanently removed from Telegram. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _busy) return;

    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(trashActionsProvider).purge(entry.objectId);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Permanently deleted "${entry.name}"')),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e is BridgeException
                ? e.message
                : 'Could not delete item permanently',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmAndEmpty(int count) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface2,
        title: const Text('Empty Trash?'),
        content: Text(
          'This will permanently remove all $count ${count == 1 ? 'item' : 'items'} and delete their stored data from Telegram. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Empty Trash'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _busy) return;

    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(trashActionsProvider).emptyTrash();
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('Trash emptied')));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e is BridgeException ? e.message : 'Could not empty Trash',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showItemSheet(TrashEntry entry) {
    final origin = entry.parentPath.isEmpty ? 'All files' : entry.parentPath;
    final days = entry.daysRemaining();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface2,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                entry.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'From $origin · $days ${days == 1 ? 'day' : 'days'} left',
                style: const TextStyle(fontSize: 13, color: AppColors.muted),
              ),
              const SizedBox(height: 20),
              SizedBox(
                height: 50,
                child: FilledButton.icon(
                  onPressed: _busy
                      ? null
                      : () {
                          Navigator.of(sheetContext).pop();
                          _restore(entry);
                        },
                  icon: const Icon(Icons.restore_rounded),
                  label: const Text('Restore'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 50,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    side: BorderSide(
                      color: AppColors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  onPressed: _busy
                      ? null
                      : () {
                          Navigator.of(sheetContext).pop();
                          _confirmAndPurge(entry);
                        },
                  icon: const Icon(Icons.delete_forever_rounded),
                  label: const Text('Delete permanently'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final trashAsync = ref.watch(trashItemsProvider);
    final itemCount = trashAsync.asData?.value.length ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Trash'),
        actions: [
          if (itemCount > 0)
            TextButton(
              onPressed: _busy ? null : () => _confirmAndEmpty(itemCount),
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
              child: const Text('Empty Trash'),
            ),
        ],
      ),
      body: Stack(
        children: [
          trashAsync.when(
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
                      onPressed: () => ref.invalidate(trashItemsProvider),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
            data: (items) => RefreshIndicator(
              onRefresh: () async {
                ref.invalidate(trashItemsProvider);
                try {
                  await ref.read(trashItemsProvider.future);
                } catch (_) {}
              },
              child: items.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      children: const [
                        SizedBox(height: 160),
                        Icon(
                          Icons.delete_outline_rounded,
                          size: 48,
                          color: AppColors.muted,
                        ),
                        SizedBox(height: 12),
                        Text(
                          'Trash is empty',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: AppColors.text,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Deleted files and folders appear here so you can restore them or remove them permanently.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    )
                  : ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final entry = items[index];
                        final origin = entry.parentPath.isEmpty
                            ? 'All files'
                            : entry.parentPath;
                        final days = entry.daysRemaining();
                        final subtitle = entry.isFolder
                            ? 'From $origin · ${days}d left'
                            : '${formatBytes(entry.size)} · From $origin · ${days}d left';
                        return Padding(
                          padding: EdgeInsets.only(
                            bottom: index < items.length - 1 ? 10 : 0,
                          ),
                          child: FileRow(
                            title: entry.name,
                            subtitle: subtitle,
                            leading: Icon(
                              entry.isFolder
                                  ? Icons.folder_rounded
                                  : fileIconFor(extensionOf(entry.name)),
                              color: entry.isFolder
                                  ? AppColors.accent
                                  : AppColors.muted,
                            ),
                            trailing: const Icon(
                              Icons.chevron_right_rounded,
                              color: AppColors.muted,
                            ),
                            onTap: _busy ? null : () => _showItemSheet(entry),
                          ),
                        );
                      },
                    ),
            ),
          ),
          if (_busy)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }
}
