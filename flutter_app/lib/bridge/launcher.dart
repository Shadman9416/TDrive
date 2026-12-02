import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../api/bridge_client.dart';

class BridgeInfo {
  final int port;
  final String token;

  const BridgeInfo({required this.port, required this.token});

  String get baseUrl => 'http://127.0.0.1:$port';

  factory BridgeInfo.fromJson(Map<String, dynamic> j) =>
      BridgeInfo(port: j['port'] as int, token: j['token'] as String);
}

/// Decodes the JSON returned by TDriveBridgeStart. Throws BridgeException
/// with code 'engine' when the Go side reports an error or returns garbage.
BridgeInfo parseStartResult(String raw) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    throw const BridgeException('engine', 'Engine returned an invalid reply');
  }
  if (decoded is! Map<String, dynamic>) {
    throw const BridgeException('engine', 'Engine returned an invalid reply');
  }
  final error = decoded['error'];
  if (error is String) throw BridgeException('engine', error);
  if (decoded['port'] is! int || decoded['token'] is! String) {
    throw const BridgeException('engine', 'Engine returned an invalid reply');
  }
  return BridgeInfo.fromJson(decoded);
}

abstract class BridgeLauncher {
  Future<BridgeInfo> start();
}

typedef _StartC = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _FreeC = Void Function(Pointer<Utf8>);
typedef _FreeDart = void Function(Pointer<Utf8>);

/// Loads libtdrive_bridge.so (built by CI into jniLibs) and starts the Go
/// engine. The Go side is process-wide and idempotent, so calling start()
/// again after an Activity restart returns the same port and token.
class FfiBridgeLauncher implements BridgeLauncher {
  @override
  Future<BridgeInfo> start() async {
    final data = await getApplicationSupportDirectory();
    final cache = await getApplicationCacheDirectory();
    final DynamicLibrary lib;
    try {
      lib = DynamicLibrary.open('libtdrive_bridge.so');
    } on ArgumentError {
      throw const BridgeException('engine', 'TDrive engine library missing');
    }
    final start = lib.lookupFunction<_StartC, _StartC>('TDriveBridgeStart');
    final free = lib.lookupFunction<_FreeC, _FreeDart>('TDriveBridgeFree');
    await Directory(data.path).create(recursive: true);
    final d = data.path.toNativeUtf8();
    final c = cache.path.toNativeUtf8();
    try {
      final out = start(d, c);
      try {
        return parseStartResult(out.toDartString());
      } finally {
        free(out);
      }
    } finally {
      malloc.free(d);
      malloc.free(c);
    }
  }
}

final bridgeLauncherProvider = Provider<BridgeLauncher>(
  (ref) => FfiBridgeLauncher(),
);

final bridgeInfoProvider = FutureProvider<BridgeInfo>(
  (ref) => ref.watch(bridgeLauncherProvider).start(),
  retry: (retryCount, error) => null,
);

/// The real client, built once the engine has started. Only read after
/// bridgeInfoProvider has data (RootGate guarantees that).
final bridgeClientProvider = Provider<BridgeClient>((ref) {
  final info = ref.watch(bridgeInfoProvider).requireValue;
  return BridgeClient(Dio(), baseUrl: info.baseUrl, token: info.token);
});
