import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';

import '../api/bridge_client.dart';
import '../models/downloads.dart';
import '../models/files.dart';

/// Overridden with the [BridgeClient] in main, like the other API providers.
final downloadsApiProvider = Provider<DownloadsApi>(
  (ref) => throw UnimplementedError('override in main'),
);

/// Result of attempting to open a downloaded file with an external app.
typedef OpenResultLite = ({bool opened, String message});

/// Opens a local file at [path] using the platform's default handler.
final openFileProvider = Provider<Future<OpenResultLite> Function(String path)>(
  (ref) {
    return (path) async {
      final OpenResult result;
      try {
        result = await OpenFilex.open(path);
      } catch (_) {
        return (opened: false, message: 'Could not open this file');
      }
      return switch (result.type) {
        ResultType.done => (opened: true, message: ''),
        ResultType.noAppToOpen => (
          opened: false,
          message: 'No app can open this file',
        ),
        _ => (
          opened: false,
          message: result.message.isNotEmpty
              ? result.message
              : 'Could not open file',
        ),
      };
    };
  },
);

/// Poll interval used by [DownloadController] while a download is running.
final downloadPollIntervalProvider = Provider<Duration>(
  (_) => const Duration(milliseconds: 700),
);

/// UI phase for [DownloadController].
enum DownloadPhase { idle, starting, running, done, failed, cancelled }

/// State exposed by [DownloadController].
class DownloadUiState {
  final DownloadPhase phase;
  final int bytes;
  final int total;
  final String? path;
  final String? error;
  final int? msgId;

  const DownloadUiState({
    this.phase = DownloadPhase.idle,
    this.bytes = 0,
    this.total = 0,
    this.path,
    this.error,
    this.msgId,
  });

  /// Download progress in `0.0..1.0`, or `null` when [total] is `<= 0`.
  double? get fraction {
    if (total <= 0) return null;
    return (bytes / total).clamp(0.0, 1.0);
  }
}

/// Manages starting, polling, cancelling, and resetting a single file download.
class DownloadController extends Notifier<DownloadUiState> {
  Timer? _pollTimer;
  String? _activeId;
  int _generation = 0;
  bool _disposed = false;

  @override
  DownloadUiState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _generation++;
      _stopPolling();
    });
    return const DownloadUiState();
  }

  /// Starts downloading [file] and polls status until completion or failure.
  Future<void> start(DriveFile file) async {
    if (_disposed) return;
    _stopPolling();
    final gen = ++_generation;
    _activeId = null;
    state = DownloadUiState(
      phase: DownloadPhase.starting,
      total: file.displaySize,
      msgId: file.msgId,
    );

    try {
      final api = ref.read(downloadsApiProvider);
      final id = await api.startDownload(file.msgId);
      if (_disposed || gen != _generation) {
        // Superseded or closed while starting: stop the engine's download too.
        unawaited(api.cancelDownload(id).catchError((_) {}));
        return;
      }
      _activeId = id;
      state = DownloadUiState(
        phase: DownloadPhase.running,
        total: file.displaySize,
        msgId: file.msgId,
      );
      _schedulePoll(id, gen);
    } on BridgeException catch (e) {
      if (_disposed || gen != _generation) return;
      final message = e.code == 'busy'
          ? 'Another download is running'
          : e.message;
      state = DownloadUiState(
        phase: DownloadPhase.failed,
        total: file.displaySize,
        error: message,
        msgId: file.msgId,
      );
    } catch (e) {
      if (_disposed || gen != _generation) return;
      state = DownloadUiState(
        phase: DownloadPhase.failed,
        total: file.displaySize,
        error: e.toString(),
        msgId: file.msgId,
      );
    }
  }

  /// Cancels the active download if any and stops polling.
  /// True while a download is starting or running.
  /// Message id of the file this state belongs to, if any.
  Object? get currentMsgId => _disposed ? null : state.msgId;

  bool get isActive =>
      state.phase == DownloadPhase.starting ||
      state.phase == DownloadPhase.running;

  Future<void> cancel() async {
    if (_disposed) return;
    final id = _activeId;
    final current = state;
    _generation++;
    _stopPolling();
    _activeId = null;
    state = DownloadUiState(
      phase: DownloadPhase.cancelled,
      bytes: current.bytes,
      total: current.total,
      msgId: current.msgId,
    );
    if (id != null) {
      try {
        await ref.read(downloadsApiProvider).cancelDownload(id);
      } catch (_) {
        // Local state is already cancelled; ignore backend cancel errors.
      }
    }
  }

  /// Stops polling and resets state back to [DownloadPhase.idle].
  void reset() {
    _generation++;
    _stopPolling();
    _activeId = null;
    if (!_disposed) {
      state = const DownloadUiState();
    }
  }

  void _schedulePoll(String id, int gen) {
    if (_disposed || gen != _generation) return;
    _pollTimer?.cancel();
    final interval = ref.read(downloadPollIntervalProvider);
    _pollTimer = Timer(interval, () => _pollOnce(id, gen));
  }

  Future<void> _pollOnce(String id, int gen) async {
    _pollTimer = null;
    if (_disposed || gen != _generation) return;

    try {
      final status = await ref.read(downloadsApiProvider).downloadStatus(id);
      if (_disposed || gen != _generation) return;

      final current = state;
      final total = status.total > 0 ? status.total : current.total;

      switch (status.state) {
        case DownloadState.running:
          state = DownloadUiState(
            phase: DownloadPhase.running,
            bytes: status.bytes,
            total: total,
            msgId: current.msgId,
          );
          _schedulePoll(id, gen);
        case DownloadState.done:
          _activeId = null;
          state = DownloadUiState(
            phase: DownloadPhase.done,
            bytes: status.bytes,
            total: total,
            path: status.path,
            msgId: current.msgId,
          );
        case DownloadState.failed:
          _activeId = null;
          state = DownloadUiState(
            phase: DownloadPhase.failed,
            bytes: status.bytes,
            total: total,
            error: (status.error != null && status.error!.isNotEmpty)
                ? status.error
                : 'Download failed',
            msgId: current.msgId,
          );
        case DownloadState.cancelled:
          _activeId = null;
          state = DownloadUiState(
            phase: DownloadPhase.cancelled,
            bytes: status.bytes,
            total: total,
            msgId: current.msgId,
          );
      }
    } on BridgeException catch (e) {
      if (_disposed || gen != _generation) return;
      _activeId = null;
      state = DownloadUiState(
        phase: DownloadPhase.failed,
        bytes: state.bytes,
        total: state.total,
        error: e.message,
        msgId: state.msgId,
      );
    } catch (e) {
      if (_disposed || gen != _generation) return;
      _activeId = null;
      state = DownloadUiState(
        phase: DownloadPhase.failed,
        bytes: state.bytes,
        total: state.total,
        error: e.toString(),
        msgId: state.msgId,
      );
    }
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }
}

/// Active download controller provider.
final downloadControllerProvider =
    NotifierProvider<DownloadController, DownloadUiState>(
      DownloadController.new,
    );
