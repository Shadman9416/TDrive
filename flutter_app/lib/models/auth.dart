class AuthStage {
  static const idle = 'idle';
  static const starting = 'starting';
  static const waitingCode = 'waiting_code';
  static const waitingPassword = 'waiting_password';
}

class AuthState {
  final String setup; // 'needs_setup' | 'ready'
  final String stage;
  final bool signedIn;
  final bool codeRejected;
  final String hint;
  final String error;

  const AuthState({
    required this.setup,
    required this.stage,
    required this.signedIn,
    required this.codeRejected,
    required this.hint,
    required this.error,
  });

  bool get needsSetup => setup == 'needs_setup';

  factory AuthState.fromJson(Map<String, dynamic> j) => AuthState(
    setup: j['setup'] as String? ?? 'needs_setup',
    stage: j['stage'] as String? ?? AuthStage.idle,
    signedIn: j['signed_in'] as bool? ?? false,
    codeRejected: j['code_rejected'] as bool? ?? false,
    hint: j['hint'] as String? ?? '',
    error: j['error'] as String? ?? '',
  );
}
