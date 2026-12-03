import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/session.dart';

class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  final _apiIdController = TextEditingController();
  final _apiHashController = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _apiIdController.dispose();
    _apiHashController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final apiId = int.tryParse(_apiIdController.text.trim());
    final apiHash = _apiHashController.text.trim();
    if (apiId == null || apiHash.isEmpty) {
      setState(() {
        _validationError = 'Enter a valid Telegram API ID and API hash';
      });
      return;
    }
    setState(() {
      _validationError = null;
    });
    await ref.read(sessionProvider.notifier).saveSetup(apiId, apiHash);
    // Keep what was typed if the engine rejected it; wipe it once accepted.
    if (mounted && ref.read(sessionProvider).error == null) {
      _apiIdController.clear();
      _apiHashController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(sessionProvider);
    final errorText = _validationError ?? state.error;

    return Scaffold(
      appBar: AppBar(title: const Text('Setup')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Get these from my.telegram.org'),
            const SizedBox(height: 16),
            TextField(
              controller: _apiIdController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Telegram API ID'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _apiHashController,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'API hash'),
            ),
            if (errorText != null) ...[
              const SizedBox(height: 12),
              Text(
                errorText,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: state.busy ? null : _submit,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
