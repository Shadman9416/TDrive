import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/files_providers.dart';
import '../state/home_providers.dart';
import '../state/sync_controller.dart';
import 'albums_screen.dart';
import 'files_screen.dart';
import 'home_screen.dart';
import 'photos_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';

/// Signed-in shell: five tabs behind a floating glass nav bar.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Start live sync and pull anything added since the drive was last read.
    ref.read(librarySyncProvider).sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final sync = ref.read(librarySyncProvider);
    if (state == AppLifecycleState.resumed) {
      sync.sync();
    } else if (state == AppLifecycleState.paused) {
      sync.pause();
    }
  }

  // Tabs are built on first visit so launch doesn't fire every request at once.
  final _visited = <int>{0};

  static const _tabs = [
    (Icons.home_rounded, 'Home'),
    (Icons.grid_view_rounded, 'Photos'),
    (Icons.photo_album_rounded, 'Albums'),
    (Icons.folder_rounded, 'Files'),
    (Icons.settings_rounded, 'Settings'),
  ];

  static const _screens = <Widget Function()>[
    HomeScreen.new,
    PhotosScreen.new,
    AlbumsScreen.new,
    FilesScreen.new,
    _settingsTab,
  ];

  static Widget _settingsTab() => const SettingsScreen(embedded: true);

  @override
  Widget build(BuildContext context) {
    final index = ref.watch(shellTabProvider);
    _visited.add(index);
    return PopScope(
      canPop: index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // The Files tab handles back itself while inside a sub-folder.
        if (index == 3 && ref.read(folderPathProvider).isNotEmpty) return;
        ref.read(shellTabProvider.notifier).select(0);
      },
      child: Scaffold(
        extendBody: true,
        body: IndexedStack(
          index: index,
          children: [
            for (var i = 0; i < _screens.length; i++)
              _visited.contains(i) ? _screens[i]() : const SizedBox.shrink(),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: Container(
                  height: 66,
                  decoration: BoxDecoration(
                    color: AppColors.glass,
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(color: const Color(0x14FFFFFF)),
                  ),
                  child: Row(
                    children: [
                      for (var i = 0; i < _tabs.length; i++)
                        Expanded(
                          child: Semantics(
                            button: true,
                            selected: i == index,
                            label: _tabs[i].$2,
                            excludeSemantics: true,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(26),
                              onTap: () =>
                                  ref.read(shellTabProvider.notifier).select(i),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    _tabs[i].$1,
                                    size: 22,
                                    color: i == index
                                        ? AppColors.accent
                                        : AppColors.muted,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    _tabs[i].$2,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: i == index
                                          ? Colors.white
                                          : AppColors.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
