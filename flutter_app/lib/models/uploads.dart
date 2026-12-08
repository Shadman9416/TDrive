/// Pre-upload scan summary returned by POST /v1/uploads/plan.
class UploadPlan {
  final String name;
  final int files;
  final int folders;
  final int bytes;
  final int oversize;
  final int empty;
  final int ignored;
  final bool limitExceeded;
  final int errorCount;
  final List<String> errors;

  const UploadPlan({
    required this.name,
    required this.files,
    required this.folders,
    required this.bytes,
    this.oversize = 0,
    this.empty = 0,
    this.ignored = 0,
    this.limitExceeded = false,
    this.errorCount = 0,
    this.errors = const [],
  });

  int get skippedCount => oversize + empty + ignored;

  factory UploadPlan.fromJson(Map<String, dynamic> j) => UploadPlan(
    name: (j['name'] as String?) ?? '',
    files: (j['files'] as num?)?.toInt() ?? 0,
    folders: (j['folders'] as num?)?.toInt() ?? 0,
    bytes: (j['bytes'] as num?)?.toInt() ?? 0,
    oversize: (j['oversize'] as num?)?.toInt() ?? 0,
    empty: (j['empty'] as num?)?.toInt() ?? 0,
    ignored: (j['ignored'] as num?)?.toInt() ?? 0,
    limitExceeded: (j['limit_exceeded'] as bool?) ?? false,
    errorCount: (j['error_count'] as num?)?.toInt() ?? 0,
    errors: ((j['errors'] as List?) ?? const [])
        .whereType<String>()
        .toList(),
  );
}

enum UploadState { running, done, cancelled, failed }

/// Live status snapshot returned by GET /v1/uploads/{id}.
class UploadStatus {
  final String id;
  final String kind;
  final String title;
  final UploadState state;
  final int total;
  final int done;
  final int skipped;
  final int failed;
  final String currentName;
  final String error;

  const UploadStatus({
    required this.id,
    required this.kind,
    required this.title,
    required this.state,
    this.total = 0,
    this.done = 0,
    this.skipped = 0,
    this.failed = 0,
    this.currentName = '',
    this.error = '',
  });

  double? get fraction =>
      total > 0 ? (done / total).clamp(0.0, 1.0) : null;

  factory UploadStatus.fromJson(Map<String, dynamic> j) {
    final raw = (j['state'] as String?) ?? 'failed';
    final state = switch (raw) {
      'running' => UploadState.running,
      'done' => UploadState.done,
      'cancelled' => UploadState.cancelled,
      _ => UploadState.failed,
    };
    return UploadStatus(
      id: (j['id'] as String?) ?? '',
      kind: (j['kind'] as String?) ?? 'files',
      title: (j['title'] as String?) ?? 'Uploading',
      state: state,
      total: (j['total'] as num?)?.toInt() ?? 0,
      done: (j['done'] as num?)?.toInt() ?? 0,
      skipped: (j['skipped'] as num?)?.toInt() ?? 0,
      failed: (j['failed'] as num?)?.toInt() ?? 0,
      currentName: (j['current_name'] as String?) ?? '',
      error: (j['error'] as String?) ?? '',
    );
  }
}
