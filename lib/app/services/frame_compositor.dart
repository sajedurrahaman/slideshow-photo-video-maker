import 'dart:ui' as ui;
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import '../core/constants/app_constants.dart';
import '../models/models.dart';
import '../widgets/text_overlay_paint.dart';

/// Bakes filters, letterbox BG, frame overlay, text & stickers into frames.
class FrameCompositor {
  static img.Image applyColorMatrix(img.Image src, List<double> matrix) {
    if (matrix.length != 20) return src;
    final out = src.clone();
    for (final pixel in out) {
      final r = pixel.r.toDouble();
      final g = pixel.g.toDouble();
      final b = pixel.b.toDouble();
      pixel
        ..r = (matrix[0] * r + matrix[1] * g + matrix[2] * b + matrix[4])
            .round()
            .clamp(0, 255)
        ..g = (matrix[5] * r + matrix[6] * g + matrix[7] * b + matrix[9])
            .round()
            .clamp(0, 255)
        ..b = (matrix[10] * r + matrix[11] * g + matrix[12] * b + matrix[14])
            .round()
            .clamp(0, 255);
    }
    return out;
  }

  static img.Image applyFilter(img.Image src, PhotoFilterPreset preset) {
    if (preset == PhotoFilterPreset.original) return src;
    final out = src.clone();
    switch (preset) {
      case PhotoFilterPreset.vivid:
        img.adjustColor(out, saturation: 1.35, contrast: 1.1);
      case PhotoFilterPreset.warm:
        img.adjustColor(out, saturation: 1.1);
        _tint(out, 1.08, 1.02, 0.92);
      case PhotoFilterPreset.cold:
        img.adjustColor(out, saturation: 0.95);
        _tint(out, 0.92, 1.0, 1.1);
      case PhotoFilterPreset.mono:
        img.grayscale(out);
      case PhotoFilterPreset.fade:
        img.adjustColor(out, contrast: 0.85, brightness: 1.08, saturation: 0.7);
      case PhotoFilterPreset.original:
        break;
    }
    return out;
  }

  static void _tint(img.Image image, double rM, double gM, double bM) {
    for (final p in image) {
      p
        ..r = (p.r * rM).clamp(0, 255).round()
        ..g = (p.g * gM).clamp(0, 255).round()
        ..b = (p.b * bM).clamp(0, 255).round();
    }
  }

  /// Places [src] into [w]x[h] canvas with [bgArgb], contain-fit
  /// (full photo visible; letterbox/pillarbox with background).
  static img.Image placeOnCanvas({
    required img.Image src,
    required int w,
    required int h,
    required int bgArgb,
    img.Image? blurPlate,
    int blurLevel = 0,
  }) {
    return placeOnCanvasLayers(
      src: src,
      w: w,
      h: h,
      bgArgb: bgArgb,
      blurPlate: blurPlate,
      blurLevel: blurLevel,
    ).composed;
  }

  /// Same layout as [placeOnCanvas], but keeps blur/solid plate and subject
  /// separate so photo animations can move only the subject.
  static ({
    img.Image composed,
    img.Image background,
    img.Image subject,
    int dx,
    int dy,
  })
  placeOnCanvasLayers({
    required img.Image src,
    required int w,
    required int h,
    required int bgArgb,
    img.Image? blurPlate,
    int blurLevel = 0,
  }) {
    final img.Image background;
    if (blurPlate != null) {
      final plate = blurLevel <= 0
          ? blurPlate
          : img.copyResize(
              blurPlate,
              width: (w / (4 + blurLevel * 2)).round().clamp(12, w),
              height: (h / (4 + blurLevel * 2)).round().clamp(12, h),
              interpolation: img.Interpolation.average,
            );
      background = img.copyResize(
        plate,
        width: w,
        height: h,
        interpolation: img.Interpolation.linear,
      );
    } else {
      background = img.Image(width: w, height: h);
      final a = (bgArgb >> 24) & 0xFF;
      final r = (bgArgb >> 16) & 0xFF;
      final g = (bgArgb >> 8) & 0xFF;
      final b = bgArgb & 0xFF;
      img.fill(background, color: img.ColorRgba8(r, g, b, a == 0 ? 255 : a));
    }

    final scale = (w / src.width < h / src.height)
        ? w / src.width
        : h / src.height;
    final nw = (src.width * scale).round().clamp(1, w * 2);
    final nh = (src.height * scale).round().clamp(1, h * 2);
    final subject = img.copyResize(
      src,
      width: nw,
      height: nh,
      interpolation: img.Interpolation.linear,
    );
    final dx = ((w - nw) / 2).round();
    final dy = ((h - nh) / 2).round();
    final composed = img.Image.from(background);
    img.compositeImage(composed, subject, dstX: dx, dstY: dy);
    return (
      composed: composed,
      background: background,
      subject: subject,
      dx: dx,
      dy: dy,
    );
  }

  static Future<img.Image> bakeOverlays({
    required img.Image base,
    String? frameAsset,
    required List<SlideOverlay> overlays,
  }) async {
    var result = base;

    if (frameAsset != null) {
      final data = await rootBundle.load(frameAsset);
      final frame = img.decodeImage(data.buffer.asUint8List());
      if (frame != null) {
        final resized = img.copyResize(
          frame,
          width: base.width,
          height: base.height,
        );
        img.compositeImage(result, resized);
      }
    }

    if (overlays.isEmpty) return result;

    // Ensure Google Fonts are registered before TextPainter bake.
    await TextOverlayPaint.ensureFontsLoaded(overlays);

    // Draw text/stickers via Flutter canvas → PNG → composite
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final size = ui.Size(base.width.toDouble(), base.height.toDouble());
    // Transparent layer
    final paint = ui.Paint()..color = const ui.Color(0x00000000);
    canvas.drawRect(ui.Offset.zero & size, paint);

    for (final o in overlays) {
      final cx = o.nx * size.width;
      final cy = o.ny * size.height;
      if (o.kind == OverlayKind.text && (o.text?.isNotEmpty ?? false)) {
        final fontSize = o.fontSize * o.scale;
        final textSize = TextOverlayPaint.layoutSize(
          o,
          fontSize: fontSize,
          maxWidth: size.width * 0.9,
        );
        // Background pill
        if (o.bgColorArgb != null && o.bgOpacity > 0.01) {
          final bg = TextOverlayPaint.withOpacityArgb(
            o.bgColorArgb!,
            o.bgOpacity,
          );
          final rect = RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(cx, cy),
              width: textSize.width + 20,
              height: textSize.height + 12,
            ),
            Radius.circular(o.bgCorner),
          );
          canvas.drawRRect(rect, Paint()..color = bg);
        }
        canvas.save();
        canvas.translate(cx, cy);
        canvas.rotate(o.rotation);
        TextOverlayPaint.paint(
          canvas,
          o,
          origin: Offset(-textSize.width / 2, -textSize.height / 2),
          fontSize: fontSize,
          maxWidth: size.width * 0.9,
        );
        canvas.restore();
      } else if (o.kind == OverlayKind.sticker &&
          (o.stickerEmoji?.isNotEmpty ?? false)) {
        final tp = TextPainter(
          text: TextSpan(
            text: o.stickerEmoji,
            style: TextStyle(fontSize: 56 * o.scale),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(cx - tp.width / 2, cy - tp.height / 2));
      } else if (o.kind == OverlayKind.sticker &&
          (o.stickerImagePath?.isNotEmpty ?? false)) {
        final path = o.stickerImagePath!;
        final bytes = o.stickerImageIsAsset
            ? (await rootBundle.load(path)).buffer.asUint8List()
            : await File(path).readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final sticker = (await codec.getNextFrame()).image;
        final side = math.min(size.width, size.height) * .28 * o.scale;
        canvas.save();
        canvas.translate(cx, cy);
        canvas.rotate(o.rotation);
        canvas.drawImageRect(
          sticker,
          Rect.fromLTWH(
            0,
            0,
            sticker.width.toDouble(),
            sticker.height.toDouble(),
          ),
          Rect.fromCenter(center: Offset.zero, width: side, height: side),
          Paint()..filterQuality = FilterQuality.medium,
        );
        canvas.restore();
        sticker.dispose();
        codec.dispose();
      }
    }

    final picture = recorder.endRecording();
    final uiImage = await picture.toImage(base.width, base.height);
    final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return result;
    final overlayImg = img.decodePng(byteData.buffer.asUint8List());
    if (overlayImg != null) {
      img.compositeImage(result, overlayImg);
    }
    return result;
  }

  static Future<img.Image> makeTitleCard({
    required TitleCard card,
    required int w,
    required int h,
  }) async {
    final bg = card.backgroundArgb;
    final canvas = img.Image(width: w, height: h);
    img.fill(
      canvas,
      color: img.ColorRgba8(
        (bg >> 16) & 0xFF,
        (bg >> 8) & 0xFF,
        bg & 0xFF,
        255,
      ),
    );

    final recorder = ui.PictureRecorder();
    final c = ui.Canvas(recorder);
    final size = ui.Size(w.toDouble(), h.toDouble());
    c.drawRect(
      ui.Offset.zero & size,
      ui.Paint()..color = ui.Color(bg | 0xFF000000),
    );

    final title = TextPainter(
      text: TextSpan(
        text: card.title,
        style: const TextStyle(
          color: Color(0xFFFFFFFF),
          fontSize: 42,
          fontWeight: FontWeight.w800,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width * 0.85);

    title.paint(
      c,
      Offset(
        (size.width - title.width) / 2,
        size.height * 0.42 - title.height / 2,
      ),
    );

    if (card.subtitle.isNotEmpty) {
      final sub = TextPainter(
        text: TextSpan(
          text: card.subtitle,
          style: const TextStyle(
            color: Color(0xCCFFFFFF),
            fontSize: 22,
            fontWeight: FontWeight.w500,
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width * 0.85);
      sub.paint(
        c,
        Offset(
          (size.width - sub.width) / 2,
          size.height * 0.42 + title.height / 2 + 12,
        ),
      );
    }

    final picture = recorder.endRecording();
    final uiImage = await picture.toImage(w, h);
    final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return canvas;
    final drawn = img.decodePng(Uint8List.view(byteData.buffer));
    return drawn ?? canvas;
  }
}
