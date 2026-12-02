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
