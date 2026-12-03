import 'package:flutter/foundation.dart';

import '../models/gallery.dart';

/// Loads one page. [cursor] is null for the first page; later cursors come
/// from the previous page's `next_cursor`.
typedef PageLoader = Future<GalleryPage> Function(String? cursor, int limit);

/// Pages of one album (or any keyset-paged list), loaded in order and kept in
/// a small LRU so a huge scroll never holds the whole album in memory.
///
/// Cells call [request] when they build and read with [peek]. Pages are only
/// ever loaded sequentially because a page's cursor is only known once the
/// previous page has loaded; cursors are remembered, so an evicted page can
/// be re-fetched directly.
class GallerySource extends ChangeNotifier {
  final GalleryTimeline timeline;
  final PageLoader _loadPage;
  final int maxPages;

  final Map<int, GalleryPage> _pages = {}; // insertion order = recency
  final Map<int, String?> _cursors = {0: null};
  final Set<int> _wanted = {};
  bool _pumping = false;
  bool _disposed = false;
  bool _stale = false;
  Object? _error;

  GallerySource({
    required this.timeline,
    required PageLoader loadPage,
    this.maxPages = 6,
    // ignore: prefer_initializing_formals
  }) : _loadPage = loadPage;

  /// Creates a source backed by a single in-memory page of [items].
  factory GallerySource.fromItems(List<GalleryItem> items) {
    final page = GalleryPage(
      generation: 'local',
      startIndex: 0,
      anchorOffset: 0,
      items: List<GalleryItem>.unmodifiable(items),
      nextCursor: '',
    );
    final source = GallerySource(
      timeline: GalleryTimeline(
        channelId: 0,
        generation: 'local',
        totalCount: items.length,
        pageSize: items.isEmpty ? 1 : items.length,
        buckets: const [],
        anchors: const [],
      ),
      loadPage: (_, _) async => page,
      maxPages: 1,
    );
    source._pages[0] = page;
    return source;
  }

  int get totalCount => timeline.totalCount;
  bool get stale => _stale;
  Object? get error => _error;
  int get loadedPages => _pages.length;

  int get _pageSize => timeline.pageSize;

  /// Cache lookup only; never starts a request.
  GalleryItem? peek(int index) {
    if (index < 0 || index >= totalCount) return null;
    final page = _pages[index ~/ _pageSize];
    if (page == null) return null;
    final i = index % _pageSize;
    return i < page.items.length ? page.items[i] : null;
  }

  /// Makes sure the page covering [index] is loaded or loading.
  void request(int index) {
    if (_disposed || _stale || index < 0 || index >= totalCount) return;
    final p = index ~/ _pageSize;
    final existing = _pages.remove(p);
    if (existing != null) {
      _pages[p] = existing; // refresh recency
      return;
    }
    _wanted.add(p);
    _pump();
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_wanted.isNotEmpty && !_disposed && !_stale) {
        final target = _wanted.reduce((a, b) => a < b ? a : b);
        final step = _nextToLoad(target);
        if (step == null) {
          _wanted.remove(target); // beyond the end of the data
          continue;
        }
        final GalleryPage page;
        try {
          page = await _loadPage(_cursors[step], _pageSize);
        } catch (e) {
          if (_disposed) return;
          _error = e;
          _wanted.clear();
          notifyListeners();
          return;
        }
        if (_disposed) return;
        if (page.generation != timeline.generation) {
          _stale = true;
          _wanted.clear();
          _pages.clear();
          notifyListeners();
          return;
        }
        _error = null;
        _pages[step] = page;
        if (page.nextCursor.isNotEmpty) _cursors[step + 1] = page.nextCursor;
        if (step == target) _wanted.remove(target);
        _evict(keep: step);
        notifyListeners();
      }
    } finally {
      _pumping = false;
    }
  }

  /// The page to fetch now to make progress toward [target]: [target] itself
  /// when its cursor is known, else the furthest earlier page whose cursor is.
  int? _nextToLoad(int target) {
    if (_cursors.containsKey(target)) return target;
    var k = target - 1;
    while (k >= 0 && !_cursors.containsKey(k)) {
      k--;
    }
    if (k < 0) return null;
    // Page k is not loaded (otherwise k+1's cursor would be known), unless it
    // was the last page, in which case target does not exist.
    return _pages.containsKey(k) ? null : k;
  }

  void _evict({required int keep}) {
    while (_pages.length > maxPages) {
      final victim = _pages.keys.firstWhere(
        (k) => k != keep && !_wanted.contains(k),
        orElse: () => -1,
      );
      if (victim == -1) return;
      _pages.remove(victim);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _wanted.clear();
    super.dispose();
  }
}
