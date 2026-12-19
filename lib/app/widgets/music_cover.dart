import 'package:flutter/material.dart';

import '../models/models.dart';

/// Music artwork used by the compact editor picker cards.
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
    return Semantics(
      label: track.title,
      child: Center(
        child: Container(
          width: 44,
          height: 44,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              colors: [Color(0xFF20E3CA), Color(0xFF29BDE9)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: selected
              ? Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 27,
                )
              : const Center(
                  child: CustomPaint(
                    key: ValueKey('music-note-artwork'),
                    size: Size(28, 28),
                    painter: _DoubleMusicNotePainter(),
                  ),
                ),
        ),
      ),
    );
  }
}

class _DoubleMusicNotePainter extends CustomPainter {
  const _DoubleMusicNotePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = Colors.white;
    final beam = Path()
      ..moveTo(10, 6)
      ..lineTo(22, 3)
      ..lineTo(22, 8)
      ..lineTo(10, 11)
      ..close();
    canvas.drawPath(beam, fill);
    canvas.drawRect(const Rect.fromLTWH(10, 9, 2.8, 11), fill);
    canvas.drawRect(const Rect.fromLTWH(19.2, 6, 2.8, 10), fill);
    canvas.drawOval(const Rect.fromLTWH(4, 17, 9, 6.5), fill);
    canvas.drawOval(const Rect.fromLTWH(13.2, 13, 9, 6.5), fill);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
