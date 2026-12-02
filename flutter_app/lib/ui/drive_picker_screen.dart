import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/session.dart';

class DrivePickerScreen extends ConsumerWidget {
  const DrivePickerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sessionProvider);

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
