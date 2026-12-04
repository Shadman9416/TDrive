import 'dart:async';
import 'dart:convert';
import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

class ThumbnailException implements Exception {
  final int? status;

  /// For a 415: the format the engine actually found (e.g. `heic`), if known.
  final String? format;
  const ThumbnailException(this.status, {this.format});
  @override
  String toString() => 'ThumbnailException($status)';
}

/// Loads thumbnails from the engine's loopback image server while being
/// polite to Telegram:
///  - at most [maxConcurrent] requests at once (the engine allows 16 and
///    shares them with video; we stay well below);
///  - when the engine answers 429 (Telegram flood wait or engine busy), ALL
///    thumbnail loading pauses for the time given in Retry-After, then the
///    request is retried; [pausedNow] drives a "Telegram is limiting
///    requests" banner;
///  - a request that is cancelled before it starts never reaches the engine;
///  - recently loaded thumbnails are kept in memory so scrolling back is free
///    (the engine also keeps a 1 GB disk cache, so repeats never hit Telegram).
class ThumbnailFetcher extends ChangeNotifier {
  final Dio _dio;
  final int maxConcurrent;
  final int memoryEntries;
  final int maxAttempts;

  /// Test hook: scales Retry-After waits (1.0 in production).
  final double waitScale;

  /// Called when the engine says the image capability is gone (410).
  final VoidCallback? onSessionExpired;

  int _active = 0;
  final Queue<Completer<void>> _slotWaiters = Queue();
  DateTime? _pausedUntil;
  Timer? _resumeTimer;
  bool _disposed = false;
  final _lru = <String, Uint8List>{};

  // Full-size photos (viewer + neighbour preload), capped by total bytes so a
  // few big originals cannot grow memory without limit or evict thumbnails.
  final int maxBigBytes;
  final int maxBigEntries;
  final _big = <String, Uint8List>{};
  int _bigBytes = 0;

  /// Slots kept free for on-screen requests; background preloads only start
  /// while at least this many slots are idle.
  final int reservedSlots;

  /// Number of requests that actually reached the engine (for tests/logs).
  int requestsSent = 0;
  int rateLimitHits = 0;

  ThumbnailFetcher(
    this._dio, {
    this.maxConcurrent = 6,
    this.memoryEntries = 600,
    this.maxAttempts = 6,
    this.waitScale = 1.0,
    this.onSessionExpired,
    this.maxBigBytes = 64 * 1024 * 1024,
    this.maxBigEntries = 6,
    this.reservedSlots = 3,
  });

  bool get pausedNow =>
      _pausedUntil != null && DateTime.now().isBefore(_pausedUntil!);

  Uint8List? cached(String url) {
    final b = _lru.remove(url);
    if (b != null) _lru[url] = b;
    return b;
  }

  Uint8List? cachedBig(String url) {
    final b = _big.remove(url);
    if (b != null) _big[url] = b;
    return b;
  }

  /// Quietly warms a full-size photo for a neighbouring page. Never queues
  /// behind or ahead of visible work: it is skipped while Telegram is rate
  /// limiting or when fewer than [reservedSlots] slots are free, it uses one
  /// request, and a 429 is not retried (the global pause still applies).
  Future<void> preload(String url, CancelToken cancel) async {
    if (_disposed || cancel.isCancelled || cachedBig(url) != null) return;
    if (pausedNow || _active >= maxConcurrent - reservedSlots) return;
    try {
      await fetch(url, cancel, big: true, background: true);
    } catch (_) {
      // best effort only
    }
  }

  void _rememberBig(String url, Uint8List bytes) {
    if (bytes.length > maxBigBytes) return;
    final old = _big.remove(url);
    if (old != null) _bigBytes -= old.length;
    _big[url] = bytes;
    _bigBytes += bytes.length;
    while (_big.length > maxBigEntries || _bigBytes > maxBigBytes) {
      final k = _big.keys.first;
      _bigBytes -= _big.remove(k)!.length;
    }
  }

  Future<Uint8List> fetchUrl(String url) => fetch(url, CancelToken());

  /// [remember] false keeps large one-off downloads (full-size photos) out of
  /// the shared memory cache so they cannot evict hundreds of thumbnails.
  Future<Uint8List> fetch(
    String url,
    CancelToken cancel, {
    bool remember = true,
    bool big = false,
    bool background = false,
  }) async {
    final hit = big ? cachedBig(url) : cached(url);
    if (hit != null) return hit;

    for (var attempt = 1; ; attempt++) {
      await _acquire(cancel);
      try {
        await _waitWhilePaused(cancel);
        _throwIfCancelled(cancel);
        requestsSent++;
        final res = await _dio.get<List<int>>(
          url,
          cancelToken: cancel,
          options: Options(
            responseType: ResponseType.bytes,
            validateStatus: (_) => true,
          ),
        );
        if (_disposed) throw const ThumbnailException(null);
        final status = res.statusCode ?? 0;
        if (status == 200) {
          final bytes = Uint8List.fromList(res.data ?? const []);
          if (big) {
            _rememberBig(url, bytes);
          } else if (remember) {
            _remember(url, bytes);
          }
          return bytes;
        }
        if (status == 429 && background) {
          rateLimitHits++;
          final secs =
              int.tryParse(res.headers.value('retry-after') ?? '') ?? 2;
          _pauseFor(
            Duration(
              milliseconds: (secs.clamp(1, 120) * 1000 * waitScale).round(),
            ),
          );
          throw const ThumbnailException(429);
        }
        if (status == 429 && attempt < maxAttempts) {
          rateLimitHits++;
          final secs =
              int.tryParse(res.headers.value('retry-after') ?? '') ?? 2;
          _pauseFor(
            Duration(
              milliseconds: (secs.clamp(1, 120) * 1000 * waitScale).round(),
            ),
          );
          continue;
        }
        // One quiet retry for a transient engine/Telegram hiccup (503/504),
        // so a single blip does not surface as a failed photo.
        if ((status == 503 || status == 504) && attempt == 1 && !background) {
          await Future<void>.delayed(
            Duration(milliseconds: (1000 * waitScale).round()),
          );
          continue;
        }
        if (status == 410) onSessionExpired?.call();
        throw ThumbnailException(
          status,
          format: status == 415 ? _formatFrom(res.data) : null,
        );
      } finally {
        _release();
      }
    }
  }

  void _remember(String url, Uint8List bytes) {
    _lru.remove(url);
    _lru[url] = bytes;
    while (_lru.length > memoryEntries) {
      _lru.remove(_lru.keys.first);
    }
  }

  void _throwIfCancelled(CancelToken t) {
    if (t.isCancelled) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(),
        reason: 'cancelled',
      );
    }
  }

  Future<void> _acquire(CancelToken cancel) async {
    while (_active >= maxConcurrent) {
      if (_disposed) throw const ThumbnailException(null);
      _throwIfCancelled(cancel);
      final c = Completer<void>();
      _slotWaiters.add(c);
      // Wake up on cancel too, so a scrolled-away tile leaves the queue.
      unawaited(
        cancel.whenCancel.then((_) {
          if (!c.isCompleted) c.complete();
        }),
      );
      await c.future;
    }
    _throwIfCancelled(cancel);
    _active++;
  }

  void _release() {
    _active--;
    while (_slotWaiters.isNotEmpty) {
      final c = _slotWaiters.removeFirst();
      if (!c.isCompleted) {
        c.complete();
        break;
      }
    }
  }

  Future<void> _waitWhilePaused(CancelToken cancel) async {
    while (pausedNow && !cancel.isCancelled) {
      final left = _pausedUntil!.difference(DateTime.now());
      await Future.any([
        Future<void>.delayed(left),
        cancel.whenCancel.then((_) {}),
      ]);
    }
  }

  @visibleForTesting
  void debugPause(Duration d) => _pauseFor(d);

  void _pauseFor(Duration d) {
    debugPrint(
      'tdrive: Telegram rate limit, pausing thumbnails ${d.inMilliseconds}ms '
      '(hit #$rateLimitHits)',
    );
    if (_disposed) return;
    final until = DateTime.now().add(d);
    if (_pausedUntil == null || until.isAfter(_pausedUntil!)) {
      _pausedUntil = until;
    }
    notifyListeners();
    _armResumeTimer();
  }

  // Timers can fire a little early; re-check so the banner can never get stuck.
  void _armResumeTimer() {
    _resumeTimer?.cancel();
    final left = _pausedUntil!.difference(DateTime.now());
    _resumeTimer = Timer(left > Duration.zero ? left : Duration.zero, () {
      if (_disposed) return;
      if (pausedNow) {
        _armResumeTimer();
        return;
      }
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _resumeTimer?.cancel();
    while (_slotWaiters.isNotEmpty) {
      final c = _slotWaiters.removeFirst();
      if (!c.isCompleted) c.complete();
    }
    super.dispose();
  }
}

/// Reads `{"format": "..."}` from an engine 415 body; null when absent.
String? _formatFrom(List<int>? body) {
  if (body == null || body.isEmpty) return null;
  try {
    final j = jsonDecode(utf8.decode(body));
    if (j is Map && j['format'] is String) return j['format'] as String;
  } catch (_) {}
  return null;
}
