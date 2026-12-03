import 'dart:ui';

import 'package:flutter/material.dart';

import 'theme.dart';

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var v = bytes / 1024;
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v >= 100 ? 0 : 1)} ${units[i]}';
}

/// Round frosted-glass icon button used on top of photos and video.
class GlassIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;

  const GlassIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 44,
    this.iconSize = 22,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: ClipOval(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Material(
              color: const Color(0x66141826),
              shape: const CircleBorder(
                side: BorderSide(color: Color(0x33FFFFFF)),
              ),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onPressed,
                child: SizedBox(
                  width: size,
                  height: size,
                  child: Icon(icon, size: iconSize, color: AppColors.text),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Top bar: glass back button, file name and a one-line detail.
class ViewerTopBar extends StatelessWidget {
  final String title;
  final String subtitle;
  final VoidCallback onClose;

  const ViewerTopBar({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xB3000000), Color(0x00000000)],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          child: Row(
            children: [
              GlassIconButton(
                icon: Icons.arrow_back_ios_new_rounded,
                iconSize: 18,
                tooltip: 'Close',
                onPressed: onClose,
              ),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xB0FFFFFF),
                      ),
                    ),
                  ],
                ),
              ),
              // Keeps the title optically centred against the back button.
              const SizedBox(width: 44),
            ],
          ),
        ),
      ),
    );
  }
}

/// Large frosted play/pause circle shown over video.
class GlassPlayButton extends StatelessWidget {
  final bool playing;
  final VoidCallback? onPressed;

  const GlassPlayButton({super.key, required this.playing, this.onPressed});

  @override
  Widget build(BuildContext context) {
    return GlassIconButton(
      icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
      tooltip: playing ? 'Pause' : 'Play',
      onPressed: onPressed,
      size: 76,
      iconSize: 38,
    );
  }
}
