import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/media.dart';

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
  test('fromJson reads every field, missing strings default to empty', () {
    final s = MediaStream.fromJson({
      'token': 'tok',
      'url': 'http://x/v.mp4',
      'hls_url': 'http://x/v.m3u8',
      'thumbnail_url': 'http://x/t.jpg',
      'mime_type': 'video/mp4',
      'supports_range': true,
      'name': 'clip.mp4',
    });
    expect(s.token, 'tok');
    expect(s.url, 'http://x/v.mp4');
    expect(s.hlsUrl, 'http://x/v.m3u8');
    expect(s.thumbnailUrl, 'http://x/t.jpg');
    expect(s.mimeType, 'video/mp4');
    expect(s.supportsRange, isTrue);
    expect(s.name, 'clip.mp4');

    final empty = MediaStream.fromJson({'token': 't'});
    expect(empty.url, '');
    expect(empty.hlsUrl, '');
    expect(empty.thumbnailUrl, '');
    expect(empty.mimeType, '');
    expect(empty.name, '');
    expect(empty.supportsRange, isFalse);
  });

  test('playUrl prefers hlsUrl when non-empty, else url', () {
    final withHls = MediaStream.fromJson({
      'token': 't',
      'url': 'http://x/v.mp4',
      'hls_url': 'http://x/v.m3u8',
    });
    expect(withHls.playUrl, 'http://x/v.m3u8');

    final noHls = MediaStream.fromJson({'token': 't', 'url': 'http://x/v.mp4'});
    expect(noHls.playUrl, 'http://x/v.mp4');
  });

  test(
    'openMedia posts msg_id to /v1/media/open and parses the stream',
    () async {
      final r = _Rec(
        jsonEncode({
          'token': 'tok',
          'url': 'http://x/v.mp4',
          'hls_url': '',
          'thumbnail_url': 'http://x/t.jpg',
          'mime_type': 'video/mp4',
          'supports_range': true,
          'name': 'clip.mp4',
        }),
      );
      final s = await _client(r).openMedia(5);
      expect(r.last!.method, 'POST');
      expect(r.last!.path, endsWith('/v1/media/open'));
      expect(jsonDecode(r.last!.data as String), {'msg_id': 5});
      expect(s.token, 'tok');
      expect(s.playUrl, 'http://x/v.mp4');
    },
  );

  test('closeMedia posts the token to /v1/media/close', () async {
    final r = _Rec('{"ok":true}');
    await _client(r).closeMedia('tok');
    expect(r.last!.method, 'POST');
    expect(r.last!.path, endsWith('/v1/media/close'));
    expect(jsonDecode(r.last!.data as String), {'token': 'tok'});
  });

  test('a 503 JSON error raises BridgeException with its message', () async {
    final r = _Rec(
      jsonEncode({'code': 'unavailable', 'error': 'engine not ready'}),
      statusCode: 503,
    );
    await expectLater(
      _client(r).openMedia(5),
      throwsA(
        isA<BridgeException>().having(
          (e) => e.message,
          'message',
          'engine not ready',
        ),
      ),
    );
  });
}
