import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api/bridge_client.dart';
import 'ui/timeline_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  const bridgeUrl = String.fromEnvironment(
    'BRIDGE_URL',
    defaultValue: 'http://127.0.0.1:3999',
  );
  const bridgeToken = String.fromEnvironment('BRIDGE_TOKEN', defaultValue: '');

  final client = BridgeClient(Dio(), baseUrl: bridgeUrl, token: bridgeToken);

  runApp(
    ProviderScope(
      overrides: [galleryApiProvider.overrideWithValue(client)],
      child: MaterialApp(
        title: 'TDrive Flutter',
        theme: ThemeData(
          colorSchemeSeed: Colors.indigo,
          brightness: Brightness.dark,
          useMaterial3: true,
        ),
        home: const TimelineScreen(),
      ),
    ),
  );
}
