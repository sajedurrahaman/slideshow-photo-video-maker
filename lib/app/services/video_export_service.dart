import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/constants/app_constants.dart';
import '../models/models.dart';
import '../models/video_grade.dart';
import '../screens/video_resize_screen.dart';
import 'export_service.dart';

/// One timeline clip, already committed (trim, speed, canvas, crop).
class VideoExportClip {
  const VideoExportClip({
    required this.path,
    required this.trimIn,
    required this.trimOut,
    this.speed = 1,
    this.volume = 1,
    this.changePitch = false,
    this.crop,
    this.canvasColor = const Color(0xFF000000),
    this.canvasOpacity = 1,
    this.canvasScale = 1,
    this.blurSigma,
    this.backgroundImage,
  });

  final String path;
  final double trimIn;
  final double trimOut;
  final double speed;
  final double volume;
  final bool changePitch;
  final VideoClipCrop? crop;
  final Color canvasColor;
  final double canvasOpacity;
  final double canvasScale;

  /// CapCut blur fill. When set, the clip is letterboxed over a blurred copy.
  final double? blurSigma;

  /// Still image used as the canvas fill when [blurSigma] is null.
  final String? backgroundImage;

  double get timelineSec {
    final span = (trimOut - trimIn).clamp(0.05, 36000.0);
    final rate = speed.clamp(0.1, 100.0);
    return (span / rate).clamp(0.1, 36000.0);
  }
}

class VideoExportSticker {
  const VideoExportSticker({
    required this.path,
    required this.isAsset,
    required this.nx,
    required this.ny,
    required this.scale,
    this.startSec = 0,
    this.endSec = double.infinity,
    this.mirrored = false,
    this.quarterTurns = 0,
  });

  final String path;
  final bool isAsset;
  final double nx;
  final double ny;
  final double scale;
  final double startSec;
  final double endSec;
  final bool mirrored;
  final int quarterTurns;
}

/// Snapshot of the video-editor preview, exported like a slideshow.
class VideoExportRequest {
  const VideoExportRequest({
    required this.clips,
    required this.aspectRatio,
    required this.grade,
    this.music,
    this.musicClips = const [],
    this.stickers = const [],
    this.frameAsset,
  });

  final List<VideoExportClip> clips;
  final double aspectRatio;
  final VideoGrade grade;
  final MusicTrack? music;
  final List<MusicTrack> musicClips;

  List<MusicTrack> get allMusicClips =>
      musicClips.isNotEmpty ? musicClips : [?music];
  final List<VideoExportSticker> stickers;
  final String? frameAsset;

  double get durationSec {
    final sum = clips.fold<double>(0, (s, c) => s + c.timelineSec);
    return math.max(0.1, sum);
  }
}

/// Longest edge follows [quality]; both edges stay even for yuv420p.
(int, int) videoExportSize(double ratio, ExportQuality quality) {
  final long = switch (quality) {
    ExportQuality.p480 => 480,
    ExportQuality.p720 => 720,
    ExportQuality.p1080 => 1080,
  };
  final r = ratio <= 0.01 ? 9 / 16 : ratio;
  int w;
  int h;
  if ((r - 1).abs() < 0.001) {
    w = long;
    h = long;
  } else if (r > 1) {
    w = long;
    h = (long / r).round();
  } else {
    h = long;
    w = (long * r).round();
  }
  w = math.max(2, w & ~1);
  h = math.max(2, h & ~1);
  return (w, h);
}

/// FFmpeg `atempo` accepts 0.5–2.0, so speeds outside that range are chained.
String videoExportAtempo(double speed) {
  final filters = <String>[];
  var remain = speed.clamp(0.1, 100.0);
  while (remain < 0.5 - 1e-4) {
    filters.add('atempo=0.5');
    remain /= 0.5;
  }
  while (remain > 2.0 + 1e-4) {
    filters.add('atempo=2.0');
    remain /= 2.0;
  }
  filters.add('atempo=${remain.toStringAsFixed(4)}');
  return filters.join(',');
}

/// Color-grade filter matching [VideoGrade.colorMatrix], or null when unchanged.
String? videoGradeFfmpegFilter(VideoGrade grade) {
  if (grade.colorFilter == null) return null;
  final m = grade.colorMatrix;
  if (m.length < 20) return null;
  String n(double v) => v.toStringAsFixed(5);
  final mixer =
      'colorchannelmixer='
      'rr=${n(m[0])}:rg=${n(m[1])}:rb=${n(m[2])}:ra=${n(m[3])}:'
      'gr=${n(m[5])}:gg=${n(m[6])}:gb=${n(m[7])}:ga=${n(m[8])}:'
      'br=${n(m[10])}:bg=${n(m[11])}:bb=${n(m[12])}:ba=${n(m[13])}';
  final or = m[4];
  final og = m[9];
  final ob = m[14];
  if (or.abs() < 0.5 && og.abs() < 0.5 && ob.abs() < 0.5) return mixer;
  return "$mixer,"
      "lutrgb="
      "r='clip(val+${or.round()}\\,0\\,255)':"
      "g='clip(val+${og.round()}\\,0\\,255)':"
      "b='clip(val+${ob.round()}\\,0\\,255)'";
}

List<String> planVideoExportArguments({
  required VideoExportRequest request,
  required ExportQuality quality,
  required List<bool> clipHasAudio,
  required String outputPath,
  String? musicFilePath,
  List<String> musicFilePaths = const [],
  List<String> stickerFilePaths = const [],
  String? frameFilePath,
}) {
  if (request.clips.isEmpty) {
    throw StateError('No clips to export');
  }
  if (clipHasAudio.length != request.clips.length) {
    throw StateError('Audio flags must match clips');
  }
  final (w, h) = videoExportSize(request.aspectRatio, quality);
  final grade = videoGradeFfmpegFilter(request.grade);
  final args = <String>['-y'];
  final filters = <String>[];

  for (final clip in request.clips) {
    args.addAll(['-i', clip.path]);
  }

  final bgInput = <int, int>{};
  for (var i = 0; i < request.clips.length; i++) {
    final clip = request.clips[i];
    final image = clip.backgroundImage;
    final blur = clip.blurSigma;
    if (blur == null && image != null && image.isNotEmpty) {
      bgInput[i] = args.where((a) => a == '-i').length;
      args.addAll([
        '-loop',
        '1',
        '-framerate',
        '30',
        '-t',
        clip.timelineSec.toStringAsFixed(3),
        '-i',
        image,
      ]);
    }
  }

  final stickerInputs = <int>[];
  final stickerCount = math.min(
    request.stickers.length,
    stickerFilePaths.length,
  );
  for (var i = 0; i < stickerCount; i++) {
    stickerInputs.add(args.where((a) => a == '-i').length);
    args.addAll(['-loop', '1', '-framerate', '30', '-i', stickerFilePaths[i]]);
  }

  final paths = musicFilePaths.isNotEmpty ? musicFilePaths : [?musicFilePath];
  final musicInputs = <int>[];
  for (final path in paths) {
    musicInputs.add(args.where((a) => a == '-i').length);
    args.addAll(['-stream_loop', '-1', '-i', path]);
  }

  final framePath = frameFilePath ?? request.frameAsset;
  final frameInput = framePath == null
      ? null
      : args.where((a) => a == '-i').length;
  if (framePath != null) args.addAll(['-loop', '1', '-i', framePath]);

  for (var i = 0; i < request.clips.length; i++) {
    final clip = request.clips[i];
    final speed = clip.speed.clamp(0.1, 100.0);
    final visible = clip.timelineSec;
    final videoFilters = <String>[
      'trim=start=${clip.trimIn.toStringAsFixed(3)}:end=${clip.trimOut.toStringAsFixed(3)}',
      'setpts=PTS-STARTPTS',
      if ((speed - 1).abs() > 0.001) 'setpts=PTS/${speed.toStringAsFixed(4)}',
      'fps=30',
      ..._cropFilters(clip.crop),
      if (grade != null) grade,
      _containScale(w, h, clip.canvasScale),
      "scale=w='trunc(iw/2)*2':h='trunc(ih/2)*2'",
      _centerCrop(w, h),
    ];

    final blur = clip.blurSigma;
    final bg = bgInput[i];
    if (blur != null && blur > 0.05) {
      filters.add(
        '[${i}:v]trim=start=${clip.trimIn.toStringAsFixed(3)}:end=${clip.trimOut.toStringAsFixed(3)},'
        'setpts=PTS-STARTPTS,'
        '${(speed - 1).abs() > 0.001 ? 'setpts=PTS/${speed.toStringAsFixed(4)},' : ''}'
        'fps=30,'
        'scale=$w:$h:force_original_aspect_ratio=increase,'
        'crop=$w:$h,'
        'gblur=sigma=${blur.toStringAsFixed(2)}[bg$i]',
      );
      filters.add('[${i}:v]${videoFilters.join(',')}[fg$i]');
      filters.add(
        '[bg$i][fg$i]overlay=x=(main_w-overlay_w)/2:y=(main_h-overlay_h)/2,setsar=1[v$i]',
      );
    } else if (bg != null) {
      filters.add(
        '[$bg:v]scale=$w:$h:force_original_aspect_ratio=increase,crop=$w:$h[bg$i]',
      );
      filters.add('[${i}:v]${videoFilters.join(',')}[fg$i]');
      filters.add(
        '[bg$i][fg$i]overlay=x=(main_w-overlay_w)/2:y=(main_h-overlay_h)/2,setsar=1[v$i]',
      );
    } else {
      final hex = _padColor(clip.canvasColor, clip.canvasOpacity);
      videoFilters.add('pad=$w:$h:(ow-iw)/2:(oh-ih)/2:color=$hex');
      videoFilters.add('setsar=1');
      filters.add('[${i}:v]${videoFilters.join(',')}[v$i]');
    }

    if (clipHasAudio[i]) {
      final audio = <String>[
        'atrim=start=${clip.trimIn.toStringAsFixed(3)}:end=${clip.trimOut.toStringAsFixed(3)}',
        'asetpts=PTS-STARTPTS',
        if (clip.changePitch && (speed - 1).abs() > 0.001)
          'asetrate=${(44100 * speed).round()},aresample=44100'
        else if ((speed - 1).abs() > 0.001)
          videoExportAtempo(speed),
        'atrim=0:${visible.toStringAsFixed(3)}',
        'asetpts=PTS-STARTPTS',
        if ((clip.volume - 1).abs() > 0.01)
          'volume=${clip.volume.clamp(0.0, 1.0).toStringAsFixed(3)}',
        'aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo',
      ];
      filters.add('[${i}:a]${audio.join(',')}[a$i]');
    } else {
      filters.add(
        'anullsrc=sample_rate=44100:channel_layout=stereo,'
        'atrim=0:${visible.toStringAsFixed(3)},asetpts=PTS-STARTPTS,'
        'aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo[a$i]',
      );
    }
  }

  var videoLabel = 'v0';
  var audioLabel = 'a0';
  if (request.clips.length > 1) {
    final pairs = [for (var i = 0; i < request.clips.length; i++) '[v$i][a$i]']
        .join();
    filters.add(
      '$pairs'
      'concat=n=${request.clips.length}:v=1:a=1[vcat][acat]',
    );
    videoLabel = 'vcat';
    audioLabel = 'acat';
  }

  var outVideo = videoLabel;
  if (frameInput != null) {
    filters.add('[$frameInput:v]scale=$w:$h,format=rgba[frame]');
    filters.add('[$outVideo][frame]overlay=0:0:format=auto[vframe]');
    outVideo = 'vframe';
  }
  final sideBase = math.min(w, h);
  for (var i = 0; i < stickerInputs.length; i++) {
    final sticker = request.stickers[i];
    final side = math.max(
      2,
      (sideBase * 0.28 * sticker.scale.clamp(0.2, 4.0)).round() & ~1,
    );
    final next = 'ov$i';
    final x = (sticker.nx * w - side / 2).round();
    final y = (sticker.ny * h - side / 2).round();
    final flip = sticker.mirrored ? ',hflip' : '';
    final rotation = List.filled(
      sticker.quarterTurns % 4,
      ',transpose=clock',
    ).join();
    filters.add(
      '[${stickerInputs[i]}:v]scale=$side:$side:force_original_aspect_ratio=decrease,format=rgba$flip$rotation[st$i]',
    );
    final start = sticker.startSec.clamp(0.0, request.durationSec);
    final end = sticker.endSec.clamp(start, request.durationSec);
    final enable =
        "gte(t\\,${start.toStringAsFixed(3)})*lt(t\\,${end.toStringAsFixed(3)})";
    filters.add(
      '[$outVideo][st$i]overlay=x=$x:y=$y:format=auto:enable=$enable[$next]',
    );
    outVideo = next;
  }
  if (outVideo != 'vout') {
    filters.add('[$outVideo]format=yuv420p[vout]');
  }

  var outAudio = audioLabel;
  if (musicInputs.isNotEmpty && request.allMusicClips.isNotEmpty) {
    final count = math.min(musicInputs.length, request.allMusicClips.length);
    final mixInputs = StringBuffer('[$audioLabel]');
    for (var i = 0; i < count; i++) {
      filters.add(
        '[${musicInputs[i]}:a]${_musicAudioFilter(request.allMusicClips[i], request.durationSec)}[msc$i]',
      );
      mixInputs.write('[msc$i]');
    }
    filters.add(
      '${mixInputs}amix=inputs=${count + 1}:duration=first:dropout_transition=0:normalize=0[aout]',
    );
    outAudio = 'aout';
  } else if (outAudio != 'aout') {
    filters.add('[$outAudio]anull[aout]');
    outAudio = 'aout';
  }

  args.addAll([
    '-filter_complex',
    filters.join(';'),
    '-map',
    '[vout]',
    '-map',
    '[$outAudio]',
    '-c:v',
    'libx264',
    '-preset',
    'ultrafast',
    '-pix_fmt',
    'yuv420p',
    '-r',
    '30',
    '-c:a',
    'aac',
    '-b:a',
    '192k',
    '-t',
    request.durationSec.toStringAsFixed(3),
    outputPath,
  ]);
  return args;
}

class VideoExportService {
  static int? _sessionId;
  static bool _cancel = false;

  static void cancel() {
    _cancel = true;
    final id = _sessionId;
    if (id != null) unawaited(FFmpegKit.cancel(id));
  }

  /// Encodes the editor timeline into Studio + the device gallery.
  /// Returns null when [cancel] stopped the encode.
  static Future<File?> export(
    VideoExportRequest request,
    ExportQuality quality, {
    void Function(double progress)? onProgress,
  }) async {
    _cancel = false;
    _sessionId = null;
    if (request.clips.isEmpty) {
      throw Exception('No video to export');
    }

    onProgress?.call(0.02);
    final hasAudio = <bool>[];
    for (final clip in request.clips) {
      if (_cancel) return null;
      hasAudio.add(await _hasAudio(clip.path));
    }

    final musicPaths = <String>[];
    for (final music in request.allMusicClips) {
      musicPaths.add(
        music.isAsset ? await _copyAssetToTemp(music.path) : music.path,
      );
    }

    final stickerPaths = <String>[];
    final stickers = <VideoExportSticker>[];
    for (final sticker in request.stickers) {
      try {
        final path = sticker.isAsset
            ? await _copyAssetToTemp(sticker.path)
            : sticker.path;
        if (await File(path).exists()) {
          stickerPaths.add(path);
          stickers.add(sticker);
        }
      } catch (_) {}
    }

    final framePath = request.frameAsset == null
        ? null
        : await _copyAssetToTemp(request.frameAsset!);

    final docs = await getApplicationDocumentsDirectory();
    final creations = Directory(
      p.join(docs.path, AppConstants.creationsFolder),
    );
    if (!await creations.exists()) {
      await creations.create(recursive: true);
    }
    final stamp = DateFormat('dd_MM_yyyy_HH_mm_ss').format(DateTime.now());
    final output = File(p.join(creations.path, 'video_$stamp.mp4'));
    if (await output.exists()) await output.delete();

    final args = planVideoExportArguments(
      request: VideoExportRequest(
        clips: request.clips,
        aspectRatio: request.aspectRatio,
        grade: request.grade,
        musicClips: request.allMusicClips,
        stickers: stickers,
        frameAsset: request.frameAsset,
      ),
      quality: quality,
      clipHasAudio: hasAudio,
      outputPath: output.path,
      musicFilePaths: musicPaths,
      stickerFilePaths: stickerPaths,
      frameFilePath: framePath,
    );

    if (_cancel) return null;
    final done = Completer<ReturnCode?>();
    final durationMs = math.max(100, (request.durationSec * 1000).round());
    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (s) async {
        final code = await s.getReturnCode();
        if (!done.isCompleted) done.complete(code);
      },
      null,
      (stats) {
        final p = 0.05 + 0.94 * (stats.getTime() / durationMs);
        onProgress?.call(p.clamp(0.05, 0.99));
      },
    );
    _sessionId = session.getSessionId();
    if (_cancel && _sessionId != null) {
      await FFmpegKit.cancel(_sessionId);
    }

    final code = await done.future;
    _sessionId = null;
    if (_cancel || ReturnCode.isCancel(code)) return null;
    if (!ReturnCode.isSuccess(code) || !await output.exists()) {
      final logs = await session.getAllLogsAsString();
      debugPrint('Video export failed: $logs');
      throw Exception('Could not export this video');
    }

    try {
      await Gal.putVideo(output.path, album: AppConstants.appName);
    } catch (_) {}
    unawaited(ExportService.ensureCreationThumbnail(output));
    onProgress?.call(1);
    return output;
  }

  static Future<bool> _hasAudio(String path) async {
    try {
      final session = await FFprobeKit.getMediaInformation(path);
      final streams = session.getMediaInformation()?.getStreams() ?? [];
      return streams.any((s) => s.getType() == 'audio');
    } catch (_) {
      return false;
    }
  }

  static Future<String> _copyAssetToTemp(String assetPath) async {
    final data = await rootBundle.load(assetPath);
    final tmp = await getTemporaryDirectory();
    final file = File(p.join(tmp.path, p.basename(assetPath)));
    await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return file.path;
  }
}

String _containScale(int canvasW, int canvasH, double scale) {
  final s = scale.clamp(0.1, 4.0);
  final boxW = math.max(2, (canvasW * s).round() & ~1);
  final boxH = math.max(2, (canvasH * s).round() & ~1);
  return 'scale=$boxW:$boxH:force_original_aspect_ratio=decrease';
}

String _centerCrop(int w, int h) {
  return "crop="
      "w='min(iw\\,$w)':"
      "h='min(ih\\,$h)':"
      "x='(iw-min(iw\\,$w))/2':"
      "y='(ih-min(ih\\,$h))/2'";
}

List<String> _cropFilters(VideoClipCrop? crop) {
  if (crop == null || crop.isIdentity) return const [];
  final filters = <String>[];
  final cw = crop.width.clamp(0.05, 1.0);
  final ch = crop.height.clamp(0.05, 1.0);
  final x = crop.left.clamp(0.0, 1 - cw);
  final y = crop.top.clamp(0.0, 1 - ch);
  final cropped =
      (crop.left.abs() > 0.001) ||
      (crop.top.abs() > 0.001) ||
      (crop.width - 1).abs() > 0.001 ||
      (crop.height - 1).abs() > 0.001;
  if (cropped) {
    filters.add(
      "crop=w='iw*${cw.toStringAsFixed(4)}':h='ih*${ch.toStringAsFixed(4)}':"
      "x='iw*${x.toStringAsFixed(4)}':y='ih*${y.toStringAsFixed(4)}'",
    );
  }
  if (crop.degrees.abs() >= 0.5) {
    final rad = crop.degrees * math.pi / 180;
    final a = rad.toStringAsFixed(6);
    filters.add('rotate=$a:ow=iw:oh=ih:c=black');
  }
  return filters;
}

String _padColor(Color color, double opacity) {
  final a = opacity.clamp(0.0, 1.0);
  int ch(double channel) => (channel * a * 255).round().clamp(0, 255);
  final r = ch(color.r).toRadixString(16).padLeft(2, '0');
  final g = ch(color.g).toRadixString(16).padLeft(2, '0');
  final b = ch(color.b).toRadixString(16).padLeft(2, '0');
  return '0x$r$g$b';
}

String _musicAudioFilter(MusicTrack music, double videoDur) {
  final musicStart = music.timelineStartSec.clamp(0.0, videoDur);
  final musicEnd = (music.timelineEndSec ?? videoDur).clamp(
    musicStart + 0.1,
    videoDur,
  );
  final musicSeg = (musicEnd - musicStart).clamp(0.1, videoDur);
  final clipStart = music.clipStartSec.clamp(0.0, 36000.0);
  final sourceDur = music.duration?.inMilliseconds != null
      ? music.duration!.inMilliseconds / 1000.0
      : (clipStart + musicSeg + 1);
  final clipEnd = (music.clipEndSec ?? sourceDur).clamp(
    clipStart + 0.1,
    math.max(clipStart + 0.1, sourceDur),
  );
  final filters = <String>[
    'atrim=${clipStart.toStringAsFixed(3)}:${clipEnd.toStringAsFixed(3)}',
    'asetpts=PTS-STARTPTS',
    'aloop=loop=-1:size=2e+09',
    'atrim=0:${musicSeg.toStringAsFixed(3)}',
    'asetpts=PTS-STARTPTS',
  ];
  if (music.fadeIn) filters.add('afade=t=in:st=0:d=1.5');
  if (music.fadeOut) {
    final fadeStart = math.max(0.0, musicSeg - 1.5);
    filters.add('afade=t=out:st=${fadeStart.toStringAsFixed(3)}:d=1.5');
  }
  final delayMs = (musicStart * 1000).round();
  if (delayMs > 0) filters.add('adelay=$delayMs|$delayMs:all=1');
  if (music.volume < 100) {
    filters.add('volume=${(music.volume / 100.0).toStringAsFixed(2)}');
  }
  filters.add(
    'aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo',
  );
  return filters.join(',');
}
