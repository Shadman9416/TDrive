/// Download lifecycle state reported by the local bridge.
enum DownloadState { running, done, failed, cancelled }

/// Status snapshot for an active or finished file download.
class DownloadStatus {
  /// Current state of the download.
  final DownloadState state;

  /// Bytes downloaded so far.
  final int bytes;

  /// Total expected bytes, or 0 if unknown.
  final int total;

  /// Absolute local file path when [state] is [DownloadState.done].
  final String? path;

  /// Failure message when [state] is [DownloadState.failed].
  final String? error;

  /// Creates a [DownloadStatus].
  const DownloadStatus({
    required this.state,
    this.bytes = 0,
    this.total = 0,
    this.path,
    this.error,
  });

  /// Parses a [DownloadStatus] from a bridge JSON object.
  factory DownloadStatus.fromJson(Map<String, dynamic> j) {
    final state = switch (j['state'] as String?) {
      'running' => DownloadState.running,
      'done' => DownloadState.done,
      'failed' => DownloadState.failed,
      'cancelled' => DownloadState.cancelled,
      _ => DownloadState.failed,
    };
    return DownloadStatus(
      state: state,
      bytes: (j['bytes'] as num?)?.toInt() ?? 0,
      total: (j['total'] as num?)?.toInt() ?? 0,
      path: j['path'] as String?,
      error: j['error'] as String?,
    );
  }

  /// Download progress in `0.0..1.0`, or `null` when [total] is `<= 0`.
  double? get fraction {
    if (total <= 0) return null;
    return (bytes / total).clamp(0.0, 1.0);
  }
}
