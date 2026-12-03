import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/downloads.dart';
import 'package:tdrive_flutter/models/files.dart';
import 'package:tdrive_flutter/state/download_controller.dart';

class _FakeDownloadsApi implements DownloadsApi {
  final List<DownloadStatus> statuses;
  Object? startError;
  String nextId = 'dl-1';
  int statusCalls = 0;
  final List<String> cancelledIds = [];

  _FakeDownloadsApi([List<DownloadStatus>? statuses])
    : statuses = List.of(statuses ?? const []);

  @override
  Future<String> startDownload(int msgId) async {
    if (startError != null) {
      throw startError!;
    }
    return nextId;
  }

  @override
  Future<DownloadStatus> downloadStatus(String id) async {
    statusCalls++;
    if (statuses.isEmpty) {
      return const DownloadStatus(state: DownloadState.running);
    }
    if (statuses.length == 1) {
      return statuses.first;
    }
    return statuses.removeAt(0);
  }

  @override
  Future<void> cancelDownload(String id) async {
    cancelledIds.add(id);
  }
}

DriveFile _sampleFile({int msgId = 7, int size = 1024}) => DriveFile(
  msgId: msgId,
  name: 'report.pdf',
  size: size,
  uploadTime: DateTime.utc(2026, 12, 3),
);

ProviderContainer _makeContainer(
  DownloadsApi api, {
  Duration pollInterval = Duration.zero,
}) {
  final container = ProviderContainer(
    overrides: [
      downloadsApiProvider.overrideWithValue(api),
      downloadPollIntervalProvider.overrideWithValue(pollInterval),
    ],
  );
  return container;
}

void main() {
  test('polls running progress then transitions to done', () async {
    final api = _FakeDownloadsApi([
      const DownloadStatus(
        state: DownloadState.running,
        bytes: 256,
        total: 1024,
      ),
      const DownloadStatus(
        state: DownloadState.done,
        bytes: 1024,
        total: 1024,
        path: '/tmp/report.pdf',
      ),
    ]);
    final container = _makeContainer(api);
    addTearDown(container.dispose);

    final phases = <DownloadPhase>[];
    container.listen(
      downloadControllerProvider,
      (_, next) => phases.add(next.phase),
      fireImmediately: true,
    );

    await container
        .read(downloadControllerProvider.notifier)
        .start(_sampleFile());
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final state = container.read(downloadControllerProvider);
    expect(state.phase, DownloadPhase.done);
    expect(state.bytes, 1024);
    expect(state.total, 1024);
    expect(state.path, '/tmp/report.pdf');
    expect(
      phases,
      containsAllInOrder([
        DownloadPhase.idle,
        DownloadPhase.starting,
        DownloadPhase.running,
        DownloadPhase.done,
      ]),
    );
    expect(api.statusCalls, 2);
  });

  test('cancel stops polling and calls cancelDownload', () async {
    final api = _FakeDownloadsApi([
      const DownloadStatus(
        state: DownloadState.running,
        bytes: 100,
        total: 1024,
      ),
    ]);
    final container = _makeContainer(
      api,
      pollInterval: const Duration(milliseconds: 50),
    );
    addTearDown(container.dispose);

    await container
        .read(downloadControllerProvider.notifier)
        .start(_sampleFile());
    await container.read(downloadControllerProvider.notifier).cancel();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    final state = container.read(downloadControllerProvider);
    expect(state.phase, DownloadPhase.cancelled);
    expect(api.cancelledIds, ['dl-1']);
    expect(api.statusCalls, 0);
  });

  test('failed status surfaces error message', () async {
    final api = _FakeDownloadsApi([
      const DownloadStatus(
        state: DownloadState.failed,
        error: 'Decryption failed',
      ),
    ]);
    final container = _makeContainer(api);
    addTearDown(container.dispose);

    await container
        .read(downloadControllerProvider.notifier)
        .start(_sampleFile());
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final state = container.read(downloadControllerProvider);
    expect(state.phase, DownloadPhase.failed);
    expect(state.error, 'Decryption failed');
  });

  test('maps busy BridgeException to friendly message', () async {
    final api = _FakeDownloadsApi()
      ..startError = const BridgeException(
        'busy',
        'another download is running',
      );
    final container = _makeContainer(api);
    addTearDown(container.dispose);

    await container
        .read(downloadControllerProvider.notifier)
        .start(_sampleFile());

    final state = container.read(downloadControllerProvider);
    expect(state.phase, DownloadPhase.failed);
    expect(state.error, 'Another download is running');
  });

  test('dispose stops pending poll timer', () async {
    final api = _FakeDownloadsApi();
    final container = _makeContainer(
      api,
      pollInterval: const Duration(milliseconds: 30),
    );

    await container
        .read(downloadControllerProvider.notifier)
        .start(_sampleFile());
    container.dispose();

    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(api.statusCalls, 0);
  });
}
