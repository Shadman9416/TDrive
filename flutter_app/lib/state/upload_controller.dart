import 'dart:async';
import 'dart:io' show Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api/bridge_client.dart';
import '../models/uploads.dart';
import 'files_providers.dart';
import 'gallery_providers.dart';
import 'home_providers.dart';
import 'sync_controller.dart';

/// Overridden with the BridgeClient in main, like the other API providers.
final uploadsApiProvider = Provider<UploadsApi>(
  (ref) => throw UnimplementedError('override in main'),
);

/// A folder chosen by the user: either a direct filesystem path or an Android
/// Storage Access Framework tree URI that is scanned and staged on demand.
class PickedFolder {
  final String? path;
  final String? safUri;
  final String name;

  const PickedFolder.path(String this.path, {this.name = ''}) : safUri = null;
  const PickedFolder.safUri(String this.safUri, {required this.name})
    : path = null;

  bool get isSaf => safUri != null && safUri!.isNotEmpty;
  bool get isEmpty => !isSaf && (path == null || path!.isEmpty);
}

/// Abstraction around native file/folder pickers and screen keep-awake so
/// widget tests can stub platform channels cleanly.
abstract class MobileUploadPlatform {
  Future<List<String>> pickFiles();
  Future<PickedFolder?> pickFolder();
  Future<UploadPlan?> scanPickedFolder(PickedFolder folder);
  Future<String> stagePickedFolder(
    PickedFolder folder, {
    int expectedBytes = 0,
  });
  Future<void> cancelFolderStaging();
  Future<void> clearTempFiles();
  Future<void> setKeepAwake(bool enabled);
}

class DefaultMobileUploadPlatform implements MobileUploadPlatform {
  static const MethodChannel _safChannel = MethodChannel(
    'com.jeetraj.tdrive/folder_saf',
  );

  const DefaultMobileUploadPlatform();

  @override
  Future<List<String>> pickFiles() async {
    final picked = await FilePicker.pickFiles();
    return picked
        .map((f) => f.path)
        .whereType<String>()
        .where((p) => p.isNotEmpty)
        .toList();
  }

  @override
  Future<PickedFolder?> pickFolder() async {
    if (Platform.isAndroid) {
      try {
        final res = await _safChannel.invokeMapMethod<String, dynamic>(
          'pickFolder',
        );
        if (res == null) return null;
        final uri = (res['uri'] as String?) ?? '';
        final name = (res['name'] as String?) ?? 'Folder';
        if (uri.isEmpty) return null;
        return PickedFolder.safUri(uri, name: name);
      } on PlatformException catch (e) {
        throw BridgeException(
          e.code,
          e.message ?? 'Could not open folder picker',
        );
      }
    }
    // ignore: deprecated_member_use
    final dir = await FilePicker.getDirectoryPath();
    if (dir == null || dir.isEmpty) return null;
    return PickedFolder.path(dir);
  }

  @override
  Future<UploadPlan?> scanPickedFolder(PickedFolder folder) async {
    if (!folder.isSaf) return null;
    try {
      final res = await _safChannel.invokeMapMethod<String, dynamic>(
        'scanFolder',
        {'uri': folder.safUri},
      );
      if (res == null) {
        throw const BridgeException('scan_failed', 'Could not scan folder');
      }
      return UploadPlan.fromJson(res);
    } on PlatformException catch (e) {
      throw BridgeException(
        e.code,
        e.message ?? 'Could not scan folder',
      );
    }
  }

  @override
  Future<String> stagePickedFolder(
    PickedFolder folder, {
    int expectedBytes = 0,
  }) async {
    if (!folder.isSaf) return folder.path ?? '';
    try {
      final stagedPath = await _safChannel.invokeMethod<String>('stageFolder', {
        'uri': folder.safUri,
        'name': folder.name,
        'expectedBytes': expectedBytes,
      });
      if (stagedPath == null || stagedPath.isEmpty) {
        throw const BridgeException(
          'stage_failed',
          'Could not prepare folder for upload',
        );
      }
      return stagedPath;
    } on PlatformException catch (e) {
      throw BridgeException(
        e.code,
        e.message ?? 'Could not prepare folder for upload',
      );
    }
  }

  @override
  Future<void> cancelFolderStaging() async {
    if (!Platform.isAndroid) return;
    try {
      await _safChannel.invokeMethod<void>('cancelStaging');
    } catch (_) {}
  }

  @override
  Future<void> clearTempFiles() async {
    try {
      await FilePicker.clearTemporaryFiles();
    } catch (_) {}
    if (Platform.isAndroid) {
      try {
        await _safChannel.invokeMethod<void>('clearStagedFolders');
      } catch (_) {}
    }
  }

  @override
  Future<void> setKeepAwake(bool enabled) async {
    try {
      if (enabled) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {}
  }
}

final mobileUploadPlatformProvider = Provider<MobileUploadPlatform>(
  (ref) => const DefaultMobileUploadPlatform(),
);

enum UploadPhase { idle, running, done, cancelled, failed }

/// UI state for the single active or most recently finished mobile upload.
class UploadUiState {
  final UploadPhase phase;
  final String? jobId;
  final String title;
  final String destName;
  final int total;
  final int done;
  final int skipped;
  final int failed;
  final String currentName;
  final String? error;

  const UploadUiState({
    this.phase = UploadPhase.idle,
    this.jobId,
    this.title = '',
    this.destName = 'All files',
    this.total = 0,
    this.done = 0,
    this.skipped = 0,
    this.failed = 0,
    this.currentName = '',
    this.error,
  });

  bool get isVisible => phase != UploadPhase.idle;
  bool get isRunning => phase == UploadPhase.running;
  bool get isPreparing =>
      phase == UploadPhase.running &&
      jobId == null &&
      currentName == 'Preparing files…';
  double? get fraction =>
      total > 0 && done > 0 ? (done / total).clamp(0.0, 1.0) : null;
}

class UploadController extends Notifier<UploadUiState> {
  static const int _maxPollFailures = 10;

  Timer? _pollTimer;
  int _generation = 0;
  int _pollFailures = 0;

  @override
  UploadUiState build() {
    ref.onDispose(() {
      _pollTimer?.cancel();
      _pollTimer = null;
    });
    return const UploadUiState();
  }

  Future<void> startFiles(
    List<String> paths, {
    required String parentId,
    required String destName,
  }) async {
    if (paths.isEmpty || state.isRunning) return;
    final gen = ++_generation;
    final title = paths.length == 1
        ? 'Uploading 1 file'
        : 'Uploading ${paths.length} files';
    state = UploadUiState(
      phase: UploadPhase.running,
      title: title,
      destName: destName,
      total: paths.length,
    );
    final platform = ref.read(mobileUploadPlatformProvider);
    await platform.setKeepAwake(true);
    try {
      final id = await ref
          .read(uploadsApiProvider)
          .startFilesUpload(paths, parentId: parentId);
      if (!ref.mounted || gen != _generation) {
        try {
          await ref.read(uploadsApiProvider).cancelUpload(id);
        } catch (_) {}
        await platform.clearTempFiles();
        return;
      }
      state = UploadUiState(
        phase: UploadPhase.running,
        jobId: id,
        title: title,
        destName: destName,
        total: paths.length,
      );
      _startPolling(id, gen);
    } catch (e) {
      await platform.setKeepAwake(false);
      await platform.clearTempFiles();
      if (!ref.mounted || gen != _generation) return;
      state = UploadUiState(
        phase: UploadPhase.failed,
        title: title,
        destName: destName,
        error: e is BridgeException ? e.message : 'Could not start upload',
      );
    }
  }

  Future<void> startFolder(
    PickedFolder folder, {
    required String folderName,
    required String parentId,
    required String destName,
    String conflict = '',
    int totalFiles = 0,
    int skipped = 0,
    int expectedBytes = 0,
  }) async {
    if (folder.isEmpty || state.isRunning) return;
    final gen = ++_generation;
    final title = 'Uploading "$folderName"';
    state = UploadUiState(
      phase: UploadPhase.running,
      title: title,
      destName: destName,
      total: totalFiles,
      skipped: skipped,
      currentName: folder.isSaf ? 'Preparing files…' : folderName,
    );
    final platform = ref.read(mobileUploadPlatformProvider);
    await platform.setKeepAwake(true);
    try {
      final localPath = await platform.stagePickedFolder(
        folder,
        expectedBytes: expectedBytes,
      );
      if (!ref.mounted || gen != _generation) {
        await platform.clearTempFiles();
        return;
      }
      final id = await ref
          .read(uploadsApiProvider)
          .startFolderUpload(localPath, parentId: parentId, conflict: conflict);
      if (!ref.mounted || gen != _generation) {
        try {
          await ref.read(uploadsApiProvider).cancelUpload(id);
        } catch (_) {}
        await platform.clearTempFiles();
        return;
      }
      state = UploadUiState(
        phase: UploadPhase.running,
        jobId: id,
        title: title,
        destName: destName,
        total: totalFiles,
        skipped: skipped,
        currentName: folderName,
      );
      _startPolling(id, gen);
    } catch (e) {
      await platform.setKeepAwake(false);
      await platform.clearTempFiles();
      if (!ref.mounted || gen != _generation) return;
      if (e is BridgeException && e.code == 'cancelled') {
        state = const UploadUiState(phase: UploadPhase.cancelled);
        return;
      }
      state = UploadUiState(
        phase: UploadPhase.failed,
        title: title,
        destName: destName,
        error: e is BridgeException ? e.message : 'Could not start upload',
      );
    }
  }

  void _startPolling(String id, int gen) {
    _pollTimer?.cancel();
    _pollFailures = 0;
    _pollTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _pollOnce(id, gen),
    );
    unawaited(_pollOnce(id, gen));
  }

  Future<void> _pollOnce(String id, int gen) async {
    if (!ref.mounted || gen != _generation) {
      _pollTimer?.cancel();
      return;
    }
    try {
      final st = await ref.read(uploadsApiProvider).uploadStatus(id);
      if (!ref.mounted || gen != _generation) return;
      _pollFailures = 0;
      final phase = switch (st.state) {
        UploadState.running => UploadPhase.running,
        UploadState.done => UploadPhase.done,
        UploadState.cancelled => UploadPhase.cancelled,
        UploadState.failed => UploadPhase.failed,
      };
      state = UploadUiState(
        phase: phase,
        jobId: id,
        title: st.title.isEmpty ? state.title : st.title,
        destName: state.destName,
        total: st.total,
        done: st.done,
        skipped: st.skipped,
        failed: st.failed,
        currentName: st.currentName,
        error: st.error.isEmpty ? null : st.error,
      );
      if (phase != UploadPhase.running) {
        _pollTimer?.cancel();
        _pollTimer = null;
        final platform = ref.read(mobileUploadPlatformProvider);
        await platform.setKeepAwake(false);
        await platform.clearTempFiles();
        if (phase == UploadPhase.done && ref.mounted) {
          _refreshLibrary();
        }
      }
    } catch (_) {
      if (!ref.mounted || gen != _generation) return;
      _pollFailures++;
      if (_pollFailures >= _maxPollFailures) {
        _pollTimer?.cancel();
        _pollTimer = null;
        final platform = ref.read(mobileUploadPlatformProvider);
        await platform.setKeepAwake(false);
        await platform.clearTempFiles();
        if (!ref.mounted || gen != _generation) return;
        state = UploadUiState(
          phase: UploadPhase.failed,
          jobId: id,
          title: state.title,
          destName: state.destName,
          total: state.total,
          done: state.done,
          skipped: state.skipped,
          failed: state.failed,
          currentName: state.currentName,
          error: 'Lost connection to the TDrive engine',
        );
      }
    }
  }

  Future<void> cancel() async {
    final id = state.jobId;
    _pollTimer?.cancel();
    _pollTimer = null;
    _generation++;
    final platform = ref.read(mobileUploadPlatformProvider);
    await platform.cancelFolderStaging();
    if (id != null) {
      try {
        await ref.read(uploadsApiProvider).cancelUpload(id);
      } catch (_) {}
    }
    await platform.setKeepAwake(false);
    await platform.clearTempFiles();
    if (!ref.mounted) return;
    state = const UploadUiState(phase: UploadPhase.cancelled);
  }

  void dismiss() {
    if (state.isRunning) return;
    state = const UploadUiState();
  }

  void _refreshLibrary() {
    ref.invalidate(folderContentsProvider);
    ref.invalidate(albumsProvider);
    ref.invalidate(recentPageProvider);
    ref.invalidate(timelineProvider);
    ref.read(libraryVersionProvider.notifier).bump();
  }
}

final uploadControllerProvider =
    NotifierProvider<UploadController, UploadUiState>(UploadController.new);
