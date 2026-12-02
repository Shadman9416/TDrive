import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/session.dart';

class DrivePickerScreen extends ConsumerWidget {
  const DrivePickerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sessionProvider);

    final setup = state.setup;
    if (setup != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Setting up your drive')),
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LinearProgressIndicator(value: setup.fraction),
              const SizedBox(height: 16),
              Text(setup.message, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              const Text(
                'The first time takes a while on a big drive. You can keep this app open.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Choose your drive')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (state.error != null) ...[
              Text(
                state.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              const SizedBox(height: 12),
            ],
            if (state.candidates.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('No existing drive found'),
              )
            else
              Expanded(
                child: ListView.builder(
                  itemCount: state.candidates.length,
                  itemBuilder: (context, index) {
                    final candidate = state.candidates[index];
                    return ListTile(
                      title: Text(candidate.title),
                      trailing: candidate.recommended
                          ? const Chip(label: Text('Recommended'))
                          : null,
                      enabled: !state.busy,
                      onTap: state.busy
                          ? null
                          : () => ref
                                .read(sessionProvider.notifier)
                                .selectDrive(candidate.id),
                    );
                  },
                ),
              ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: state.busy
                  ? null
                  : () => ref.read(sessionProvider.notifier).createDrive(),
              child: const Text('Create new drive'),
            ),
          ],
        ),
      ),
    );
  }
}
