import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../api/bridge_client.dart';
import '../models/cache.dart';
import '../state/gallery_providers.dart';
import '../state/session.dart';
import 'root_gate.dart';
import 'theme.dart';

final packageInfoProvider = FutureProvider<PackageInfo>((ref) async {
  return await PackageInfo.fromPlatform();
});

final cacheUsageProvider = FutureProvider.autoDispose<CacheUsage>((ref) async {
  final api = ref.watch(cacheApiProvider);
  return await api.cacheUsage();
});

class SettingsScreen extends ConsumerWidget {
  final bool embedded;
  const SettingsScreen({super.key, this.embedded = false});

  Future<void> _clearCache(BuildContext context, WidgetRef ref) async {
    final api = ref.read(cacheApiProvider);
    final messenger = ScaffoldMessenger.of(context);
    final CacheUsage usage;
    try {
      usage = await api.cacheUsage();
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not read the cache size')),
      );
      return;
    }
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
      try {
        await api.clearCache();
      } catch (_) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Could not clear the cache')),
        );
        return;
      }
      if (!context.mounted) return;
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
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('Settings'),
        automaticallyImplyLeading: !embedded,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 110),
        children: [
          const _GroupLabel('Storage'),
          _SettingsCard(
            children: [
              _SettingsRow(
                icon: Icons.cached_rounded,
                title: 'Thumbnail Cache',
                subtitle: cacheUsage.when(
                  data: (u) => Text('${u.label} (${u.entries} entries)'),
                  loading: () => const Text('Loading cache usage...'),
                  error: (_, _) => const Text('Failed to load cache usage'),
                ),
                trailing: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white30),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => _clearCache(context, ref),
                  child: const Text('Clear'),
                ),
              ),
            ],
          ),
          const _GroupLabel('Account'),
          _SettingsCard(
            children: [
              _SettingsRow(
                icon: Icons.swap_horiz_rounded,
                title: 'Switch Drive',
                subtitle: const Text(
                  'Choose a different personal drive or channel',
                ),
                onTap: () {
                  ref.read(sessionProvider.notifier).switchDrive();
                  if (!embedded) Navigator.of(context).pop();
                },
              ),
              _SettingsRow(
                icon: Icons.logout_rounded,
                iconColor: AppColors.danger,
                title: 'Sign Out',
                titleColor: AppColors.danger,
                subtitle: const Text('Log out from Telegram session'),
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
                          child: Text(
                            'Sign Out',
                            style: TextStyle(color: AppColors.danger),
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
            ],
          ),
          const _GroupLabel('About'),
          _SettingsCard(
            children: [
              _SettingsRow(
                icon: Icons.info_outline_rounded,
                title: 'App Version',
                subtitle: pkgInfo.when(
                  data: (p) => Text('${p.version} (${p.buildNumber})'),
                  loading: () => const Text('Loading version...'),
                  error: (_, _) => const Text('Unknown'),
                ),
              ),
              _SettingsRow(
                icon: Icons.speed_rounded,
                title: 'Rate-limit pauses this session',
                subtitle: Text('$rateLimitHits'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  final String text;
  const _GroupLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          letterSpacing: 1.0,
          color: AppColors.muted,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  final List<Widget> children;
  const _SettingsCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) Divider(height: 1, color: AppColors.border),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final Color? titleColor;
  final Widget subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _SettingsRow({
    required this.icon,
    this.iconColor,
    required this.title,
    this.titleColor,
    required this.subtitle,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 18, color: iconColor ?? AppColors.text),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: titleColor ?? AppColors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  DefaultTextStyle.merge(
                    style: TextStyle(fontSize: 12, color: AppColors.muted),
                    child: subtitle,
                  ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 12),
              trailing!,
            ] else if (onTap != null) ...[
              const SizedBox(width: 12),
              Icon(Icons.chevron_right, color: AppColors.muted),
            ],
          ],
        ),
      ),
    );
  }
}
