import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api/bridge_client.dart';
import 'bridge/launcher.dart';
import 'state/gallery_providers.dart';
import 'state/session.dart';
import 'ui/root_gate.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = 80 << 20
    ..maximumSize = 600;

  runApp(
    ProviderScope(
      overrides: [
        galleryApiProvider.overrideWith(
          (ref) => ref.watch(bridgeClientProvider),
        ),
        authApiProvider.overrideWith((ref) => ref.watch(bridgeClientProvider)),
        driveApiProvider.overrideWith((ref) => ref.watch(bridgeClientProvider)),
        cacheApiProvider.overrideWith((ref) => ref.watch(bridgeClientProvider)),
        mediaApiProvider.overrideWith((ref) => ref.watch(bridgeClientProvider)),
      ],
      child: MaterialApp(
        title: 'TDrive Flutter',
        theme: ThemeData(
          colorSchemeSeed: Colors.indigo,
          brightness: Brightness.dark,
          useMaterial3: true,
        ),
        home: const RootGate(),
      ),
    ),
  );
}
