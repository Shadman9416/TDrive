import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/auth.dart';
import '../models/drives.dart';

final authApiProvider = Provider<AuthApi>(
  (ref) => throw UnimplementedError('override in main'),
);

final driveApiProvider = Provider<DriveApi>(
  (ref) => throw UnimplementedError('override in main'),
);

final sessionPollIntervalProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 500),
);

enum SessionPhase {
  needsSetup,
  needsPhone,
  needsCode,
  needsPassword,
  needsDrive,
  ready,
}

const _unset = Object();

class SessionState {
  final SessionPhase phase;
  final bool busy;
  final String? error;
  final bool codeRejected;
  final String hint;
  final List<DriveCandidate> candidates;
  final SetupStatus? setup; // non-null while a drive is being set up
  final bool signedOut;

  const SessionState({
    this.phase = SessionPhase.needsPhone,
    this.busy = false,
    this.error,
    this.codeRejected = false,
    this.hint = '',
    this.candidates = const [],
    this.setup,
    this.signedOut = false,
  });

  SessionState copyWith({
    SessionPhase? phase,
    bool? busy,
    Object? error = _unset,
    bool? codeRejected,
    String? hint,
    List<DriveCandidate>? candidates,
    Object? setup = _unset,
    bool? signedOut,
  }) {
    return SessionState(
      phase: phase ?? this.phase,
      busy: busy ?? this.busy,
      error: identical(error, _unset) ? this.error : error as String?,
      codeRejected: codeRejected ?? this.codeRejected,
      hint: hint ?? this.hint,
      candidates: candidates ?? this.candidates,
      setup: identical(setup, _unset) ? this.setup : setup as SetupStatus?,
      signedOut: signedOut ?? this.signedOut,
    );
  }
}

class SessionNotifier extends Notifier<SessionState> {
  static const int _maxPollAttempts = 40;

  Duration pollInterval = const Duration(milliseconds: 500);
  bool _switchingDrive = false;

  @override
  SessionState build() {
    pollInterval = ref.read(sessionPollIntervalProvider);
    Future.microtask(refresh);
    return const SessionState(phase: SessionPhase.needsPhone, busy: true);
  }

  Future<void> refresh() => _run(() => _pollUntilChanged(state.phase));

  Future<void> retry() => refresh();

  Future<void> saveSetup(int apiId, String apiHash) => _run(() async {
    final previousPhase = state.phase;
    await ref.read(authApiProvider).saveSetup(apiId, apiHash);
    await _pollUntilChanged(previousPhase);
  });

  Future<void> submitPhone(String phone) => _run(() async {
    final previousPhase = state.phase;
    await ref.read(authApiProvider).submitPhone(phone);
    await _pollUntilChanged(previousPhase);
  });

  Future<void> submitCode(String code) => _run(() async {
    final previousPhase = state.phase;
    await ref.read(authApiProvider).submitCode(code);
    await _pollUntilChanged(previousPhase, settle: true);
  });

  Future<void> submitPassword(String password) => _run(() async {
    final previousPhase = state.phase;
    await ref.read(authApiProvider).submitPassword(password);
    await _pollUntilChanged(previousPhase, settle: true);
  });

  Future<void> selectDrive(int id) => _run(() async {
    final previousPhase = state.phase;
    _switchingDrive = false;
    await ref.read(driveApiProvider).selectDrive(id);
    await _watchSetup();
    await _pollUntilChanged(previousPhase);
  });

  Future<void> createDrive() => _run(() async {
    final previousPhase = state.phase;
    _switchingDrive = false;
    await ref.read(driveApiProvider).createDrive();
    await _watchSetup();
    await _pollUntilChanged(previousPhase);
  });

  Future<void> switchDrive() => _run(() async {
    _switchingDrive = true;
    final candidates = await ref.read(driveApiProvider).candidates();
    if (!ref.mounted) return;
    state = state.copyWith(
      phase: SessionPhase.needsDrive,
      candidates: candidates,
    );
  });

  Future<void> signOut() => _run(() async {
    await ref.read(authApiProvider).logout();
    if (!ref.mounted) return;
    state = state.copyWith(signedOut: true);
  });

  /// Follows the background drive setup until it finishes. There is no time
  /// limit: a first sync of a big drive can take minutes, including pauses
  /// Telegram imposes (rate limits), which are shown to the user.
  Future<void> _watchSetup() async {
    final api = ref.read(driveApiProvider);
    while (ref.mounted) {
      final st = await api.setupStatus();
      if (!ref.mounted) return;
      if (st.running) {
        state = state.copyWith(setup: st);
        if (pollInterval > Duration.zero) {
          await Future<void>.delayed(pollInterval);
        }
        continue;
      }
      state = state.copyWith(setup: null);
      if (st.failed) throw BridgeException('setup_failed', st.error);
      return;
    }
  }

  /// Overlapping actions share one busy flag: it clears only when the last
  /// one finishes.
  int _activeRuns = 0;

  Future<void> _run(Future<void> Function() action) async {
    if (!ref.mounted) return;
    _activeRuns++;
    state = state.copyWith(busy: true, error: null);
    try {
      await action();
    } on BridgeException catch (e) {
      if (ref.mounted) {
        state = state.copyWith(error: e.message);
      }
    } catch (_) {
      if (ref.mounted) {
        state = state.copyWith(error: 'Something went wrong');
      }
    } finally {
      _activeRuns--;
      if (ref.mounted && _activeRuns == 0) {
        state = state.copyWith(busy: false);
      }
    }
  }

  /// [settle] is true right after a code/password submit: the engine may
  /// still report the old waiting stage for a moment, so keep polling a few
  /// times (until the phase changes or the code is reported rejected).
  Future<void> _pollUntilChanged(
    SessionPhase previousPhase, {
    bool settle = false,
  }) async {
    for (var i = 0; i < _maxPollAttempts; i++) {
      if (!ref.mounted) return;
      final stage = await _refreshOnce();
      if (!ref.mounted) return;
      if (state.error != null) return;
      if (state.setup?.running == true) {
        // A setup started earlier is still running: follow it to the end,
        // then re-read the state (the drive is ready or setup failed).
        await _watchSetup();
        if (!ref.mounted) return;
        await _refreshOnce();
        return;
      }
      if (state.phase != previousPhase) return;
      final waiting =
          settle &&
          (stage == AuthStage.waitingCode ||
              stage == AuthStage.waitingPassword) &&
          i < 8 &&
          !(i >= 1 && state.codeRejected);
      if (stage != AuthStage.starting && !waiting) return;
      if (pollInterval > Duration.zero) {
        await Future<void>.delayed(pollInterval);
      }
    }
  }

  Future<String?> _refreshOnce() async {
    final authApi = ref.read(authApiProvider);
    final driveApi = ref.read(driveApiProvider);
    final status = await authApi.authStatus();
    if (!ref.mounted) return null;

    if (status.needsSetup) {
      state = state.copyWith(
        phase: SessionPhase.needsSetup,
        error: null,
        codeRejected: false,
        hint: '',
      );
      return status.stage;
    }

    if (!status.signedIn) {
      switch (status.stage) {
        case AuthStage.waitingCode:
          state = state.copyWith(
            phase: SessionPhase.needsCode,
            codeRejected: status.codeRejected,
            error: status.error.isNotEmpty ? status.error : null,
            hint: '',
          );
        case AuthStage.waitingPassword:
          state = state.copyWith(
            phase: SessionPhase.needsPassword,
            hint: status.hint,
            codeRejected: false,
            error: status.error.isNotEmpty ? status.error : null,
          );
        case AuthStage.starting:
          state = state.copyWith(
            error: status.error.isNotEmpty ? status.error : null,
          );
        case AuthStage.idle:
        default:
          state = state.copyWith(
            phase: SessionPhase.needsPhone,
            codeRejected: false,
            hint: '',
            error: status.error.isNotEmpty ? status.error : null,
          );
      }
      return status.stage;
    }

    // A setup started earlier (e.g. before the screen was recreated) keeps
    // running in the engine; show it instead of asking Telegram again.
    final running = await driveApi.setupStatus();
    if (!ref.mounted) return null;
    if (running.running) {
      state = state.copyWith(phase: SessionPhase.needsDrive, setup: running);
      return status.stage;
    }

    final drive = await driveApi.prepareDrive();
    if (!ref.mounted) return null;

    if (drive.isReady && !_switchingDrive) {
      state = state.copyWith(
        phase: SessionPhase.ready,
        error: null,
        codeRejected: false,
        hint: '',
        candidates: const [],
      );
    } else {
      final candidates = await driveApi.candidates();
      if (!ref.mounted) return null;
      state = state.copyWith(
        phase: SessionPhase.needsDrive,
        error: null,
        codeRejected: false,
        hint: '',
        candidates: candidates,
      );
    }
    return status.stage;
  }
}

final sessionProvider = NotifierProvider<SessionNotifier, SessionState>(
  SessionNotifier.new,
);
