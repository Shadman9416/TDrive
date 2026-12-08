/// One trashed file or folder returned by the mobile bridge.
class TrashEntry {
  final String objectId;
  final String kind; // 'file' or 'folder'
  final String name;
  final String parentPath;
  final int size;
  final DateTime deletedAt;
  final DateTime purgeAfter;
  final int revision;
  final bool encrypted;

  const TrashEntry({
    required this.objectId,
    required this.kind,
    required this.name,
    this.parentPath = '',
    this.size = 0,
    required this.deletedAt,
    required this.purgeAfter,
    this.revision = 0,
    this.encrypted = false,
  });

  bool get isFolder => kind == 'folder';

  /// Whole days remaining before automatic expiration (at least 0).
  int daysRemaining([DateTime? now]) {
    final ref = (now ?? DateTime.now().toUtc());
    final diff = purgeAfter.difference(ref);
    if (diff.isNegative) return 0;
    return (diff.inHours / 24).ceil();
  }

  factory TrashEntry.fromJson(Map<String, dynamic> j) {
    final deletedSec = (j['deleted_at'] as num?)?.toInt() ?? 0;
    final purgeSec = (j['purge_after'] as num?)?.toInt() ?? 0;
    return TrashEntry(
      objectId: (j['object_id'] as String?) ?? '',
      kind: (j['kind'] as String?) ?? 'file',
      name: (j['name'] as String?) ?? '',
      parentPath: (j['parent_path'] as String?) ?? '',
      size: (j['size'] as num?)?.toInt() ?? 0,
      deletedAt: DateTime.fromMillisecondsSinceEpoch(
        deletedSec * 1000,
        isUtc: true,
      ),
      purgeAfter: DateTime.fromMillisecondsSinceEpoch(
        purgeSec * 1000,
        isUtc: true,
      ),
      revision: (j['revision'] as num?)?.toInt() ?? 0,
      encrypted: (j['encrypted'] as bool?) ?? false,
    );
  }
}
