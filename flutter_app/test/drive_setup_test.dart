import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdrive_flutter/api/bridge_client.dart';
import 'package:tdrive_flutter/models/auth.dart';
import 'package:tdrive_flutter/models/drives.dart';
import 'package:tdrive_flutter/state/session.dart';
import 'package:tdrive_flutter/ui/drive_picker_screen.dart';

class _Auth implements AuthApi {
  @override
  Future<AuthState> authStatus() async => const AuthState(
    setup: 'ready',
    signedIn: true,
    stage: AuthStage.idle,
    codeRejected: false,
    hint: '',
    error: '',
  );
  @override
  noSuchMethod(Invocation i) => throw UnimplementedError();
}

/// A drive whose setup takes many polls, with a rate-limit pause in the middle.
class SlowDrive implements DriveApi {
  final List<SetupStatus> script;
  int polls = 0;
  bool ready = false;
  bool started = false;
  SlowDrive(this.script);

  @override
  Future<DriveState> prepareDrive() async => DriveState(
    status: ready ? 'ready' : 'selection_required',
    activeChannelId: ready ? 7 : 0,
  );
  @override
  Future<List<DriveCandidate>> candidates() async => const [
    DriveCandidate(
      id: 7,
      title: 'TDrive',
      createdAt: 0,
      hasActivity: true,
      recommended: true,
    ),
  ];
  @override
  Future<void> selectDrive(int id) async => started = true;
  @override
  Future<void> createDrive() async {}
  @override
  Future<SetupStatus> setupStatus() async {
    if (!started) return const SetupStatus();
    final st = script[polls < script.length ? polls : script.length - 1];
    polls++;
    if (polls >= script.length && !st.failed) ready = true;
    return st;
  }
}

SetupStatus run(int done, {int wait = 0}) => SetupStatus(
  state: 'running',
  phase: wait > 0 ? 'waiting' : 'applying',
  messagesDone: done,
  messagesTotal: 1000,
  waitSeconds: wait,
);

ProviderContainer make(SlowDrive d) => ProviderContainer(
  overrides: [
    authApiProvider.overrideWithValue(_Auth()),
    driveApiProvider.overrideWithValue(d),
    sessionPollIntervalProvider.overrideWithValue(Duration.zero),
  ],
);

void main() {
  test('setup of any length is followed to the end (no 40-poll cap)', () async {
    final d = SlowDrive([
      for (var i = 0; i < 300; i++) run(i * 3),
      const SetupStatus(state: 'done'),
    ]);
    final c = make(d);
    addTearDown(c.dispose);
    c.listen(sessionProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await c.read(sessionProvider.notifier).selectDrive(7);
    expect(c.read(sessionProvider).phase, SessionPhase.ready);
    expect(c.read(sessionProvider).error, isNull);
    expect(c.read(sessionProvider).setup, isNull);
    expect(d.polls, greaterThan(300));
  });

  test('reopening during a running setup follows it to the end', () async {
    final d = SlowDrive([run(10), run(500), const SetupStatus(state: 'done')])
      ..started = true; // the engine is already setting up
    final c = make(d);
    addTearDown(c.dispose);
    c.listen(sessionProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final s = c.read(sessionProvider);
    expect(s.phase, SessionPhase.ready);
    expect(s.setup, isNull);
    expect(d.polls, greaterThan(2));
  });

  test('failure is surfaced with its message and can be retried', () async {
    final d = SlowDrive([
      run(10),
      const SetupStatus(state: 'failed', error: 'sync: boom'),
    ]);
    final c = make(d);
    addTearDown(c.dispose);
    c.listen(sessionProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await c.read(sessionProvider.notifier).selectDrive(7);
    final s = c.read(sessionProvider);
    expect(s.error, 'sync: boom');
    expect(s.setup, isNull);
    expect(s.phase, SessionPhase.needsDrive);
  });

  test('status parsing: fraction, rate-limit message', () {
    expect(run(250).fraction, 0.25);
    expect(run(250).message, contains('250 of 1000'));
    final w = run(250, wait: 28);
    expect(w.rateLimited, isTrue);
    expect(w.message, contains('slow down'));
    expect(w.message, contains('28s'));
    expect(const SetupStatus(state: 'running').fraction, isNull);
    final j = SetupStatus.fromJson({'state': 'running', 'wait_seconds': 5});
    expect(j.waitSeconds, 5);
  });

  testWidgets('screen shows progress and the rate-limit pause', (t) async {
    final d = SlowDrive([
      run(100),
      run(400, wait: 20),
      run(900),
      const SetupStatus(state: 'done'),
    ]);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          authApiProvider.overrideWithValue(_Auth()),
          driveApiProvider.overrideWithValue(d),
          sessionPollIntervalProvider.overrideWithValue(
            const Duration(milliseconds: 100),
          ),
        ],
        child: const MaterialApp(home: DrivePickerScreen()),
      ),
    );
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();
    await t.tap(find.text('TDrive'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 10));
    expect(find.text('Setting up your drive'), findsOneWidget);
    expect(find.textContaining('100 of 1000'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump();
    expect(find.textContaining('slow down'), findsOneWidget);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  });
}
