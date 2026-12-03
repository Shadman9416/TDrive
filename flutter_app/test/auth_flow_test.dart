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
  Object? phoneError;
  String expectedCode = '12345';

  _FakeAuthApi(this.status, {this.phoneError});

  @override
  Future<AuthState> authStatus() async => status;

  @override
  Future<void> saveSetup(int apiId, String apiHash) async {}

  @override
  Future<void> logout() async {}

  @override
  Future<void> submitPhone(String phone) async {
    if (phoneError != null) {
      throw phoneError!;
    }
    status = const AuthState(
      setup: 'ready',
      stage: AuthStage.waitingCode,
      signedIn: false,
      codeRejected: false,
      hint: '',
      error: '',
    );
  }

  @override
  Future<void> submitCode(String code) async {
    if (code != expectedCode) {
      status = const AuthState(
        setup: 'ready',
        stage: AuthStage.waitingCode,
        signedIn: false,
        codeRejected: true,
        hint: '',
        error: '',
      );
      return;
    }
    status = const AuthState(
      setup: 'ready',
      stage: AuthStage.idle,
      signedIn: true,
      codeRejected: false,
      hint: '',
      error: '',
    );
  }

  @override
  Future<void> submitPassword(String password) async {
    status = const AuthState(
      setup: 'ready',
      stage: AuthStage.idle,
      signedIn: true,
      codeRejected: false,
      hint: '',
      error: '',
    );
  }
}

class _FakeDriveApi implements DriveApi {
  @override
  Future<SetupStatus> setupStatus() async => const SetupStatus();

  DriveState driveState;
  List<DriveCandidate> driveCandidates;
  int? selectedDriveId;
  bool created = false;

  _FakeDriveApi({
    this.driveState = const DriveState(status: 'ready', activeChannelId: 1),
    this.driveCandidates = const [],
  });

  @override
  Future<DriveState> prepareDrive() async => driveState;

  @override
  Future<List<DriveCandidate>> candidates() async => driveCandidates;

  @override
  Future<void> selectDrive(int id) async {
    selectedDriveId = id;
    driveState = DriveState(status: 'ready', activeChannelId: id);
  }

  @override
  Future<void> createDrive() async {
    created = true;
    driveState = const DriveState(status: 'ready', activeChannelId: 99);
  }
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
  Future<ImageSession> openImages() async => throw UnimplementedError();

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
}) {
  return ProviderScope(
    overrides: [
      bridgeInfoProvider.overrideWith(
        (ref) async => const BridgeInfo(port: 1, token: 't'),
      ),
      authApiProvider.overrideWithValue(authApi),
      driveApiProvider.overrideWithValue(driveApi),
      galleryApiProvider.overrideWithValue(_FakeGalleryApi()),
      sessionPollIntervalProvider.overrideWithValue(Duration.zero),
    ],
    child: const MaterialApp(home: RootGate()),
  );
}

void main() {
  testWidgets('phone -> code -> ready path', (tester) async {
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
      _buildApp(authApi: authApi, driveApi: _FakeDriveApi()),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '+15551234567');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Send code'));
    await tester.pumpAndSettle();

    expect(find.text('Verify'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '12345');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Verify'));
    await tester.pumpAndSettle();

    expect(find.byType(AppShell), findsOneWidget);
    expect(find.text('No albums yet'), findsOneWidget);
  });

  testWidgets('wrong code shows message and clears field', (tester) async {
    final authApi = _FakeAuthApi(
      const AuthState(
        setup: 'ready',
        stage: AuthStage.waitingCode,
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

    await tester.enterText(find.byType(TextField), '99999');
    expect(find.text('99999'), findsOneWidget);

    await tester.tap(find.widgetWithText(ElevatedButton, 'Verify'));
    await tester.pumpAndSettle();

    expect(find.text('Code not accepted, try again'), findsOneWidget);
    expect(find.text('99999'), findsNothing);
  });

  testWidgets('password screen shows hint', (tester) async {
    final authApi = _FakeAuthApi(
      const AuthState(
        setup: 'ready',
        stage: AuthStage.waitingPassword,
        signedIn: false,
        codeRejected: false,
        hint: 'first pet',
        error: '',
      ),
    );

    await tester.pumpWidget(
      _buildApp(authApi: authApi, driveApi: _FakeDriveApi()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Hint: first pet'), findsOneWidget);
    expect(find.text('Unlock'), findsOneWidget);
  });

  testWidgets('submitPhone conflict shows error message', (tester) async {
    final authApi = _FakeAuthApi(
      const AuthState(
        setup: 'ready',
        stage: AuthStage.idle,
        signedIn: false,
        codeRejected: false,
        hint: '',
        error: '',
      ),
      phoneError: const BridgeException(
        'conflict',
        'login already in progress',
      ),
    );

    await tester.pumpWidget(
      _buildApp(authApi: authApi, driveApi: _FakeDriveApi()),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '+15551234567');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Send code'));
    await tester.pumpAndSettle();

    expect(find.text('login already in progress'), findsOneWidget);
  });

  testWidgets('picker lists recommended chip and selects exact big id', (
    tester,
  ) async {
    const bigId = 1152921504606846976;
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
          id: bigId,
          title: 'Main Drive',
          createdAt: 1000,
          hasActivity: true,
          recommended: true,
        ),
        DriveCandidate(
          id: 200,
          title: 'Backup Drive',
          createdAt: 900,
          hasActivity: false,
          recommended: false,
        ),
      ],
    );

    await tester.pumpWidget(_buildApp(authApi: authApi, driveApi: driveApi));
    await tester.pumpAndSettle();

    expect(find.text('Main Drive'), findsOneWidget);
    expect(find.text('Backup Drive'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'Recommended'), findsOneWidget);

    await tester.tap(find.text('Main Drive'));
    await tester.pumpAndSettle();

    expect(driveApi.selectedDriveId, bigId);
    expect(find.byType(AppShell), findsOneWidget);
  });

  testWidgets('zero candidates shows only empty text and create button', (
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
      driveCandidates: const [],
    );

    await tester.pumpWidget(_buildApp(authApi: authApi, driveApi: driveApi));
    await tester.pumpAndSettle();

    expect(find.text('No existing drive found'), findsOneWidget);
    expect(
      find.widgetWithText(ElevatedButton, 'Create new drive'),
      findsOneWidget,
    );
    expect(find.byType(ListTile), findsNothing);
  });
}
