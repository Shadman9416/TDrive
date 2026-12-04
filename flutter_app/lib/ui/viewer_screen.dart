import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/gallery.dart';
import '../api/bridge_client.dart' show DownloadsApi;
import '../models/downloads.dart';
import '../models/images.dart';
import '../state/download_controller.dart';
import '../state/gallery_providers.dart';
import '../state/gallery_source.dart';
import '../state/thumbnail_fetcher.dart';
import 'file_row.dart' show formatBytes;
import 'video_slide.dart';
import 'photo_error_text.dart';
import 'viewer_chrome.dart';

class VideoPagePlaceholder extends StatelessWidget {
  final GalleryItem item;
  const VideoPagePlaceholder({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.videocam, size: 64, color: Colors.white54),
          Icon(Icons.play_circle_fill, size: 64, color: Colors.white),
        ],
      ),
    );
  }
}

class ViewerScreen extends ConsumerStatefulWidget {
  final GallerySource source;
  final ImageSession session;
  final int initialIndex;
  final void Function(GalleryItem item)? onInfo;

  const ViewerScreen({
    super.key,
    required this.source,
    required this.session,
    required this.initialIndex,
    this.onInfo,
  });

  @override
  ConsumerState<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends ConsumerState<ViewerScreen> {
  late final PageController _pageController;
  late int _currentIndex;
  bool _showUi = true;
  double _currentScale = 1.0;
  int _direction = 1;
  CancelToken? _preloadToken;
  Timer? _preloadTimer;

  /// After the current photo is on screen, quietly warm the next one in the
  /// swipe direction, then the previous, then one more ahead. One at a time,
  /// photos only, cancelled as soon as the page changes.
  void _schedulePreload() {
    if (!mounted) return;
    _preloadToken?.cancel('page changed');
    _preloadTimer?.cancel();
    final token = _preloadToken = CancelToken();
    final at = _currentIndex;
    _preloadTimer = Timer(const Duration(milliseconds: 400), () async {
      if (!mounted || token.isCancelled) return;
      final fetcher = ref.read(thumbnailFetcherProvider);
      for (final off in [_direction, -_direction, 2 * _direction]) {
        if (!mounted || token.isCancelled || _currentIndex != at) return;
        final i = at + off;
        if (i < 0 || i >= widget.source.totalCount) continue;
        final item = widget.source.peek(i);
        if (item == null || item.isVideo) continue;
        await fetcher.preload(widget.session.originalUrl(item), token);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _preloadTimer?.cancel();
    _preloadToken?.cancel('viewer closed');
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF05060A),
      body: Stack(
        children: [
          GestureDetector(
            onTap: () => setState(() => _showUi = !_showUi),
            // Rebuild when the source finishes loading a page, so a spinner
            // for a not-yet-loaded photo turns into the photo.
            child: ListenableBuilder(
              listenable: widget.source,
              builder: (context, _) => PageView.builder(
                controller: _pageController,
                itemCount: widget.source.totalCount,
                physics: _currentScale > 1.01
                    ? const NeverScrollableScrollPhysics()
                    : const PageScrollPhysics(),
                onPageChanged: (index) {
                  _preloadToken?.cancel('page changed');
                  _preloadTimer?.cancel();
                  setState(() {
                    _direction = index >= _currentIndex ? 1 : -1;
                    _currentIndex = index;
                    _currentScale = 1.0;
                  });
                  _schedulePreload();
                },
                itemBuilder: (context, index) {
                  final item = widget.source.peek(index);
                  if (item == null) {
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => widget.source.request(index),
                    );
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (item.isVideo) {
                    return buildVideoPage(item, index);
                  }
                  return _PhotoPage(
                    key: ValueKey('photo-${item.msgId}'),
                    item: item,
                    session: widget.session,
                    onFullLoaded: index == _currentIndex
                        ? _schedulePreload
                        : null,
                    onScaleChanged: (scale) {
                      if ((scale - _currentScale).abs() > 0.01) {
                        setState(() => _currentScale = scale);
                      }
                    },
                  );
                },
              ),
            ),
          ),
          if (_showUi)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ViewerTopBar(
                label: _label(),
                onClose: () => Navigator.of(context).pop(),
                onInfo: widget.onInfo == null
                    ? null
                    : () {
                        final item = widget.source.peek(_currentIndex);
                        if (item != null) widget.onInfo!(item);
                      },
              ),
            ),
        ],
      ),
    );
  }

  String _label() {
    final item = widget.source.peek(_currentIndex);
    final pos = '${_currentIndex + 1} / ${widget.source.totalCount}';
    return item == null ? pos : '$pos · ${formatBytes(item.size)}';
  }

  Widget buildVideoPage(GalleryItem item, int index) {
    return VideoSlide(
      key: ValueKey('video-${item.msgId}'),
      item: item,
      session: widget.session,
      active: index == _currentIndex,
    );
  }
}

class _PhotoPage extends ConsumerStatefulWidget {
  final GalleryItem item;
  final ImageSession session;
  final ValueChanged<double> onScaleChanged;
  final VoidCallback? onFullLoaded;

  const _PhotoPage({
    super.key,
    required this.item,
    required this.session,
    required this.onScaleChanged,
    this.onFullLoaded,
  });

  @override
  ConsumerState<_PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends ConsumerState<_PhotoPage> {
  final TransformationController _transformationController =
      TransformationController();
  CancelToken? _cancelToken;
  Uint8List? _photoBytes;
  bool _fullRes = false;
  bool _failed = false;
  bool _is410 = false;
  bool _is415 = false;
  String? _errorDetail;
  String? _explanation;
  FallbackOutcome _fallbackOutcome = FallbackOutcome.notTried;
  bool _fallbackLoading = false;
  DownloadsApi? _downloadsApi;
  String? _downloadId;

  /// Largest file the on-phone fallback will download just to look at it.
  static const _maxFallbackBytes = 30 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _transformationController.addListener(_onTransformationChanged);
    final warm = ref
        .read(thumbnailFetcherProvider)
        .cachedBig(widget.session.originalUrl(widget.item));
    if (warm != null) {
      // Preloaded: show it on the first frame, no spinner.
      _photoBytes = warm;
      _fullRes = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.onFullLoaded?.call(),
      );
      return;
    }
    _loadPreview();
  }

  void _onTransformationChanged() {
    final scale = _transformationController.value.getMaxScaleOnAxis();
    widget.onScaleChanged(scale);
  }

  /// Loads the full-size photo only. The grid thumbnail is never shown here,
  /// so the user never sees the same photo at two sizes. The 1600px preview is
  /// requested only as a fallback when the original is refused (too big,
  /// unsupported, offline).
  Future<void> _loadPreview() async {
    final fetcher = ref.read(thumbnailFetcherProvider);
    final token = CancelToken();
    _cancelToken?.cancel('reload');
    _cancelToken = token;

    ThumbnailException? originalError;
    String originalDetail = 'ok';
    try {
      final full = await fetcher.fetch(
        widget.session.originalUrl(widget.item),
        token,
        big: true,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _photoBytes = full;
        _fullRes = true;
      });
      widget.onFullLoaded?.call();
      return;
    } on ThumbnailException catch (e) {
      originalError = e;
      originalDetail =
          '${e.status ?? 'none'}${e.format == null ? '' : ' (${e.format})'}';
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      originalDetail = e.runtimeType.toString();
    }
    if (!mounted || token.isCancelled) return;

    var previewDetail = 'not tried';
    int? previewStatus;
    final needsFallback = originalError?.status == 415;
    if (originalError?.status != 410) {
      try {
        final bytes = await fetcher.fetch(
          widget.session.previewUrl(widget.item),
          token,
        );
        if (!mounted || token.isCancelled) return;
        setState(() {
          _photoBytes = bytes;
        });
        return;
      } catch (e) {
        if (!mounted || token.isCancelled) return;
        previewStatus = e is ThumbnailException ? e.status : null;
        previewDetail = e is ThumbnailException
            ? '${e.status ?? 'none'}'
            : e.runtimeType.toString();
      }
    }
    if (needsFallback) {
      // The engine will not serve this file (gif, bmp, heic, mis-named...).
      // Download it and let the phone's own decoder try.
      setState(() => _fallbackLoading = true);
      final bytes = await _fetchViaDownload(token);
      if (!mounted || token.isCancelled) return;
      if (bytes != null) {
        setState(() {
          _fallbackLoading = false;
          _photoBytes = bytes;
          _fullRes = true;
        });
        widget.onFullLoaded?.call();
        return;
      }
      setState(() => _fallbackLoading = false);
    }
    setState(() {
      _failed = true;
      _is410 = originalError?.status == 410;
      _is415 = originalError?.status == 415;
      _errorDetail = 'original: $originalDetail, preview: $previewDetail';
      _explanation = explainPhotoFailure(
        fileName: widget.item.name,
        originalStatus: originalError?.status,
        format: originalError?.format,
        previewStatus: previewStatus,
        fallback: _fallbackOutcome,
      );
    });
  }

  /// Downloads the file through the bridge and returns its bytes only if the
  /// phone can decode them; null otherwise (too big, busy, undecodable).
  Future<Uint8List?> _fetchViaDownload(CancelToken token) async {
    _fallbackOutcome = FallbackOutcome.downloadFailed;
    if (widget.item.size > _maxFallbackBytes) {
      _fallbackOutcome = FallbackOutcome.tooBig;
      return null;
    }
    DownloadsApi? api;
    String? id;
    var finished = false;
    try {
      final dl = ref.read(downloadsApiProvider);
      api = dl;
      _downloadsApi = dl;
      id = await dl.startDownload(widget.item.msgId);
      _downloadId = id;
      while (mounted && !token.isCancelled) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted || token.isCancelled) break;
        final st = await dl.downloadStatus(id);
        if (st.state == DownloadState.done && st.path != null) {
          finished = true;
          final bytes = await File(st.path!).readAsBytes();
          try {
            final codec = await ui.instantiateImageCodec(bytes);
            codec.dispose();
          } catch (_) {
            _fallbackOutcome = FallbackOutcome.cannotDecode;
            return null;
          }
          return bytes;
        }
        if (st.state != DownloadState.running) {
          finished = true;
          break;
        }
      }
    } catch (_) {
      finished = id == null;
    } finally {
      if (id != null && !finished) {
        unawaited(api?.cancelDownload(id).catchError((_) {}));
      }
      if (_downloadId == id) _downloadId = null;
    }
    return null;
  }

  @override
  void dispose() {
    final pending = _downloadId;
    if (pending != null) {
      unawaited(_downloadsApi?.cancelDownload(pending).catchError((_) {}));
    }
    _cancelToken?.cancel('page disposed');
    _transformationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final initialBytes = _photoBytes;

    if (_failed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _is410
                  ? 'Photo changed'
                  : _is415
                  ? "Can't preview this photo"
                  : 'Could not load photo',
              style: const TextStyle(color: Colors.white),
            ),
            if (!_is410 && _explanation != null) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  _explanation!,
                  key: const Key('photo_error_explain'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
              ),
            ],
            if (!_is410 && _errorDetail != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorDetail!,
                key: const Key('photo_error_detail'),
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
            if (!_is415) ...[
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () {
                  setState(() {
                    _failed = false;
                    _is410 = false;
                  });
                  _loadPreview();
                },
                child: const Text('Retry'),
              ),
            ],
          ],
        ),
      );
    }

    final viewer = InteractiveViewer(
      transformationController: _transformationController,
      minScale: 1.0,
      maxScale: 5.0,
      child: Center(
        child: initialBytes != null
            // Fill the page so a small cached thumbnail is scaled up to the
            // same footprint the full photo will have (no size jump).
            ? SizedBox.expand(
                child: Image.memory(
                  initialBytes,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  gaplessPlayback: true,
                  cacheWidth: _fullRes ? 4096 : null,
                ),
              )
            : _fallbackLoading
            ? const Column(
                key: Key('photo_fallback_loading'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Opening a full copy…',
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
              )
            : const SizedBox(
                key: Key('photo_loading'),
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
      ),
    );
    return Stack(fit: StackFit.expand, children: [viewer]);
  }
}
