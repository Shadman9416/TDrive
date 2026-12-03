import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../state/thumbnail_fetcher.dart';

/// One thumbnail tile. Waits a moment before asking the engine, and gives the
/// request up if the tile scrolls away first, so a fast fling over a big album
/// does not queue hundreds of Telegram downloads.
class NetworkThumb extends StatefulWidget {
  final String url;
  final ThumbnailFetcher fetcher;
  final Duration startDelay;
  final bool isVideo;

  const NetworkThumb({
    super.key,
    required this.url,
    required this.fetcher,
    this.startDelay = const Duration(milliseconds: 150),
    this.isVideo = false,
  });

  @override
  State<NetworkThumb> createState() => _NetworkThumbState();
}

class _NetworkThumbState extends State<NetworkThumb> {
  Uint8List? _bytes;
  bool _failed = false;
  Timer? _timer;
  CancelToken? _cancel;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void didUpdateWidget(NetworkThumb old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) {
      _stop();
      _bytes = null;
      _failed = false;
      _begin();
    }
  }

  void _begin() {
    final hit = widget.fetcher.cached(widget.url);
    if (hit != null) {
      _bytes = hit;
      return;
    }
    _timer = Timer(widget.startDelay, _load);
  }

  Future<void> _load() async {
    final cancel = _cancel = CancelToken();
    try {
      final b = await widget.fetcher.fetch(widget.url, cancel);
      if (mounted && !cancel.isCancelled) setState(() => _bytes = b);
    } catch (_) {
      if (mounted && !cancel.isCancelled) setState(() => _failed = true);
    }
  }

  void _stop() {
    _timer?.cancel();
    final c = _cancel;
    if (c != null && !c.isCancelled) c.cancel('scrolled away');
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        fit: BoxFit.cover,
        cacheWidth: 256,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) =>
            widget.isVideo ? const VideoPlaceholderTile() : const BrokenTile(),
      );
    }
    if (_failed) {
      return widget.isVideo ? const VideoPlaceholderTile() : const BrokenTile();
    }
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
    );
  }
}

class BrokenTile extends StatelessWidget {
  const BrokenTile({super.key});
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: const Center(child: Icon(Icons.broken_image_outlined, size: 20)),
  );
}

class VideoPlaceholderTile extends StatelessWidget {
  const VideoPlaceholderTile({super.key});
  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: Colors.black87,
    child: Center(child: Icon(Icons.videocam, size: 24, color: Colors.white70)),
  );
}
