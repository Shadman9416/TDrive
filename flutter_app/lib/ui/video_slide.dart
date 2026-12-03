import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../api/bridge_client.dart';
import '../models/gallery.dart';
import '../models/images.dart';
import '../models/media.dart';
import '../state/gallery_providers.dart';
import 'network_thumb.dart';
import 'theme.dart';
import 'viewer_chrome.dart';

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
  int? _scrubMs;
  String? _skipHint;
  Timer? _hintTimer;
  bool _error = false;
  MediaApi? _mediaApi;
  MediaStream? _stream;
  VideoPlayerController? _controller;
  Uint8List? _posterBytes;
  CancelToken? _posterToken;

  @override
  void didUpdateWidget(VideoSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.active && !widget.active) ||
        oldWidget.item.msgId != widget.item.msgId) {
      _teardown(notify: true);
    }
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _teardown(notify: false);
    super.dispose();
  }

  Future<void> _teardown({required bool notify}) async {
    _gen++;
    _posterToken?.cancel('closed');
    _posterToken = null;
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
        final posterToken = _posterToken = CancelToken();
        fetcher
            .fetch(stream.thumbnailUrl, posterToken)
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
        if (!mounted) return;
        setState(() {
          _error = true;
          _opening = false;
        });
      }
    }
  }

  void _togglePlay() {
    final c = _controller;
    if (c == null) return;
    if (c.value.isPlaying) {
      c.pause();
    } else {
      c.play();
    }
  }

  Future<void> _skip(Duration delta) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final total = c.value.duration;
    var target = c.value.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (target > total) target = total;
    setState(() => _skipHint = delta.isNegative ? '-10s' : '+10s');
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _skipHint = null);
    });
    await c.seekTo(target);
  }

  void _onControllerUpdate() {
    if (mounted) {
      setState(() {});
    }
  }

  TextStyle _timeStyle(Color c) => TextStyle(
    color: c,
    fontSize: 12,
    fontWeight: FontWeight.w600,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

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

      final value = controller.value;
      final totalMs = value.duration.inMilliseconds;
      final posMs = value.position.inMilliseconds.clamp(
        0,
        totalMs > 0 ? totalMs : 1,
      );
      return Stack(
        alignment: Alignment.center,
        children: [
          if (showPoster)
            Positioned.fill(
              child: Image.memory(_posterBytes!, fit: BoxFit.cover),
            ),
          Center(
            child: AspectRatio(
              aspectRatio: value.aspectRatio == 0 ? 16 / 9 : value.aspectRatio,
              child: VideoPlayer(controller),
            ),
          ),
          // Gesture layer: tap = play/pause, double tap on the left or right
          // half = skip 10 s back or forward. Sits under the control bar.
          Positioned.fill(
            bottom: 72,
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    button: true,
                    label: 'Play or pause. Double tap to go back 10 seconds',
                    child: GestureDetector(
                      key: const Key('video_seek_back_zone'),
                      behavior: HitTestBehavior.opaque,
                      onTap: _togglePlay,
                      onDoubleTap: () => _skip(const Duration(seconds: -10)),
                    ),
                  ),
                ),
                Expanded(
                  child: Semantics(
                    button: true,
                    label:
                        'Play or pause. Double tap to skip forward 10 seconds',
                    child: GestureDetector(
                      key: const Key('video_seek_forward_zone'),
                      behavior: HitTestBehavior.opaque,
                      onTap: _togglePlay,
                      onDoubleTap: () => _skip(const Duration(seconds: 10)),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_skipHint != null)
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _skipHint!,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
            ),
          if (!value.isPlaying && !value.isBuffering && _scrubMs == null)
            Center(
              child: GlassPlayButton(
                key: const Key('video_center_play'),
                playing: false,
                onPressed: _togglePlay,
              ),
            ),
          if (value.isBuffering)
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
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xDD000000)],
                ),
              ),
              padding: const EdgeInsets.fromLTRB(18, 40, 18, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 48,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 5,
                        activeTrackColor: AppColors.accent,
                        inactiveTrackColor: const Color(0x33FFFFFF),
                        thumbColor: Colors.white,
                        overlayColor: const Color(0x335A8DFF),
                        trackShape: const RoundedRectSliderTrackShape(),
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 9,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 18,
                        ),
                      ),
                      child: Slider(
                        key: const Key('video_seek_slider'),
                        min: 0,
                        max: (totalMs > 0 ? totalMs : 1).toDouble(),
                        value: (_scrubMs ?? posMs).toDouble(),
                        onChangeStart: (_) => _scrubMs = posMs,
                        onChanged: totalMs > 0
                            ? (v) => setState(() => _scrubMs = v.round())
                            : null,
                        onChangeEnd: (v) async {
                          final target = Duration(milliseconds: v.round());
                          await controller.seekTo(target);
                          if (mounted) setState(() => _scrubMs = null);
                        },
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Text(
                        _formatDuration(
                          Duration(milliseconds: _scrubMs ?? posMs),
                        ),
                        style: _timeStyle(AppColors.text),
                      ),
                      const Spacer(),
                      IconButton(
                        key: const Key('video_play_toggle'),
                        tooltip: 'Play or pause',
                        icon: Icon(
                          value.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                        onPressed: _togglePlay,
                      ),
                      const Spacer(),
                      Text(
                        _formatDuration(value.duration),
                        style: _timeStyle(const Color(0xA0FFFFFF)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    final fetcher = ref.read(thumbnailFetcherProvider);
    final thumbUrl = widget.session.thumbnailUrl(widget.item);

    return Semantics(
      button: true,
      label: 'Play video',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _opening ? null : _playVideo,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: NetworkThumb(
                url: thumbUrl,
                fetcher: fetcher,
                isVideo: true,
              ),
            ),
            Container(
              color: Colors.black26,
              alignment: Alignment.center,
              child: _opening
                  ? const CircularProgressIndicator(color: Colors.white)
                  : const GlassPlayButton(
                      key: Key('video_play_button'),
                      playing: false,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
