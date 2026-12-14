import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/video_grade.dart';

/// Effects here are clipped to the foreground, leaving the canvas fill intact.
class VideoGradePreview extends StatelessWidget {
  const VideoGradePreview({
    super.key,
    required this.grade,
    required this.child,
  });
  final VideoGrade grade;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = grade.colorFilter;
    final clarity = grade.value(VideoAdjustment.clarity);
    final sharpen = grade.value(VideoAdjustment.sharpen);
    Widget result = child;
    if (color != null) {
      result = ColorFiltered(colorFilter: color, child: result);
    }
    final bands = [
      (0.0, .32, grade.value(VideoAdjustment.blacks)),
      (.27, .35, grade.value(VideoAdjustment.shadows)),
      (.73, .35, grade.value(VideoAdjustment.highlights)),
      (1.0, .32, grade.value(VideoAdjustment.whites)),
      for (var i = 0; i < 3; i++) ((i + 1) * .25, .25, grade.curve[i]),
    ];
    final grain = grade.value(VideoAdjustment.grain);
    final vignette = grade.value(VideoAdjustment.vignette);
    if (bands.any((b) => b.$3 != 0)) {
      result = ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            result,
            for (final (center, width, amount) in bands)
              if (amount != 0)
                BackdropFilter(
                  filter: _toneMask(center, width, amount),
                  child: const SizedBox.expand(),
                ),
          ],
        ),
      );
    }
    if (clarity > 0) {
      result = VideoSharpen(amount: clarity * .7, sigma: 8, child: result);
    }
    if (sharpen > 0) result = VideoSharpen(amount: sharpen, child: result);
    if (grain != 0 || vignette != 0) {
      result = ClipRect(
        child: CustomPaint(
          foregroundPainter: _FinishPainter(vignette, grain),
          child: result,
        ),
      );
    }
    return result;
  }

  // Two clipped luminance ramps form a triangular alpha mask. The outer
  // matrix blends black or white only over the requested tonal range.
  ui.ImageFilter _toneMask(double center, double width, double amount) {
    final color = amount > 0 ? 255.0 : 0.0;
    final weight = amount.abs() * .55;
    return ui.ImageFilter.compose(
      inner: ColorFilter.matrix([
        for (final start in [center - width, center]) ...[
          .213 / width,
          .715 / width,
          .072 / width,
          0,
          -255 * start / width,
        ],
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
      ]),
      outer: ColorFilter.matrix([
        for (var i = 0; i < 3; i++) ...[0, 0, 0, 0, color],
        weight,
        -weight,
        0,
        0,
        0,
      ]),
    );
  }
}

class _FinishPainter extends CustomPainter {
  const _FinishPainter(this.vignette, this.grain);
  final double vignette, grain;
  static final _noise = List.generate(2, (i) {
    final random = math.Random(37 + i);
    return List.generate(
      1100,
      (_) => Offset(random.nextDouble() * 64, random.nextDouble() * 64),
    );
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (vignette != 0) {
      final tint = vignette > 0 ? Colors.black : Colors.white;
      canvas.save();
      canvas.scale(size.width, size.height);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 1, 1),
        Paint()
          ..shader = ui.Gradient.radial(
            const Offset(.5, .5),
            .71,
            [
              tint.withValues(alpha: 0),
              tint.withValues(alpha: .85 * vignette.abs()),
            ],
            [.36, 1],
          ),
      );
      canvas.restore();
    }
    if (grain > 0) {
      final paint = Paint()..strokeWidth = .85;
      canvas.clipRect(rect);
      for (var i = 0; i < 2; i++) {
        paint.color = (i == 0 ? Colors.white : Colors.black).withValues(
          alpha: .34 * grain,
        );
        for (var y = 0.0; y < size.height; y += 64) {
          canvas.save();
          canvas.translate(0, y);
          for (var x = 0.0; x < size.width; x += 64) {
            canvas.drawPoints(ui.PointMode.points, _noise[i], paint);
            canvas.translate(64, 0);
          }
          canvas.restore();
        }
      }
    }
  }

  @override
  bool shouldRepaint(_FinishPainter old) =>
      old.vignette != vignette || old.grain != grain;
}

/// Unsharp mask on the video layer alone. Mixing in inverted blur with alpha
/// k/(1+2k), then expanding contrast, yields source + k*(source - blur).
class VideoSharpen extends StatelessWidget {
  const VideoSharpen({
    super.key,
    required this.amount,
    this.sigma = 1.6,
    required this.child,
  });
  final double amount, sigma;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (amount <= 0) return child;
    final gain = 1 + 2 * amount;
    final shift = -255 * amount;
    return ColorFiltered(
      colorFilter: ColorFilter.matrix([
        gain,
        0,
        0,
        0,
        shift,
        0,
        gain,
        0,
        0,
        shift,
        0,
        0,
        gain,
        0,
        shift,
        0,
        0,
        0,
        1,
        0,
      ]),
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            child,
            BackdropFilter(
              filter: ui.ImageFilter.compose(
                inner: ui.ImageFilter.blur(
                  sigmaX: sigma,
                  sigmaY: sigma,
                  tileMode: TileMode.clamp,
                ),
                outer: ColorFilter.matrix([
                  -1,
                  0,
                  0,
                  0,
                  255,
                  0,
                  -1,
                  0,
                  0,
                  255,
                  0,
                  0,
                  -1,
                  0,
                  255,
                  0,
                  0,
                  0,
                  amount / gain,
                  0,
                ]),
              ),
              child: const SizedBox.expand(),
            ),
          ],
        ),
      ),
    );
  }
}
