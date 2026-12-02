import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/cache.dart';

class _Rec implements HttpClientAdapter {
  RequestOptions? last;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    final reply = options.path.endsWith('clear')
        ? '{"ok":true}'
        : File('test/fixtures/cache_usage.json').readAsStringSync();
    return ResponseBody.fromString(reply, 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('usage golden parses', () {
    final u = CacheUsage.fromJson(
      jsonDecode(File('test/fixtures/cache_usage.json').readAsStringSync())
          as Map<String, dynamic>,
    );
    expect(u.usedBytes, 5);
    expect(u.maxBytes, 1073741824);
    expect(u.entries, 1);
  });

  test('labels', () {
    CacheUsage u(int b) => CacheUsage(usedBytes: b, maxBytes: 1, entries: 0);
    expect(u(5).label, '5 B');
    expect(u(2048).label, '2 KB');
    expect(u(42 * 1024 * 1024).label, '42 MB');
    expect(u(3 * 1024 * 1024 * 1024).label, '3.0 GB');
  });

  test('client hits the right routes', () async {
    final r = _Rec();
    final c = BridgeClient(
      Dio()..httpClientAdapter = r,
      baseUrl: 'http://127.0.0.1:1',
      token: 't',
    );
    expect((await c.cacheUsage()).entries, 1);
    expect(r.last!.path, endsWith('/v1/cache'));
    await c.clearCache();
    expect(r.last!.method, 'POST');
    expect(r.last!.path, endsWith('/v1/cache/clear'));
  });
}
