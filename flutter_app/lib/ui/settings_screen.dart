import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../api/bridge_client.dart';
import '../models/cache.dart';
import '../state/gallery_providers.dart';
import '../state/session.dart';
import 'root_gate.dart';

final packageInfoProvider = FutureProvider<PackageInfo>((ref) async {
  return await PackageInfo.fromPlatform();
});

final cacheUsageProvider = FutureProvider.autoDispose<CacheUsage>((ref) async {
  final api = ref.watch(cacheApiProvider);
  return await api.cacheUsage();
});

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _clearCache(BuildContext context, WidgetRef ref) async {
    final api = ref.read(cacheApiProvider);
    final usage = await api.cacheUsage();
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Clear thumbnail cache?'),
        content: Text(
          'Using ${usage.label}. Thumbnails will download again when needed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await api.clearCache();
      ref.invalidate(cacheUsageProvider);
      ref.invalidate(albumsProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedOut = ref.watch(sessionProvider.select((s) => s.signedOut));
    if (signedOut) {
      return const SignedOutScreen();
    }

    final cacheUsage = ref.watch(cacheUsageProvider);
    final pkgInfo = ref.watch(packageInfoProvider);
    final rateLimitHits = ref.watch(
      thumbnailFetcherProvider.select((f) => f.rateLimitHits),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            title: const Text('Thumbnail Cache'),
            subtitle: cacheUsage.when(
              data: (u) => Text('${u.label} (${u.entries} entries)'),
              loading: () => const Text('Loading cache usage...'),
              error: (_, _) => const Text('Failed to load cache usage'),
            ),
            trailing: OutlinedButton(
              onPressed: () => _clearCache(context, ref),
              child: const Text('Clear'),
            ),
          ),
          const Divider(),
          ListTile(
            title: const Text('Switch Drive'),
            subtitle: const Text(
              'Choose a different personal drive or channel',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              ref.read(sessionProvider.notifier).switchDrive();
              Navigator.of(context).pop();
            },
          ),
          const Divider(),
          ListTile(
            title: const Text('Sign Out'),
            subtitle: const Text('Log out from Telegram session'),
            textColor: Colors.red,
            iconColor: Colors.red,
            trailing: const Icon(Icons.exit_to_app),
            onTap: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('Sign out?'),
                  content: const Text(
                    'This will remove local session data. You will need to sign in again.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text(
                        'Sign Out',
                        style: TextStyle(color: Colors.red),
                      ),
                    ),
                  ],
                ),
              );
              if (confirmed == true && context.mounted) {
                await ref.read(sessionProvider.notifier).signOut();
              }
            },
          ),
          const Divider(),
          ListTile(
            title: const Text('App Version'),
            subtitle: pkgInfo.when(
              data: (p) => Text('${p.version} (${p.buildNumber})'),
              loading: () => const Text('Loading version...'),
              error: (_, _) => const Text('Unknown'),
            ),
          ),
          const Divider(),
          ListTile(
            title: const Text('Rate-limit pauses this session'),
            subtitle: Text('$rateLimitHits'),
          ),
        ],
      ),
    );
  }
}
