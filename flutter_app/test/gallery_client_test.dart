import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/models/images.dart';

class _Rec implements HttpClientAdapter {
  RequestOptions? last;
  int status;
  String reply;
  _Rec(this.reply, [this.status = 200]);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    return ResponseBody.fromString(reply, status);
  }

  @override
  void close({bool force = false}) {}
}

String fx(String n) => File('test/fixtures/$n').readAsStringSync();

BridgeClient mk(HttpClientAdapter r) => BridgeClient(
  Dio()..httpClientAdapter = r,
  baseUrl: 'http://127.0.0.1:1',
  token: 't',
);

GalleryItem item() {
  final page = GalleryPage.fromJson(
    jsonDecode(fx('page.json')) as Map<String, dynamic>,
  );
  return page.items.first;
}

void main() {
  test('image session golden and url builders', () {
    final s = ImageSession.fromJson(
      jsonDecode(fx('images_open.json')) as Map<String, dynamic>,
    );
    expect(s.channelId, 1152921504606846976);
    expect(s.baseUrl, 'http://127.0.0.1:5555/gallery/tok123');
    final i = item();
    expect(
      s.thumbnailUrl(i),
      '${s.baseUrl}/${i.msgId}/thumbnail?revision=${i.revision}',
    );
    expect(s.previewUrl(i), contains('/preview?revision='));
    expect(s.originalUrl(i), contains('/original?revision='));
  });

  test('folders list parses, root id maps to "root" in paths', () async {
    final r = _Rec(fx('folders.json'));
    final c = mk(r);
    final f = await c.folders();
    expect(f.length, 2);
    expect(f.first.folderId, '');
    expect(r.last!.path, endsWith('/v1/gallery/folders'));

    r.reply = fx('timeline.json');
    await c.folderTimeline('');
    expect(r.last!.path, endsWith('/v1/gallery/folder/root/timeline'));
    await c.folderTimeline('a b/c');
    expect(r.last!.path, endsWith('/folder/a%20b%2Fc/timeline'));

    r.reply = fx('page.json');
    await c.folderPage('f-2', cursor: 'cur', limit: 50);
    expect(r.last!.path, endsWith('/v1/gallery/folder/f-2/page'));
    expect(r.last!.queryParameters, {'limit': 50, 'cursor': 'cur'});
  });

  test('openImages is a POST', () async {
    final r = _Rec(fx('images_open.json'));
    final s = await mk(r).openImages();
    expect(r.last!.method, 'POST');
    expect(r.last!.path, endsWith('/v1/gallery/images/open'));
    expect(s.token, 'tok123');
  });

  test('503 unavailable maps to BridgeException', () async {
    final r = _Rec('{"error":"no active drive","code":"unavailable"}', 503);
    for (final call in [
      () => mk(r).folders(),
      () => mk(r).openImages(),
      () => mk(r).folderTimeline(''),
    ]) {
      expect(
        call(),
        throwsA(
          isA<BridgeException>().having((e) => e.code, 'code', 'unavailable'),
        ),
      );
    }
  });
}
