import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../api/bridge_client.dart';
import '../models/gallery.dart';
import '../models/images.dart';
import '../models/media.dart';
import '../state/gallery_providers.dart';
import 'network_thumb.dart';

typedef VideoControllerFactory = VideoPlayerController Function(Uri url);

class VideoSlide extends ConsumerStatefulWidget {
  final GalleryItem item;
  final ImageSession session;
  final bool active;
  final VideoControllerFactory? factory;

  const VideoSlide({
    super.key,
    required this.item,
    required this.session,
    required this.active,
    this.factory,
  });

  @override
  ConsumerState<VideoSlide> createState() => _VideoSlideState();
}

class _VideoSlideState extends ConsumerState<VideoSlide> {
  int _gen = 0;
  bool _opening = false;
  bool _error = false;
  MediaApi? _mediaApi;
  MediaStream? _stream;
  VideoPlayerController? _controller;
  Uint8List? _posterBytes;

  @override
  void didUpdateWidget(VideoSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      _teardown(notify: true);
    }
  }

  @override
  void dispose() {
    _teardown(notify: false);
    super.dispose();
  }

  Future<void> _teardown({required bool notify}) async {
    _gen++;
    final stream = _stream;
    _stream = null;
    final mediaApi = _mediaApi;
    _mediaApi = null;
    final controller = _controller;
    _controller = null;
    _posterBytes = null;
    _opening = false;
    _error = false;

    if (controller != null) {
      try {
        controller.removeListener(_onControllerUpdate);
        await controller.pause();
      } catch (_) {}
      await controller.dispose();
    }

    if (stream != null && mediaApi != null) {
      try {
        await mediaApi.closeMedia(stream.token);
      } catch (_) {}
    }

    if (notify && mounted) {
      setState(() {});
    }
  }

  Future<void> _playVideo() async {
    if (_opening || _controller != null) return;
    setState(() {
      _opening = true;
      _error = false;
    });

    final gen = _gen;
    MediaStream? stream;
    MediaApi? mediaApi;
    try {
      mediaApi = ref.read(mediaApiProvider);
      _mediaApi = mediaApi;
      stream = await mediaApi!.openMedia(widget.item.msgId);
      if (!mounted || !widget.active || gen != _gen) {
        await mediaApi.closeMedia(stream.token);
        return;
      }
      _stream = stream;

      if (stream.thumbnailUrl.isNotEmpty) {
        final fetcher = ref.read(thumbnailFetcherProvider);
        fetcher
            .fetchUrl(stream.thumbnailUrl)
            .then((bytes) {
              if (mounted && _stream == stream) {
                setState(() => _posterBytes = bytes);
              }
            })
            .catchError((_) {});
      }

      final factory =
          widget.factory ?? (uri) => VideoPlayerController.networkUrl(uri);
      final controller = factory(Uri.parse(stream.playUrl));
      _controller = controller;

      controller.addListener(_onControllerUpdate);
      await controller.initialize();

      if (!mounted || !widget.active || gen != _gen) {
        await _teardown(notify: false);
        return;
      }

      await controller.play();
      if (mounted) {
        setState(() {
          _opening = false;
        });
      }
    } catch (_) {
      if (stream != null && mediaApi != null && _stream != null) {
        try {
          _stream = null;
          _mediaApi = null;
          await mediaApi.closeMedia(stream.token);
        } catch (_) {}
      }
      if (mounted) {
        await _teardown(notify: true);
        setState(() {
          _error = true;
          _opening = false;
        });
      }
    }
  }

  void _onControllerUpdate() {
    if (mounted) {
      setState(() {});
    }
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    if (_error) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              "Can't play this video",
              style: TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () {
                setState(() => _error = false);
                _playVideo();
              },
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      final showPoster =
          _posterBytes != null &&
          controller.value.position == Duration.zero &&
          !controller.value.isPlaying;

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (controller.value.isPlaying) {
            controller.pause();
          } else {
            controller.play();
          }
        },
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (showPoster)
              Positioned.fill(
                child: Image.memory(_posterBytes!, fit: BoxFit.cover),
              ),
            Center(
              child: AspectRatio(
                aspectRatio: controller.value.aspectRatio == 0
                    ? 16 / 9
                    : controller.value.aspectRatio,
                child: VideoPlayer(controller),
              ),
            ),
            if (controller.value.isBuffering)
              const Center(
                child: CircularProgressIndicator(
                  key: Key('video_buffering'),
                  color: Colors.white,
                ),
              ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                color: Colors.black54,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    IconButton(
                      key: const Key('video_play_toggle'),
                      tooltip: 'Play or pause',
                      icon: Icon(
                        controller.value.isPlaying
                            ? Icons.pause
                            : Icons.play_arrow,
                        color: Colors.white,
                      ),
                      onPressed: () {
                        if (controller.value.isPlaying) {
                          controller.pause();
                        } else {
                          controller.play();
                        }
                      },
                    ),
                    Text(
                      '${_formatDuration(controller.value.position)} / ${_formatDuration(controller.value.duration)}',
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: VideoProgressIndicator(
                        controller,
                        allowScrubbing: true,
                        colors: const VideoProgressColors(
                          playedColor: Colors.blue,
                          bufferedColor: Colors.white30,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    final fetcher = ref.read(thumbnailFetcherProvider);
    final thumbUrl = widget.session.thumbnailUrl(widget.item);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _opening ? null : _playVideo,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: NetworkThumb(url: thumbUrl, fetcher: fetcher, isVideo: true),
          ),
          Container(
            color: Colors.black26,
            alignment: Alignment.center,
            child: _opening
                ? const CircularProgressIndicator(color: Colors.white)
                : const Icon(
                    Icons.play_circle_fill,
                    size: 64,
                    color: Colors.white,
                    key: Key('video_play_button'),
                  ),
          ),
        ],
      ),
    );
  }
}
