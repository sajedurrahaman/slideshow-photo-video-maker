import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/theme/app_theme.dart';
import '../models/models.dart';

/// Cover artwork for the editor's compact music picker.
class MusicCover extends StatelessWidget {
  const MusicCover({
    super.key,
    required this.track,
    required this.selected,
    required this.playing,
  });

  final MusicTrack track;
  final bool selected;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final cover = track.coverAsset;
    return ColoredBox(
      color: const Color(0xFFE4F8FC),
      child: Center(
        child: ClipOval(
          child: SizedBox.square(
            dimension: 42,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (cover != null)
                  SvgPicture.asset(cover, fit: BoxFit.cover)
                else
                  const ColoredBox(
                    color: AppColors.primary,
                    child: Icon(Icons.music_note_rounded, color: Colors.white, size: 25),
                  ),
                if (selected)
                  ColoredBox(
                    color: Colors.black.withValues(alpha: 0.30),
                    child: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
