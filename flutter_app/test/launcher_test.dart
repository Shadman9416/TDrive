import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/bridge/launcher.dart';

void main() {
  test('parses the start line', () {
    final i = parseStartResult('{"port":4321,"token":"abc"}');
    expect(i.port, 4321);
    expect(i.token, 'abc');
    expect(i.baseUrl, 'http://127.0.0.1:4321');
  });

  test('engine error becomes BridgeException', () {
    expect(
      () => parseStartResult('{"error":"lock held"}'),
      throwsA(
        isA<BridgeException>()
            .having((e) => e.code, 'code', 'engine')
            .having((e) => e.message, 'message', 'lock held'),
      ),
    );
  });

  test('garbage and incomplete replies are rejected', () {
    for (final raw in ['', 'nope', '[]', '{"port":1}', '{"token":"t"}']) {
      expect(() => parseStartResult(raw), throwsA(isA<BridgeException>()));
    }
  });
}
