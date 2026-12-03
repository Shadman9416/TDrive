import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/gallery.dart';
import '../models/images.dart';
import '../state/gallery_providers.dart';
import '../state/gallery_source.dart';
import '../state/thumbnail_fetcher.dart';
import 'video_slide.dart';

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

  const ViewerScreen({
    super.key,
    required this.source,
    required this.session,
    required this.initialIndex,
  });

  @override
  ConsumerState<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends ConsumerState<ViewerScreen> {
  late final PageController _pageController;
  late int _currentIndex;
  bool _showUi = true;
  double _currentScale = 1.0;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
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
            child: PageView.builder(
              controller: _pageController,
              itemCount: widget.source.totalCount,
              physics: _currentScale > 1.01
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              onPageChanged: (index) {
                setState(() {
                  _currentIndex = index;
                  _currentScale = 1.0;
                });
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
                  item: item,
                  session: widget.session,
                  onScaleChanged: (scale) {
                    if ((scale - _currentScale).abs() > 0.01) {
                      setState(() => _currentScale = scale);
                    }
                  },
                );
              },
            ),
          ),
          if (_showUi)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AppBar(
                backgroundColor: Colors.transparent,
                flexibleSpace: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xAA000000), Color(0x00000000)],
                    ),
                  ),
                ),
                foregroundColor: Colors.white,
                title: Text(
                  '${_currentIndex + 1} / ${widget.source.totalCount}',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                leading: IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget buildVideoPage(GalleryItem item, int index) {
    return VideoSlide(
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

  const _PhotoPage({
    required this.item,
    required this.session,
    required this.onScaleChanged,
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

  @override
  void initState() {
    super.initState();
    _transformationController.addListener(_onTransformationChanged);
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
    try {
      final full = await fetcher.fetch(
        widget.session.originalUrl(widget.item),
        token,
        remember: false,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _photoBytes = full;
        _fullRes = true;
      });
      return;
    } on ThumbnailException catch (e) {
      originalError = e;
    } catch (_) {
      if (!mounted || token.isCancelled) return;
    }
    if (!mounted || token.isCancelled) return;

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
      } catch (_) {
        if (!mounted || token.isCancelled) return;
      }
    }
    setState(() {
      _failed = true;
      _is410 = originalError?.status == 410;
    });
  }

  @override
  void dispose() {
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
              _is410 ? 'Photo changed' : 'Could not load photo',
              style: const TextStyle(color: Colors.white),
            ),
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
