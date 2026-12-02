import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/auth.dart';
import 'package:tdrive_flutter/models/drives.dart';

Map<String, dynamic> fx(String n) =>
    jsonDecode(File('test/fixtures/$n').readAsStringSync())
        as Map<String, dynamic>;

class Recorder implements HttpClientAdapter {
  RequestOptions? last;
  String? body;
  int status;
  String reply;
  Recorder(this.status, this.reply);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    body = options.data as String?;
    return ResponseBody.fromString(reply, status);
  }

  @override
  void close({bool force = false}) {}
}

BridgeClient client(Recorder r) => BridgeClient(
  Dio()..httpClientAdapter = r,
  baseUrl: 'http://127.0.0.1:1',
  token: 'tok',
);

void main() {
  test('auth state golden', () {
    final a = AuthState.fromJson(fx('auth_status.json'));
    expect(a.setup, 'ready');
    expect(a.stage, AuthStage.waitingPassword);
    expect(a.codeRejected, true);
    expect(a.hint, 'first pet');
    expect(a.needsSetup, false);
  });

  test('drive goldens keep big ids', () {
    final s = DriveState.fromJson(fx('drive_state.json'));
    expect(s.isReady, true);
    expect(s.activeChannelId, 1152921504606846976);
    final c = (fx('candidates.json')['candidates'] as List)
        .map((e) => DriveCandidate.fromJson(e as Map<String, dynamic>))
        .toList();
    expect(c.first.id, 1152921504606846976);
    expect(c.first.recommended, true);
    expect(c.last.recommended, false);
    final d = (fx('drives.json')['drives'] as List)
        .map((e) => DriveInfo.fromJson(e as Map<String, dynamic>))
        .toList();
    expect(d.length, 2);
    expect(d.first.isActive, true);
  });

  test('POST sends bearer, json body and accepts 202', () async {
    final r = Recorder(202, '{"ok":true}');
    await client(r).submitPhone('+1');
    expect(r.last!.method, 'POST');
    expect(r.last!.path, 'http://127.0.0.1:1/v1/auth/phone');
    expect(r.last!.headers['Authorization'], 'Bearer tok');
    expect(jsonDecode(r.body!), {'phone': '+1'});
  });

  test('409 maps to conflict', () async {
    final r = Recorder(409, '{"error":"busy","code":"conflict"}');
    expect(
      client(r).submitCode('1'),
      throwsA(
        isA<BridgeException>()
            .having((e) => e.code, 'code', 'conflict')
            .having((e) => e.message, 'message', 'busy'),
      ),
    );
  });

  test('select sends big id exactly', () async {
    final r = Recorder(200, '{"ok":true}');
    await client(r).selectDrive(1152921504606846976);
    expect(r.body, contains('1152921504606846976'));
  });

  test('candidates empty list', () async {
    final r = Recorder(200, '{"candidates":[]}');
    expect(await client(r).candidates(), isEmpty);
  });
}
