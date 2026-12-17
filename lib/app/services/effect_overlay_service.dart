import 'dart:io';
import 'dart:math' as math;

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'remote_media_cache.dart';

/// Loads and prepares bundled overlay animations for preview and export.
class EffectOverlayService {
  EffectOverlayService._();

  /// Balanced: clearer than 12fps JPEG-720 stretch, lighter than 18fps PNG-1080.
  static const previewFps = 15;

  static final Map<String, Future<List<File>>> _frameJobs = {};
  static final Map<String, Future<String>> _assetCopies = {};

  static (int, int) cappedSize(int w, int h, {int maxSide = 320}) {
    final longest = math.max(w, h);
    if (longest <= maxSide) return (w, h);
    final scale = maxSide / longest;
    return (math.max(2, (w * scale).round()), math.max(2, (h * scale).round()));
  }

  /// Resolves a bundled asset path or an already-downloaded absolute file path.
  static Future<String> assetFilePath(String assetPath) {
    if (!assetPath.startsWith('assets/')) {
      final f = File(assetPath);
      if (f.existsSync() && f.lengthSync() > 0) return Future.value(f.path);
    }
    return _assetCopies.putIfAbsent(
      assetPath,
      () => _copyAssetToTemp(assetPath),
    );
  }

  static Future<String> _copyAssetToTemp(String assetPath) async {
    final tmp = await getTemporaryDirectory();
    final name = p.basename(assetPath);
    final file = File(p.join(tmp.path, 'clipcraft_fx_$name'));
    final data = await rootBundle.load(assetPath);
    await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return file.path;
  }

  static Future<List<File>> previewFrames({
    required OverlayEffect effect,
    required int width,
    required int height,
    int fps = previewFps,
  }) async {
    final key = '${effect.id}_${effect.assetPath}_${width}x${height}_$fps';
    try {
      return await _frameJobs.putIfAbsent(
        key,
        () => _extractFrames(effect, width, height, fps),
      );
    } catch (_) {
      _frameJobs.remove(key);
      rethrow;
    }
  }

  static Future<List<File>> _extractFrames(
    OverlayEffect effect,
    int width,
    int height,
    int fps,
  ) async {
    final tmp = await getTemporaryDirectory();
    // v10_webm (v11_glow for Snow, Fireflies, Atmosphere): Single-file WebM VP9 → RGBA PNGs.
    final version = effect.usesGlowScreenBlend ? 'v11_glow' : 'v10_webm';
    final frameVersion = switch (effect.id) {
      'cut_flare' => 'v13_tunnel',
      'cut_flash' => 'v16_laser',
      'cut_gold' => 'v15_gold_spiral',
      _ => version,
    };
    final tag = fps == previewFps ? frameVersion : '${frameVersion}_${fps}fps';
    final srcBase = p.basenameWithoutExtension(effect.assetPath);
    final outputDir = Directory(
      p.join(
        tmp.path,
        'clipcraft_effect_frames_${effect.id}_${srcBase}_${width}x${height}_$tag',
      ),
    );
    if (await outputDir.exists()) {
      final existing = await _listFrames(outputDir);
      if (existing.isNotEmpty) return existing;
      await outputDir.delete(recursive: true);
    }
    await outputDir.create(recursive: true);

    final source = await assetFilePath(effect.assetPath);
    final pattern = p.join(outputDir.path, 'effect_%05d.png');
    final baseVf =
        'fps=$fps,'
        'scale=$width:$height:force_original_aspect_ratio=increase:flags=lanczos,'
        'crop=$width:$height,setsar=1,format=rgba';

    // Prefer libvpx-vp9 decoder so VP9 alpha channel (yuva420p) is preserved.
    var session = await FFmpegKit.execute(
      '-y -c:v libvpx-vp9 -i "${_escape(source)}" '
      '-vf "$baseVf" -start_number 1 "${_escape(pattern)}"',
    );
    var returnCode = await session.getReturnCode();
    if (!ReturnCode.isSuccess(returnCode)) {
      // Native vp9 decoder (used when libvpx-vp9 isn't bundled) drops alpha,
      // leaving a solid black background — key black to transparent so the
      // underlying video clip remains visible under BlendMode.srcOver.
      // Soft-glow effects (Snow, Fireflies) use a wider key + blend to strip
      // dark outer halos completely.
      final keyArgs = effect.usesGlowScreenBlend ? '0.14:0.16' : '0.08:0.10';
      String fallback;
      String? mattePath =
          effect.alphaMatteAssetPath ?? effect.transitionMatteAsset;
      if (effect.remoteMatteUrl case final url?) {
        mattePath = (await RemoteMediaCache.ensureDownloaded(
          key: '${srcBase}_matte',
          url: url,
          ext: 'webm',
        )).path;
      }
      if (mattePath case final asset?) {
        // Native VP9 drops alpha. Restore the authored transition opacity.
        final matte = await assetFilePath(asset);
        fallback =
            '-i "${_escape(matte)}" -filter_complex '
            '"[1:v]format=gray[a];[0:v][a]alphamerge,$baseVf"';
      } else {
        fallback = '-vf "$baseVf,colorkey=0x000000:$keyArgs"';
      }
      session = await FFmpegKit.execute(
        '-y -i "${_escape(source)}" '
        '$fallback -start_number 1 "${_escape(pattern)}"',
      );
      returnCode = await session.getReturnCode();
    }
    if (!ReturnCode.isSuccess(returnCode)) {
      final logs = await session.getAllLogsAsString();
      throw Exception('Could not prepare effect preview frames: $logs');
    }

    final frames = await _listFrames(outputDir);
    if (frames.isEmpty) throw Exception('Effect video has no decodable frames');
    return frames;
  }

  static Future<List<File>> _listFrames(Directory dir) async {
    final frames = <File>[];
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final lower = entity.path.toLowerCase();
      if (lower.endsWith('.png') || lower.endsWith('.jpg')) {
        frames.add(entity);
      }
    }
    frames.sort((a, b) => a.path.compareTo(b.path));
    return frames;
  }

  static String _escape(String value) => value.replaceAll('"', r'\"');

  /// Composites [effect] onto [base] using the effect's blend mode.
  static img.Image compose(
    img.Image base,
    img.Image effect, {
    required OverlayBlendMode blend,
  }) {
    return switch (blend) {
      OverlayBlendMode.screen => screenBlend(base, effect),
      OverlayBlendMode.chromaGreen => chromaKeyBlend(base, effect),
    };
  }

  /// Black pixels leave the slideshow untouched; bright pixels reveal the FX.
  ///
  /// Uses a peak-channel gate (not pure RGB&lt;8) so H.264 chroma bleed and soft
  /// magenta glow in the FX "black" areas do not wash the whole export.
  static img.Image screenBlend(img.Image base, img.Image effect) {
    final overlay = effect.width == base.width && effect.height == base.height
        ? effect
        : img.copyResize(
            effect,
            width: base.width,
            height: base.height,
            interpolation: img.Interpolation.linear,
          );
    final result = base.clone();
    final hasAlpha = overlay.numChannels >= 4;
    for (var y = 0; y < base.height; y++) {
      for (var x = 0; x < base.width; x++) {
        final src = overlay.getPixel(x, y);
        final sr = src.r.toInt();
        final sg = src.g.toInt();
        final sb = src.b.toInt();
        if (hasAlpha) {
          final sa = src.a.toInt();
          if (sa < 4) continue;
          final a = sa / 255.0;
          final dst = base.getPixel(x, y);
          result.setPixelRgba(
            x,
            y,
            _mix(dst.r.toInt(), sr, a),
            _mix(dst.g.toInt(), sg, a),
            _mix(dst.b.toInt(), sb, a),
            255,
          );
          continue;
        }
        // Skip dark FX plate — keeps photo clean with no reddish haze.
        final peak = sr > sg ? (sr > sb ? sr : sb) : (sg > sb ? sg : sb);
        if (peak < 28) continue;
        final dst = base.getPixel(x, y);
        result.setPixelRgba(
          x,
          y,
          _screen(dst.r.toInt(), sr),
          _screen(dst.g.toInt(), sg),
          _screen(dst.b.toInt(), sb),
          255,
        );
      }
    }
    return result;
  }

  /// Green-screen FX: near-green pixels are transparent; others overlay.
  static img.Image chromaKeyBlend(
    img.Image base,
    img.Image effect, {
    int threshold = 70,
  }) {
    final overlay = effect.width == base.width && effect.height == base.height
        ? effect
        : img.copyResize(
            effect,
            width: base.width,
            height: base.height,
            interpolation: img.Interpolation.linear,
          );
    final result = base.clone();
    for (var y = 0; y < base.height; y++) {
      for (var x = 0; x < base.width; x++) {
        final src = overlay.getPixel(x, y);
        final r = src.r.toInt();
        final g = src.g.toInt();
        final b = src.b.toInt();
        // Strong green, low red/blue → treat as transparency.
        if (g > r + threshold && g > b + threshold && g > 80) {
          continue;
        }
        final dst = base.getPixel(x, y);
        // Soft mix so bright particles pop over the photo.
        final a = ((r + g + b) / (3 * 255)).clamp(0.35, 1.0);
        result.setPixelRgba(
          x,
          y,
          _mix(dst.r.toInt(), r, a),
          _mix(dst.g.toInt(), g, a),
          _mix(dst.b.toInt(), b, a),
          255,
        );
      }
    }
    return result;
  }

  static int _screen(int base, int effect) =>
      255 - (((255 - base) * (255 - effect)) ~/ 255);

  static int _mix(int base, int fx, double a) =>
      (base * (1 - a) + fx * a).round().clamp(0, 255);

  /// FFmpeg filter graph fragment that maps slideshow+effect → [screened].
  static String exportFilterComplex({
    required int overlayInputIndex,
    required int width,
    required int height,
    required double fps,
    required OverlayBlendMode blend,
    double clipStartSec = 0,
    double? clipEndSec,
    double timelineStartSec = 0,
    double? timelineEndSec,
  }) {
    final trim = StringBuffer();
    if (clipStartSec > 0.001 || clipEndSec != null) {
      trim.write('trim=');
      if (clipStartSec > 0.001) {
        trim.write('start=${clipStartSec.toStringAsFixed(3)}');
      }
      if (clipEndSec != null) {
        if (clipStartSec > 0.001) trim.write(':');
        trim.write('end=${clipEndSec.toStringAsFixed(3)}');
      }
      trim.write(',setpts=PTS-STARTPTS,');
    }
    final prep =
        '[$overlayInputIndex:v]${trim}fps=${fps.toStringAsFixed(3)},'
        'scale=$width:$height,setsar=1';
    final t0 = timelineStartSec.toStringAsFixed(3);
    final enable = timelineEndSec == null
        ? "enable='gte(t,$t0)'"
        : "enable='between(t,$t0,${timelineEndSec.toStringAsFixed(3)})'";
    // Crush dark FX plate before screen so export matches Dart [screenBlend]
    // (FFmpeg raw screen otherwise leaves a full-frame magenta/red haze).
    const crush =
        "geq=r='if(lt(max(max(r(X\\,Y)\\,g(X\\,Y))\\,b(X\\,Y))\\,28)\\,0\\,r(X\\,Y))':"
        "g='if(lt(max(max(r(X\\,Y)\\,g(X\\,Y))\\,b(X\\,Y))\\,28)\\,0\\,g(X\\,Y))':"
        "b='if(lt(max(max(r(X\\,Y)\\,g(X\\,Y))\\,b(X\\,Y))\\,28)\\,0\\,b(X\\,Y))'";
    return switch (blend) {
      OverlayBlendMode.screen =>
        '$prep,$crush[effect];[0:v][effect]blend=all_mode=screen:$enable[screened]',
      OverlayBlendMode.chromaGreen =>
        '$prep,'
            'chromakey=0x00FF00:0.35:0.12[effect];'
            '[0:v][effect]overlay=$enable:format=auto[screened]',
    };
  }

  /// Distance helper kept for tests / tuning.
  static double greenDistance(int r, int g, int b) =>
      math.max(0, g - math.max(r, b)).toDouble();
}
