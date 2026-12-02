class CacheUsage {
  final int usedBytes;
  final int maxBytes;
  final int entries;

  const CacheUsage({
    required this.usedBytes,
    required this.maxBytes,
    required this.entries,
  });

  factory CacheUsage.fromJson(Map<String, dynamic> j) => CacheUsage(
    usedBytes: j['used_bytes'] as int,
    maxBytes: j['max_bytes'] as int,
    entries: j['entries'] as int,
  );

  /// "Using 42 MB" style text for the clear-cache dialog.
  String get label {
    const kb = 1024, mb = 1024 * 1024;
    if (usedBytes < kb) return '$usedBytes B';
    if (usedBytes < mb) return '${(usedBytes / kb).round()} KB';
    if (usedBytes < 1024 * mb) return '${(usedBytes / mb).round()} MB';
    return '${(usedBytes / (1024 * mb)).toStringAsFixed(1)} GB';
  }
}
