import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../bridge/launcher.dart';
import '../state/session.dart';
import 'code_screen.dart';
import 'drive_picker_screen.dart';
import 'password_screen.dart';
import 'phone_screen.dart';
import 'setup_screen.dart';
import 'app_shell.dart';

class RootGate extends ConsumerWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridgeAsync = ref.watch(bridgeInfoProvider);

    return bridgeAsync.when(
      loading: () => const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Starting engine'),
            ],
          ),
        ),
      ),
      error: (error, _) {
        final message = error is BridgeException
            ? error.message
            : error.toString();
        return Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(message),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () => ref.invalidate(bridgeInfoProvider),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        );
      },
      data: (_) => const _SessionGate(),
    );
  }
}

class _SessionGate extends ConsumerWidget {
  const _SessionGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    // Once signed in, failures (switch drive, sign out) have no screen of
    // their own, so surface them as a message.
    ref.listen(sessionProvider.select((s) => s.error), (prev, next) {
      if (next != null &&
          next != prev &&
          ref.read(sessionProvider).phase == SessionPhase.ready) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(next)));
      }
    });
    if (session.signedOut) {
      return const SignedOutScreen();
    }

    final Widget screen = switch (session.phase) {
      SessionPhase.needsSetup => const SetupScreen(),
      SessionPhase.needsPhone => const PhoneScreen(),
      SessionPhase.needsCode => const CodeScreen(),
      SessionPhase.needsPassword => const PasswordScreen(),
      SessionPhase.needsDrive => const DrivePickerScreen(),
      SessionPhase.ready => const AppShell(),
    };

    // Always a Stack, so the screen keeps its state when the busy bar toggles.
    return Stack(
      children: [
        screen,
        if (session.busy)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(bottom: false, child: LinearProgressIndicator()),
          ),
      ],
    );
  }
}

class SignedOutScreen extends StatelessWidget {
  const SignedOutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Signed out. Close and reopen the app.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () => SystemNavigator.pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
