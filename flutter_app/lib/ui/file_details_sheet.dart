import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/files.dart';
import '../state/download_controller.dart';
import '../state/trash_providers.dart';
import 'file_row.dart';
import 'theme.dart';

const _largeFileBytes = 100 * 1024 * 1024;

/// Opens a modal bottom sheet showing metadata, download/open, and Trash
/// actions for [file]. Returns `true` if the file was moved to Trash.
Future<bool?> showFileDetailsSheet(BuildContext context, DriveFile file) =>
    showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface2,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => FileDetailsSheet(file: file),
    );

/// Modal bottom sheet body for inspecting and downloading a [DriveFile].
class FileDetailsSheet extends ConsumerStatefulWidget {
  final DriveFile file;

  const FileDetailsSheet({super.key, required this.file});

  @override
  ConsumerState<FileDetailsSheet> createState() => _FileDetailsSheetState();
}

class _FileDetailsSheetState extends ConsumerState<FileDetailsSheet> {
  String? _openError;
  String? _trashError;
  bool _trashing = false;

  late final DownloadController _controller;

  @override
  void initState() {
    super.initState();
    // Cached here: `ref` must not be touched inside dispose().
    _controller = ref.read(downloadControllerProvider.notifier);
  }

  @override
  void dispose() {
    final controller = _controller;
    final fileId = widget.file.msgId;
    // Only clean up a download that belongs to this sheet's file; a newer
    // sheet may already own the shared controller.
    final owns = controller.currentMsgId == fileId;
    final active = owns && controller.isActive;
    Future.microtask(() async {
      if (!owns || controller.currentMsgId != fileId) return;
      if (active) await controller.cancel();
      if (controller.currentMsgId == fileId) controller.reset();
    });
    super.dispose();
  }

  Future<void> _onDownloadPressed() async {
    final file = widget.file;
    if (file.displaySize >= _largeFileBytes) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: AppColors.surface2,
          title: Text('Download ${formatBytes(file.displaySize)}?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Download'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _openError = null);
    await ref.read(downloadControllerProvider.notifier).start(file);
  }

  Future<void> _onOpenPressed(String? path) async {
    if (path == null || path.isEmpty) return;
    setState(() => _openError = null);
    final result = await ref.read(openFileProvider)(path);
    if (!mounted) return;
    if (!result.opened) {
      setState(() => _openError = result.message);
    }
  }

  Future<void> _onMoveToTrashPressed() async {
    if (_trashing) return;
    setState(() {
      _trashing = true;
      _trashError = null;
    });
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref
          .read(trashActionsProvider)
          .moveToTrash(fileIds: [widget.file.msgId]);
      if (!mounted) return;
      Navigator.of(context).pop(true);
      messenger?.showSnackBar(
        SnackBar(content: Text('Moved "${widget.file.name}" to Trash')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _trashing = false;
        _trashError = e is BridgeException
            ? e.message
            : 'Could not move file to Trash';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final shared = ref.watch(downloadControllerProvider);
    final dl = shared.msgId == file.msgId ? shared : const DownloadUiState();
    final typeLabel = file.extension.isEmpty
        ? 'File'
        : file.extension.toUpperCase();

    return SafeArea(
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
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    fileIconFor(file.extension),
                    color: AppColors.accent,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    file.name,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _MetadataRow(label: 'Size', value: formatBytes(file.displaySize)),
            _MetadataRow(label: 'Uploaded', value: formatDate(file.uploadTime)),
            _MetadataRow(label: 'Type', value: typeLabel),
            _MetadataRow(
              label: 'Encrypted',
              value: file.encrypted ? 'Yes' : 'No',
            ),
            const SizedBox(height: 20),
            _buildActionArea(dl),
            if (_trashError != null) ...[
              const SizedBox(height: 12),
              Text(
                _trashError!,
                style: const TextStyle(fontSize: 13, color: AppColors.danger),
              ),
            ],
            const SizedBox(height: 10),
            Semantics(
              button: true,
              label: 'Move to Trash',
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    side: BorderSide(
                      color: AppColors.danger.withValues(alpha: 0.35),
                    ),
                  ),
                  onPressed: _trashing ? null : _onMoveToTrashPressed,
                  icon: _trashing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_outline_rounded, size: 20),
                  label: Text(_trashing ? 'Moving to Trash...' : 'Move to Trash'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionArea(DownloadUiState dl) {
    switch (dl.phase) {
      case DownloadPhase.idle:
      case DownloadPhase.cancelled:
        return Semantics(
          button: true,
          label: 'Download',
          child: SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton(
              onPressed: _onDownloadPressed,
              child: const Text('Download'),
            ),
          ),
        );

      case DownloadPhase.starting:
      case DownloadPhase.running:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: dl.phase == DownloadPhase.starting ? null : dl.fraction,
                minHeight: 6,
                backgroundColor: AppColors.surface,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '${formatBytes(dl.bytes)} of ${formatBytes(dl.total)}',
              style: const TextStyle(fontSize: 13, color: AppColors.muted),
            ),
            const SizedBox(height: 14),
            Semantics(
              button: true,
              label: 'Cancel',
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: OutlinedButton(
                  onPressed: () =>
                      ref.read(downloadControllerProvider.notifier).cancel(),
                  child: const Text('Cancel'),
                ),
              ),
            ),
          ],
        );

      case DownloadPhase.done:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_openError != null) ...[
              Text(
                _openError!,
                style: const TextStyle(fontSize: 13, color: AppColors.danger),
              ),
              const SizedBox(height: 12),
            ],
            Semantics(
              button: true,
              label: 'Open',
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  onPressed: () => _onOpenPressed(dl.path),
                  child: const Text('Open'),
                ),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Saved in app cache. It is removed automatically after 24 hours.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ],
        );

      case DownloadPhase.failed:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              dl.error ?? 'Download failed',
              style: const TextStyle(fontSize: 13, color: AppColors.danger),
            ),
            const SizedBox(height: 12),
            Semantics(
              button: true,
              label: 'Try again',
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  onPressed: () {
                    setState(() => _openError = null);
                    ref
                        .read(downloadControllerProvider.notifier)
                        .start(widget.file);
                  },
                  child: const Text('Try again'),
                ),
              ),
            ),
          ],
        );
    }
  }
}

class _MetadataRow extends StatelessWidget {
  final String label;
  final String value;

  const _MetadataRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 13.5, color: AppColors.muted),
          ),
          const SizedBox(width: 16),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AppColors.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
