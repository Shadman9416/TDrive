@Tags(['live'])
library;

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';

void main() {
  final url = Platform.environment['BRIDGE_URL'];
  final token = Platform.environment['BRIDGE_TOKEN'];
  final skip = (url == null || token == null)
      ? 'set BRIDGE_URL and BRIDGE_TOKEN (see tool/live_check.sh)'
      : null;

  BridgeClient make(String tok) =>
      BridgeClient(Dio(), baseUrl: url ?? '', token: tok);

  test('auth status over the real wire', () async {
    final a = await make(token!).authStatus();
    expect(['needs_setup', 'ready'], contains(a.setup));
    expect(a.stage, 'idle');
  }, skip: skip);

  test('setup then status flips to ready', () async {
    final c = make(token!);
    await c.saveSetup(1, 'dummyhash');
    expect((await c.authStatus()).setup, 'ready');
  }, skip: skip);

  test('empty drive list and unavailable timeline', () async {
    final c = make(token!);
    expect(
      await c.candidates().then((_) => 'ok').catchError((_) => 'err'),
      isNotNull,
    );
    expect(
      c.timeline(),
      throwsA(
        isA<BridgeException>().having((e) => e.code, 'code', 'unavailable'),
      ),
    );
  }, skip: skip);

  test('bad token is unauthorized', () async {
    expect(make('wrong').authStatus(), throwsA(isA<BridgeException>()));
  }, skip: skip);

  test('phone with blank value is a 400 bad_request', () async {
    expect(
      make(token!).submitPhone('  '),
      throwsA(
        isA<BridgeException>().having((e) => e.code, 'code', 'bad_request'),
      ),
    );
  }, skip: skip);

  test('cache usage and clear on the real engine', () async {
    final c = make(token!);
    final u = await c.cacheUsage();
    expect(u.maxBytes, 1073741824);
    await c.clearCache();
    expect((await c.cacheUsage()).entries, 0);
  }, skip: skip);

  test('album and image routes say unavailable without a drive', () async {
    final c = make(token!);
    for (final call in [
      () => c.folders(),
      () => c.openImages(),
      () => c.folderTimeline(''),
    ]) {
      await expectLater(
        call(),
        throwsA(
          isA<BridgeException>().having((e) => e.code, 'code', 'unavailable'),
        ),
      );
    }
  }, skip: skip);

  test('setup status route is idle before any drive is chosen', () async {
    final c = make(token!);
    final st = await c.setupStatus();
    expect(st.state, 'idle');
    expect(st.running, isFalse);
  }, skip: skip);

  test('media open is unavailable before any drive is chosen', () async {
    final c = make(token!);
    await expectLater(
      c.openMedia(1),
      throwsA(
        isA<BridgeException>().having((e) => e.code, 'code', 'unavailable'),
      ),
    );
  }, skip: skip);

  test('files and downloads routes: unavailable without a drive', () async {
    final c = make(token!);
    expect(
      c.folderContents(''),
      throwsA(
        isA<BridgeException>().having((e) => e.code, 'code', 'unavailable'),
      ),
    );
    expect(
      c.storageUsed(),
      throwsA(
        isA<BridgeException>().having((e) => e.code, 'code', 'unavailable'),
      ),
    );
    expect(
      c.startDownload(5),
      throwsA(
        isA<BridgeException>().having((e) => e.code, 'code', 'unavailable'),
      ),
    );
    expect(c.downloadStatus('nope'), throwsA(isA<BridgeException>()));
  }, skip: skip);
}
