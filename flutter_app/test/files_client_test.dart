import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';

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
  test(
    'folderContents root request omits parent query param and sends auth',
    () async {
      final r = _Rec(
        jsonEncode({
          'folders': [
            {'id': 'f-1', 'name': 'Photos', 'parent_id': ''},
          ],
          'files': [
            {
              'msg_id': 42,
              'name': 'notes.txt',
              'size': 512,
              'parent_id': '',
              'upload_time': 1700000000,
              'encrypted': false,
              'plaintext_size': 0,
              'revision': 1,
            },
          ],
        }),
      );

      final contents = await _client(r).folderContents('');
      expect(r.last!.method, 'GET');
      expect(r.last!.path, endsWith('/v1/files/folder'));
      expect(r.last!.queryParameters.containsKey('parent'), isFalse);
      expect(r.last!.headers['Authorization'], 'Bearer t');

      expect(contents.folders, hasLength(1));
      expect(contents.folders.first.name, 'Photos');
      expect(contents.files, hasLength(1));
      expect(contents.files.first.msgId, 42);
    },
  );

  test('folderContents nested request sends parent query param', () async {
    final r = _Rec(jsonEncode({'folders': [], 'files': []}));

    await _client(r).folderContents('folder-99');
    expect(r.last!.method, 'GET');
    expect(r.last!.path, endsWith('/v1/files/folder'));
    expect(r.last!.queryParameters, {'parent': 'folder-99'});
    expect(r.last!.headers['Authorization'], 'Bearer t');
  });

  test('folderContents HTTP 500 JSON error throws BridgeException', () async {
    final r = _Rec(
      jsonEncode({'error': 'x', 'code': 'internal'}),
      statusCode: 500,
    );

    await expectLater(
      _client(r).folderContents(''),
      throwsA(
        isA<BridgeException>()
            .having((e) => e.code, 'code', 'internal')
            .having((e) => e.message, 'message', 'x'),
      ),
    );
  });

  test('storageUsed calls /v1/files/storage and parses used_bytes', () async {
    final r = _Rec(jsonEncode({'used_bytes': 123456}));

    final used = await _client(r).storageUsed();
    expect(r.last!.method, 'GET');
    expect(r.last!.path, endsWith('/v1/files/storage'));
    expect(r.last!.headers['Authorization'], 'Bearer t');
    expect(used, 123456);
  });
}
