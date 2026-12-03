import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/bridge_client.dart';
import '../models/gallery.dart';

/// Newest items for the Home screen (first page of the main timeline).
final recentPageProvider = FutureProvider.autoDispose<GalleryPage>(
  (ref) => ref.watch(galleryApiProvider).page(limit: 24),
  retry: (retryCount, error) => null,
);

/// Index of the active tab in the app shell (0 Home, 1 Photos, 2 Albums, 3 Files, 4 Settings).
class ShellTab extends Notifier<int> {
  @override
  int build() => 0;
  void select(int i) => state = i;
}

final shellTabProvider = NotifierProvider<ShellTab, int>(ShellTab.new);
