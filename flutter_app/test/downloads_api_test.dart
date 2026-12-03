import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/downloads.dart';

/// Records the last request and replies with a canned body/status.
class _Rec implements HttpClientAdapter {
  RequestOptions? last;
  String? body;
  int statusCode;
  _Rec(this.body, {this.statusCode = 200});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    return ResponseBody.fromString(body ?? '', statusCode);
  }

  @override
  void close({bool force = false}) {}
}

BridgeClient _client(_Rec r) => BridgeClient(
  Dio()..httpClientAdapter = r,
  baseUrl: 'http://127.0.0.1:1',
  token: 't',
);

void main() {
  test('startDownload POSTs msg_id and returns id', () async {
    final r = _Rec(jsonEncode({'id': 'dl-123'}), statusCode: 202);

    final id = await _client(r).startDownload(42);
    expect(id, 'dl-123');
    expect(r.last!.method, 'POST');
    expect(r.last!.path, endsWith('/v1/downloads'));
    expect(r.last!.headers['Authorization'], 'Bearer t');
    expect(jsonDecode(r.last!.data as String), {'msg_id': 42});
  });

  test(
    'startDownload 409 busy throws BridgeException with code busy',
    () async {
      final r = _Rec(
        jsonEncode({'error': 'another download is running', 'code': 'busy'}),
        statusCode: 409,
      );

      await expectLater(
        _client(r).startDownload(42),
        throwsA(
          isA<BridgeException>()
              .having((e) => e.code, 'code', 'busy')
              .having(
                (e) => e.message,
                'message',
                'another download is running',
              ),
        ),
      );
    },
  );

  test(
    'downloadStatus parses running, done with path, failed, cancelled',
    () async {
      final runningRec = _Rec(
        jsonEncode({'state': 'running', 'bytes': 512, 'total': 1024}),
      );
      final running = await _client(runningRec).downloadStatus('dl-1');
      expect(runningRec.last!.method, 'GET');
      expect(runningRec.last!.path, endsWith('/v1/downloads/dl-1'));
      expect(running.state, DownloadState.running);
      expect(running.bytes, 512);
      expect(running.total, 1024);
      expect(running.fraction, 0.5);

      final doneRec = _Rec(
        jsonEncode({
          'state': 'done',
          'bytes': 1024,
          'total': 1024,
          'path': '/tmp/cache/report.pdf',
        }),
      );
      final done = await _client(doneRec).downloadStatus('dl-1');
      expect(done.state, DownloadState.done);
      expect(done.path, '/tmp/cache/report.pdf');
      expect(done.fraction, 1.0);

      final failedRec = _Rec(
        jsonEncode({'state': 'failed', 'error': 'decryption failed'}),
      );
      final failed = await _client(failedRec).downloadStatus('dl-1');
      expect(failed.state, DownloadState.failed);
      expect(failed.error, 'decryption failed');
      expect(failed.fraction, isNull);

      final unknownRec = _Rec(jsonEncode({'state': 'mystery'}));
      final unknown = await _client(unknownRec).downloadStatus('dl-1');
      expect(unknown.state, DownloadState.failed);
    },
  );

  test('cancelDownload POSTs /v1/downloads/{id}/cancel', () async {
    final r = _Rec(jsonEncode({'state': 'cancelled'}));

    await _client(r).cancelDownload('dl-99');
    expect(r.last!.method, 'POST');
    expect(r.last!.path, endsWith('/v1/downloads/dl-99/cancel'));
    expect(r.last!.headers['Authorization'], 'Bearer t');
  });
}
