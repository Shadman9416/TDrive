class DriveState {
  final String status; // 'ready' | 'selection_required'
  final int activeChannelId;

  const DriveState({required this.status, required this.activeChannelId});

  bool get isReady => status == 'ready';

  factory DriveState.fromJson(Map<String, dynamic> j) => DriveState(
    status: j['status'] as String,
    activeChannelId: j['active_channel_id'] as int? ?? 0,
  );
}

class DriveCandidate {
  final int id;
  final String title;
  final int createdAt;
  final bool hasActivity;
  final bool recommended;

  const DriveCandidate({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.hasActivity,
    required this.recommended,
  });

  factory DriveCandidate.fromJson(Map<String, dynamic> j) => DriveCandidate(
    id: j['id'] as int,
    title: j['title'] as String? ?? '',
    createdAt: j['created_at'] as int? ?? 0,
    hasActivity: j['has_activity'] as bool? ?? false,
    recommended: j['recommended'] as bool? ?? false,
  );
}

class DriveInfo {
  final int id;
  final String title;
  final String kind;
  final bool isActive;

  const DriveInfo({
    required this.id,
    required this.title,
    required this.kind,
    required this.isActive,
  });

  factory DriveInfo.fromJson(Map<String, dynamic> j) => DriveInfo(
    id: j['id'] as int,
    title: j['title'] as String? ?? '',
    kind: j['kind'] as String? ?? '',
    isActive: j['is_active'] as bool? ?? false,
  );
}

/// Background first-time drive setup (reading the drive's Telegram history).
class SetupStatus {
  final String state; // idle | running | done | failed
  final String error;
  final String phase; // counting | applying | waiting
  final int pagesDone;
  final int pagesTotal;
  final int messagesDone;
  final int messagesTotal;
  final int waitSeconds;

  const SetupStatus({
    this.state = 'idle',
    this.error = '',
    this.phase = '',
    this.pagesDone = 0,
    this.pagesTotal = 0,
    this.messagesDone = 0,
    this.messagesTotal = 0,
    this.waitSeconds = 0,
  });

  bool get running => state == 'running';
  bool get failed => state == 'failed';
  bool get rateLimited => running && waitSeconds > 0;

  /// 0..1, or null while the total is not known yet.
  double? get fraction {
    if (messagesTotal > 0) {
      return (messagesDone / messagesTotal).clamp(0.0, 1.0);
    }
    if (pagesTotal > 0) return (pagesDone / pagesTotal).clamp(0.0, 1.0);
    return null;
  }

  String get message {
    if (rateLimited) {
      return 'Telegram asked us to slow down. Continuing in ${waitSeconds}s';
    }
    if (messagesTotal > 0) {
      return 'Reading your drive: $messagesDone of $messagesTotal';
    }
    return 'Reading your drive history…';
  }

  factory SetupStatus.fromJson(Map<String, dynamic> j) => SetupStatus(
    state: j['state'] as String? ?? 'idle',
    error: j['error'] as String? ?? '',
    phase: j['phase'] as String? ?? '',
    pagesDone: j['pages_done'] as int? ?? 0,
    pagesTotal: j['pages_total'] as int? ?? 0,
    messagesDone: j['messages_done'] as int? ?? 0,
    messagesTotal: j['messages_total'] as int? ?? 0,
    waitSeconds: j['wait_seconds'] as int? ?? 0,
  );
}
