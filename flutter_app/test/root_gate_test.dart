import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/images.dart';
import 'package:tdrive_flutter/bridge/launcher.dart';
import 'package:tdrive_flutter/models/auth.dart';
import 'package:tdrive_flutter/models/drives.dart';
import 'package:tdrive_flutter/models/gallery.dart';
import 'package:tdrive_flutter/state/session.dart';
import 'package:tdrive_flutter/ui/app_shell.dart';
import 'package:tdrive_flutter/ui/root_gate.dart';

class _FakeAuthApi implements AuthApi {
  AuthState status;
  int? savedApiId;
  String? savedApiHash;

  _FakeAuthApi(this.status);

  @override
  Future<AuthState> authStatus() async => status;

  @override
  Future<void> saveSetup(int apiId, String apiHash) async {
    savedApiId = apiId;
    savedApiHash = apiHash;
    status = const AuthState(
      setup: 'ready',
      stage: AuthStage.idle,
      signedIn: false,
      codeRejected: false,
      hint: '',
      error: '',
    );
  }

  @override
  Future<void> submitPhone(String phone) async {}

  @override
  Future<void> logout() async {}

  @override
  Future<void> submitCode(String code) async {}

  @override
  Future<void> submitPassword(String password) async {}
}

class _FakeDriveApi implements DriveApi {
  @override
  Future<SetupStatus> setupStatus() async => const SetupStatus();

  DriveState driveState;
  List<DriveCandidate> driveCandidates;

  _FakeDriveApi({
    this.driveState = const DriveState(status: 'ready', activeChannelId: 1),
    this.driveCandidates = const [],
  });

  @override
  Future<DriveState> prepareDrive() async => driveState;

  @override
  Future<List<DriveCandidate>> candidates() async => driveCandidates;

  @override
  Future<void> selectDrive(int id) async {}

  @override
  Future<void> createDrive() async {}
}

class _FakeGalleryApi implements GalleryApi {
  @override
  Future<List<GalleryFolder>> folders() async => [];
  @override
  Future<GalleryTimeline> folderTimeline(String folderId) async =>
      throw UnimplementedError();
  @override
  Future<GalleryPage> folderPage(
    String folderId, {
    String? cursor,
    int limit = 100,
  }) async => throw UnimplementedError();
  @override
  Future<ImageSession> openImages() async =>
      const ImageSession(baseUrl: 'http://x/g/t', token: 't', channelId: 1);

  @override
  Future<GalleryTimeline> timeline() async => const GalleryTimeline(
    channelId: 1,
    generation: 'gen-1',
    totalCount: 0,
    pageSize: 100,
    buckets: [],
    anchors: [],
  );

  @override
  Future<GalleryPage> page({String? cursor, int limit = 100}) {
    throw UnimplementedError();
  }
}

Widget _buildApp({
  required _FakeAuthApi authApi,
  required _FakeDriveApi driveApi,
  _FakeGalleryApi? galleryApi,
  Future<BridgeInfo> Function(Ref)? bridgeOverride,
}) {
  return ProviderScope(
    overrides: [
      bridgeInfoProvider.overrideWith(
        bridgeOverride ?? (ref) async => const BridgeInfo(port: 1, token: 't'),
      ),
      authApiProvider.overrideWithValue(authApi),
      driveApiProvider.overrideWithValue(driveApi),
      galleryApiProvider.overrideWithValue(galleryApi ?? _FakeGalleryApi()),
      sessionPollIntervalProvider.overrideWithValue(Duration.zero),
    ],
    child: const MaterialApp(home: RootGate()),
  );
}

void main() {
  testWidgets('engine start failure shows message and Retry', (tester) async {
    var attempts = 0;
    final authApi = _FakeAuthApi(
      const AuthState(
        setup: 'ready',
        stage: AuthStage.idle,
        signedIn: false,
        codeRejected: false,
        hint: '',
        error: '',
      ),
    );

    await tester.pumpWidget(
      _buildApp(
        authApi: authApi,
        driveApi: _FakeDriveApi(),
        bridgeOverride: (ref) async {
          attempts++;
          if (attempts == 1) {
            throw const BridgeException('engine', 'Failed to start engine');
          }
          return const BridgeInfo(port: 1, token: 't');
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Failed to start engine'), findsOneWidget);
    final retryButton = find.widgetWithText(ElevatedButton, 'Retry');
    expect(retryButton, findsOneWidget);

    await tester.tap(retryButton);
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.text('Send code'), findsOneWidget);
  });

  testWidgets('setup phase shown when needs_setup and transitions to phone', (
    tester,
  ) async {
    final authApi = _FakeAuthApi(
      const AuthState(
        setup: 'needs_setup',
        stage: AuthStage.idle,
        signedIn: false,
        codeRejected: false,
        hint: '',
        error: '',
      ),
    );

    await tester.pumpWidget(
      _buildApp(authApi: authApi, driveApi: _FakeDriveApi()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Get these from my.telegram.org'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Telegram API ID'),
      '12345',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'API hash'),
      'hash-secret',
    );
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
    await tester.pumpAndSettle();

    expect(authApi.savedApiId, 12345);
    expect(authApi.savedApiHash, 'hash-secret');
    expect(find.text('Send code'), findsOneWidget);
  });

  testWidgets('already signed in and drive ready shows timeline screen', (
    tester,
  ) async {
    final authApi = _FakeAuthApi(
      const AuthState(
        setup: 'ready',
        stage: AuthStage.idle,
        signedIn: true,
        codeRejected: false,
        hint: '',
        error: '',
      ),
    );

    await tester.pumpWidget(
      _buildApp(authApi: authApi, driveApi: _FakeDriveApi()),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AppShell), findsOneWidget);
    expect(find.text('Photos'), findsWidgets);
  });

  testWidgets('signed in with selection_required shows drive picker', (
    tester,
  ) async {
    final authApi = _FakeAuthApi(
      const AuthState(
        setup: 'ready',
        stage: AuthStage.idle,
        signedIn: true,
        codeRejected: false,
        hint: '',
        error: '',
      ),
    );
    final driveApi = _FakeDriveApi(
      driveState: const DriveState(
        status: 'selection_required',
        activeChannelId: 0,
      ),
      driveCandidates: const [
        DriveCandidate(
          id: 42,
          title: 'Personal Drive',
          createdAt: 1000,
          hasActivity: true,
          recommended: true,
        ),
      ],
    );

    await tester.pumpWidget(_buildApp(authApi: authApi, driveApi: driveApi));
    await tester.pumpAndSettle();

    expect(find.text('Choose your drive'), findsOneWidget);
    expect(find.text('Personal Drive'), findsOneWidget);
    expect(find.text('Recommended'), findsOneWidget);
  });
}
