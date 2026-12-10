import 'package:flutter/material.dart';

import '../models/uploads.dart';
import '../state/upload_controller.dart';
import 'file_row.dart' show formatBytes;
import 'theme.dart';

enum UploadChoice { files, folder }

/// Bottom sheet letting the user pick between uploading files or a folder.
Future<UploadChoice?> showUploadMenuSheet(
  BuildContext context, {
  required String destinationName,
}) => showModalBottomSheet<UploadChoice>(
  context: context,
  backgroundColor: AppColors.surface2,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  builder: (sheetContext) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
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
            'Upload to $destinationName',
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: AppColors.text,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Files upload gently through one paced queue',
            style: TextStyle(fontSize: 13, color: AppColors.muted),
          ),
          const SizedBox(height: 18),
          _UploadOptionTile(
            icon: Icons.upload_file_rounded,
            title: 'Upload files',
            subtitle: 'Pick any photos, videos, PDFs, or archives',
            onTap: () => Navigator.of(sheetContext).pop(UploadChoice.files),
          ),
          const SizedBox(height: 10),
          _UploadOptionTile(
            icon: Icons.drive_folder_upload_rounded,
            title: 'Upload folder',
            subtitle: 'Scans first and keeps your folder structure',
            onTap: () => Navigator.of(sheetContext).pop(UploadChoice.folder),
          ),
        ],
      ),
    ),
  ),
);

class _UploadOptionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _UploadOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: AppColors.accent),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Result of confirming the pre-upload folder scan sheet.
class FolderScanDecision {
  final String conflictPolicy; // '' | 'skip' | 'keep-both'
  const FolderScanDecision(this.conflictPolicy);
}

/// Pre-upload folder scan summary sheet showing counts, skipped items, and an
/// optional duplicate-folder conflict policy.
Future<FolderScanDecision?> showFolderScanSheet(
  BuildContext context, {
  required UploadPlan plan,
  required String destinationName,
  required bool folderAlreadyExists,
}) => showModalBottomSheet<FolderScanDecision>(
  context: context,
  isScrollControlled: true,
  backgroundColor: AppColors.surface2,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  builder: (_) => _FolderScanSheet(
    plan: plan,
    destinationName: destinationName,
    folderAlreadyExists: folderAlreadyExists,
  ),
);

class _FolderScanSheet extends StatefulWidget {
  final UploadPlan plan;
  final String destinationName;
  final bool folderAlreadyExists;

  const _FolderScanSheet({
    required this.plan,
    required this.destinationName,
    required this.folderAlreadyExists,
  });

  @override
  State<_FolderScanSheet> createState() => _FolderScanSheetState();
}

class _FolderScanSheetState extends State<_FolderScanSheet> {
  String _policy = 'skip';

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final canStart = plan.files > 0 && !plan.limitExceeded;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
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
              'Ready to upload "${plan.name}"',
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Destination: ${widget.destinationName}',
              style: const TextStyle(fontSize: 13, color: AppColors.muted),
            ),
            const SizedBox(height: 16),
            _ScanRow(label: 'Files to upload', value: '${plan.files}'),
            _ScanRow(label: 'Subfolders', value: '${plan.folders}'),
            _ScanRow(label: 'Total size', value: formatBytes(plan.bytes)),
            if (plan.empty > 0)
              _NoticeBox(
                '${plan.empty} empty ${plan.empty == 1 ? 'file' : 'files'} will be skipped because Telegram does not accept 0-byte files.',
              ),
            if (plan.oversize > 0)
              _NoticeBox(
                '${plan.oversize} oversized ${plan.oversize == 1 ? 'file' : 'files'} will be skipped.',
              ),
            if (plan.limitExceeded)
              const _NoticeBox(
                'This folder has too many items to upload in one batch.',
              ),
            if (plan.errorCount > 0)
              _NoticeBox(
                plan.files == 0
                    ? 'Could not read this folder (${plan.errorCount} ${plan.errorCount == 1 ? 'error' : 'errors'}). Try picking it again or choosing a different folder.'
                    : '${plan.errorCount} ${plan.errorCount == 1 ? 'item' : 'items'} could not be read and will be skipped.',
              ),
            if (widget.folderAlreadyExists) ...[
              const SizedBox(height: 14),
              Text(
                '"${plan.name}" already exists here',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text,
                ),
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'skip', label: Text('Merge & skip')),
                  ButtonSegment(value: 'keep-both', label: Text('Keep both')),
                ],
                selected: {_policy},
                onSelectionChanged: (sel) {
                  if (sel.isNotEmpty) setState(() => _policy = sel.first);
                },
              ),
            ],
            const SizedBox(height: 20),
            SizedBox(
              height: 50,
              child: FilledButton(
                onPressed: canStart
                    ? () => Navigator.of(context).pop(
                        FolderScanDecision(
                          widget.folderAlreadyExists ? _policy : '',
                        ),
                      )
                    : null,
                child: const Text('Start upload'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 46,
              child: OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScanRow extends StatelessWidget {
  final String label;
  final String value;
  const _ScanRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 14, color: AppColors.muted),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.text,
            ),
          ),
        ],
      ),
    );
  }
}

class _NoticeBox extends StatelessWidget {
  final String text;
  const _NoticeBox(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amber.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12.5, color: Color(0xFFFFD38A)),
      ),
    );
  }
}

/// Compact upload progress card shown at the top of the Files tab.
class UploadProgressBanner extends StatelessWidget {
  final UploadUiState upload;
  final VoidCallback onCancel;
  final VoidCallback onDismiss;
  final VoidCallback onTap;

  const UploadProgressBanner({
    super.key,
    required this.upload,
    required this.onCancel,
    required this.onDismiss,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (!upload.isVisible) return const SizedBox.shrink();

    final subtitle = switch (upload.phase) {
      UploadPhase.running =>
        upload.isPreparing
            ? 'Preparing files… · Screen kept awake'
            : upload.total > 0
            ? '${upload.done}/${upload.total} · Screen kept awake'
            : 'Preparing upload · Screen kept awake',
      UploadPhase.done =>
        'Uploaded ${upload.done} to ${upload.destName}'
            '${upload.skipped > 0 ? ' · ${upload.skipped} skipped' : ''}'
            '${upload.failed > 0 ? ' · ${upload.failed} failed' : ''}',
      UploadPhase.cancelled => 'Upload cancelled',
      UploadPhase.failed => upload.error ?? 'Upload failed',
      UploadPhase.idle => '',
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            upload.isRunning
                                ? upload.title
                                : upload.phase == UploadPhase.done
                                ? 'Upload complete'
                                : upload.phase == UploadPhase.cancelled
                                ? 'Upload cancelled'
                                : 'Upload failed',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.text,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: upload.phase == UploadPhase.failed
                                  ? AppColors.danger
                                  : AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (upload.isRunning)
                      TextButton(
                        onPressed: onCancel,
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.danger,
                        ),
                        child: const Text('Cancel'),
                      )
                    else
                      IconButton(
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: AppColors.muted,
                        ),
                        tooltip: 'Dismiss',
                        onPressed: onDismiss,
                      ),
                  ],
                ),
                if (upload.isRunning) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: upload.fraction,
                      minHeight: 4,
                      backgroundColor: AppColors.surface2,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Summary sheet opened when tapping the upload progress banner.
Future<void> showUploadSummarySheet(
  BuildContext context, {
  required UploadUiState upload,
  required VoidCallback onCancel,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: AppColors.surface2,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  builder: (sheetContext) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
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
            upload.title.isEmpty ? 'Upload' : upload.title,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: AppColors.text,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Destination: ${upload.destName}',
            style: const TextStyle(fontSize: 13, color: AppColors.muted),
          ),
          const SizedBox(height: 16),
          _ScanRow(label: 'Uploaded', value: '${upload.done} of ${upload.total}'),
          _ScanRow(label: 'Skipped', value: '${upload.skipped}'),
          _ScanRow(label: 'Failed', value: '${upload.failed}'),
          if (upload.error != null) ...[
            const SizedBox(height: 10),
            Text(
              upload.error!,
              style: const TextStyle(fontSize: 13, color: AppColors.danger),
            ),
          ],
          const SizedBox(height: 20),
          if (upload.isRunning) ...[
            SizedBox(
              height: 48,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                ),
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  onCancel();
                },
                child: const Text('Cancel upload'),
              ),
            ),
            const SizedBox(height: 8),
          ],
          SizedBox(
            height: 46,
            child: FilledButton(
              onPressed: () => Navigator.of(sheetContext).pop(),
              child: const Text('Close'),
            ),
          ),
        ],
      ),
    ),
  ),
);
