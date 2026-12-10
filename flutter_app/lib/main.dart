import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api/bridge_client.dart';
import 'bridge/launcher.dart';
import 'state/download_controller.dart';
import 'state/files_providers.dart';
import 'state/gallery_providers.dart';
import 'state/session.dart';
import 'state/sync_controller.dart';
import 'state/trash_providers.dart';
import 'state/upload_controller.dart';
import 'ui/root_gate.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(const DefaultMobileUploadPlatform().clearTempFiles());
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
        syncApiProvider.overrideWith((ref) => ref.watch(bridgeClientProvider)),
        filesApiProvider.overrideWith((ref) => ref.watch(bridgeClientProvider)),
        downloadsApiProvider.overrideWith(
          (ref) => ref.watch(bridgeClientProvider),
        ),
        trashApiProvider.overrideWith((ref) => ref.watch(bridgeClientProvider)),
        uploadsApiProvider.overrideWith(
          (ref) => ref.watch(bridgeClientProvider),
        ),
      ],
      child: MaterialApp(
        title: 'TDrive Flutter',
        theme: buildTheme(),
        home: const RootGate(),
      ),
    ),
  );
}
