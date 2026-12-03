import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/auth.dart';
import 'package:tdrive_flutter/models/cache.dart';
import 'package:tdrive_flutter/models/drives.dart';
import 'package:tdrive_flutter/state/session.dart';
import 'package:tdrive_flutter/ui/settings_screen.dart';

class FakeCache implements CacheApi {
  int clearCalls = 0;
  @override
  Future<CacheUsage> cacheUsage() async =>
      const CacheUsage(usedBytes: 1024 * 1024 * 10, maxBytes: 100, entries: 5);
  @override
  Future<void> clearCache() async => clearCalls++;
}

class FakeAuth implements AuthApi {
  int logoutCalls = 0;
  @override
  Future<void> logout() async => logoutCalls++;

  @override
  Future<AuthState> authStatus() async => const AuthState(
    setup: 'ready',
    stage: AuthStage.idle,
    signedIn: true,
    codeRejected: false,
    hint: '',
    error: '',
  );
  @override
  Future<void> saveSetup(int apiId, String apiHash) async {}
  @override
  Future<void> submitPhone(String phone) async {}
  @override
  Future<void> submitCode(String code) async {}
  @override
  Future<void> submitPassword(String password) async {}
}

class FakeDrive implements DriveApi {
  @override
  Future<DriveState> prepareDrive() async =>
      const DriveState(status: 'ready', activeChannelId: 1);
  @override
  Future<List<DriveCandidate>> candidates() async => const [
    DriveCandidate(
      id: 1,
      title: 'Drive 1',
      createdAt: 0,
      hasActivity: true,
      recommended: true,
    ),
  ];
  @override
  Future<void> selectDrive(int id) async {}
  @override
  Future<void> createDrive() async {}
  @override
  Future<SetupStatus> setupStatus() async => const SetupStatus();
}

void main() {
  testWidgets('Settings screen operations', (tester) async {
    final cache = FakeCache();
    final auth = FakeAuth();
    final drive = FakeDrive();
    final container = ProviderContainer(
      overrides: [
        cacheApiProvider.overrideWithValue(cache),
        authApiProvider.overrideWithValue(auth),
        driveApiProvider.overrideWithValue(drive),
        packageInfoProvider.overrideWith(
          (ref) async => PackageInfo(
            appName: 'TDrive',
            packageName: 'com.example',
            version: '1.2.3',
            buildNumber: '42',
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsScreen(),
                    ),
                  ),
                  child: const Text('Open Settings'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();

    // 1. Check version and cache usage and rate limits displayed
    expect(find.text('1.2.3 (42)'), findsOneWidget);
    expect(find.textContaining('10 MB'), findsOneWidget);
    expect(find.text('Rate-limit pauses this session'), findsOneWidget);

    // 2. Clear cache
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear').last);
    await tester.pumpAndSettle();
    expect(cache.clearCalls, 1);

    // 3. Switch drive
    await tester.tap(find.text('Switch Drive'));
    await tester.pumpAndSettle();
    expect(container.read(sessionProvider).phase, SessionPhase.needsDrive);

    // 4. Sign out requires dialog confirmation
    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsOneWidget);

    // Cancel sign out first
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(auth.logoutCalls, 0);

    // Sign out with confirmation and check SignedOutScreen
    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign Out').last);
    await tester.pumpAndSettle();
    expect(auth.logoutCalls, 1);
    expect(find.text('Signed out. Close and reopen the app.'), findsOneWidget);
  });
}
