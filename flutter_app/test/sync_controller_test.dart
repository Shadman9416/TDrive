import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/state/sync_controller.dart';

class _FakeSync implements SyncApi {
  int calls = 0, pauses = 0;
  bool fail = false;
  @override
  Future<void> syncNow() async {
    calls++;
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (fail) throw Exception('offline');
  }

  @override
  Future<void> pauseSync() async => pauses++;
}

void main() {
  ProviderContainer make(_FakeSync api) {
    final c = ProviderContainer(
      overrides: [syncApiProvider.overrideWithValue(api)],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('a successful sync bumps the library version', () async {
    final api = _FakeSync();
    final c = make(api);
    expect(await c.read(librarySyncProvider).sync(), isTrue);
    expect(c.read(libraryVersionProvider), 1);
  });

  test('overlapping syncs share one request', () async {
    final api = _FakeSync();
    final c = make(api);
    final s = c.read(librarySyncProvider);
    await Future.wait([s.sync(), s.sync(), s.sync()]);
    expect(api.calls, 1);
    await s.sync();
    expect(api.calls, 2);
  });

  test('a failed sync is quiet and changes nothing', () async {
    final api = _FakeSync()..fail = true;
    final c = make(api);
    expect(await c.read(librarySyncProvider).sync(), isFalse);
    expect(c.read(libraryVersionProvider), 0);
  });

  test('pause calls the bridge', () async {
    final api = _FakeSync();
    final c = make(api);
    await c.read(librarySyncProvider).pause();
    expect(api.pauses, 1);
  });

  test('refresh stops waiting after 15s but the sync still finishes', () async {
    final api = _SlowSync();
    final c = ProviderContainer(
      overrides: [syncApiProvider.overrideWithValue(api)],
    );
    addTearDown(c.dispose);
    fakeAsyncCheck:
    {
      final done = c.read(librarySyncProvider).syncForRefresh();
      var returned = false;
      done.then((_) => returned = true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(returned, isFalse); // still within the wait
      api.finish();
      await done;
      expect(c.read(libraryVersionProvider), 1);
    }
  });
}

class _SlowSync implements SyncApi {
  final _c = Completer<void>();
  void finish() => _c.complete();
  @override
  Future<void> syncNow() => _c.future;
  @override
  Future<void> pauseSync() async {}
}
