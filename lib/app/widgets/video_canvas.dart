import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

class VideoCanvasSettings {
  double scale = 1;
  Color color = Colors.black;
  double opacity = 1;
  int? blurLevel;
  String? imagePath;

  void selectColor(Color value) {
    color = value;
    blurLevel = null;
    imagePath = null;
  }

  void copyFillFrom(VideoCanvasSettings source) {
    color = source.color;
    opacity = source.opacity;
    blurLevel = source.blurLevel;
    imagePath = source.imagePath;
  }
}

/// The clip and its reveal scale together. The timeline effect, background,
/// and editor handles stay in canvas coordinates.
class VideoCanvas extends StatefulWidget {
  const VideoCanvas({
    super.key,
    required this.settings,
    required this.background,
    required this.child,
    required this.editing,
    this.timelineEffect,
    this.clipReveal,
    this.diamondProgress,
  });

  final VideoCanvasSettings settings;
  final Widget background;
  final Widget child;
  final bool editing;
  final Widget? timelineEffect;
  final Widget? clipReveal;
  final ValueListenable<double>? diamondProgress;

  @override
  State<VideoCanvas> createState() => _VideoCanvasState();
}

class _VideoCanvasState extends State<VideoCanvas> {
  double _initialScale = 1;

  @override
  void didUpdateWidget(covariant VideoCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      _initialScale = widget.settings.scale;
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final progress = widget.diamondProgress;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onScaleStart: widget.editing
          ? (_) => _initialScale = widget.settings.scale
          : null,
      onScaleUpdate: widget.editing
          ? (details) {
              if (details.pointerCount < 2) return;
              setState(() {
                widget.settings.scale = (_initialScale * details.scale).clamp(
                  0.1,
                  4.0,
                );
              });
            }
          : null,
      onDoubleTap: widget.editing
          ? () => setState(() => widget.settings.scale = 1)
          : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.background,
          Transform.scale(
            scale: widget.settings.scale,
            child: Center(
              child: progress == null
                  ? widget.child
                  : ClipPath(
                      clipper: DiamondOutClipper(progress),
                      child: widget.child,
                    ),
            ),
          ),
          ?widget.timelineEffect,
          if (widget.clipReveal case final reveal?)
            IgnorePointer(
              child: Transform.scale(
                scale: widget.settings.scale,
                child: Center(child: reveal),
              ),
            ),
          if (widget.editing)
            const Positioned(
              top: 8,
              left: 4,
              right: 4,
              child: AppText(
                'Pinch to resize · Double tap to reset',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  shadows: [Shadow(blurRadius: 4, color: Colors.black)],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class DiamondOutClipper extends CustomClipper<Path> {
  DiamondOutClipper(this.progress) : super(reclip: progress);
  final ValueListenable<double> progress;

  @override
  Path getClip(Size size) {
    final t = progress.value.clamp(0.0, 1.0);
    if (t == 0) return Path()..addRect(Offset.zero & size);
    if (t == 1) return Path();
    // Four panels leave a diamond and a narrow diagonal seam between them.
    final r = t;
    final gap = 0.014 * (t / 0.15).clamp(0.0, 1.0);
    final path = Path();
    for (var i = 0; i < 4; i++) {
      Offset point(double x, double y) {
        for (var j = 0; j < i; j++) {
          (x, y) = (-y, x);
        }
        return Offset((0.5 + x) * size.width, (0.5 + y) * size.height);
      }

      path.addPolygon([
        point(1 - r, -1),
        point(-1 - r + gap, -1),
        point(-r + gap / 2, -gap / 2),
      ], true);
    }
    return Path.combine(
      PathOperation.intersect,
      path,
      Path()..addRect(Offset.zero & size),
    );
  }

  @override
  bool shouldReclip(DiamondOutClipper oldClipper) =>
      oldClipper.progress != progress;
}
