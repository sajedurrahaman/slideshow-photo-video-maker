import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/constants/app_constants.dart';
import 'slideshow_project.dart';

class ExportService {
  /// Full export → creations folder + gallery.
  static Future<File> export(SlideshowProject project) async {
    if (project.generatedFrames.isEmpty) {
      await project.generatePreviewFrames();
    }
    if (project.generatedFrames.isEmpty) {
      throw Exception('No frames to export');
    }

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

    final framesDir = project.generatedFrames.first.parent.path;
    final fps = project.exportFps;

    String? musicPath;
    final music = project.mergedMusicForExport;
    if (music != null) {
      if (music.isAsset) {
        musicPath = await _copyAssetToTemp(music.path);
      } else {
        musicPath = music.path;
      }
    }

    // Particle FX is already baked into slideshow JPGs by
    // [SlideshowProject.generatePreviewFrames] (same screenBlend as preview).
    // Do not screen the raw effect MP4 again in FFmpeg — that caused a
    // full-frame reddish haze on export.

    final videoDur = project.estimatedDurationSec;
    final musicStart = (music?.timelineStartSec ?? 0).clamp(0.0, videoDur);
    final musicEnd =
        (music?.timelineEndSec ?? videoDur).clamp(musicStart + 0.1, videoDur);
    final musicSeg = (musicEnd - musicStart).clamp(0.1, videoDur);

    final clipStart = (music?.clipStartSec ?? 0).clamp(0.0, 36000.0);
    final sourceDur =
        music?.duration?.inMilliseconds != null
            ? music!.duration!.inMilliseconds / 1000.0
            : (clipStart + musicSeg + 1);
    final clipEnd = (music?.clipEndSec ?? sourceDur)
        .clamp(clipStart + 0.1, math.max(clipStart + 0.1, sourceDur));

    final audioFilters = <String>[
      'atrim=${clipStart.toStringAsFixed(3)}:${clipEnd.toStringAsFixed(3)}',
      'asetpts=PTS-STARTPTS',
      'aloop=loop=-1:size=2e+09',
      'atrim=0:${musicSeg.toStringAsFixed(3)}',
      'asetpts=PTS-STARTPTS',
    ];
    if (music?.fadeIn == true) {
      audioFilters.add('afade=t=in:st=0:d=1.5');
    }
    if (music?.fadeOut == true) {
      final fadeStart = math.max(0.0, musicSeg - 1.5);
      audioFilters.add(
        'afade=t=out:st=${fadeStart.toStringAsFixed(3)}:d=1.5',
      );
    }
    final delayMs = (musicStart * 1000).round();
    if (delayMs > 0) {
      audioFilters.add('adelay=$delayMs|$delayMs:all=1');
    }
    if (music != null && music.volume < 100) {
      audioFilters.add(
        'volume=${(music.volume / 100.0).toStringAsFixed(2)}',
      );
    }
    final audioFilter = audioFilters.join(',');

    final cmd = StringBuffer()
      ..write('-y -framerate ${fps.toStringAsFixed(3)} ')
      ..write('-i $framesDir/img%05d.jpg ');

    int? musicInputIndex;
    if (musicPath != null) {
      musicInputIndex = 1;
      cmd.write('-stream_loop -1 -i "$musicPath" ');
    }

    cmd.write('-map 0:v:0 ');
    if (musicInputIndex != null) {
      cmd.write('-map $musicInputIndex:a:0 ');
    }

    cmd.write('-c:v libx264 -pix_fmt yuv420p -r 30 ');
    if (musicInputIndex != null) {
      cmd.write('-af "$audioFilter" -c:a aac -shortest ');
    }
    cmd.write(
      '-preset ultrafast -t ${videoDur.toStringAsFixed(2)} ',
    );
    cmd.write('"${output.path}"');

    final session = await FFmpegKit.execute(cmd.toString());
    final returnCode = await session.getReturnCode();
    if (!ReturnCode.isSuccess(returnCode)) {
      final logs = await session.getAllLogsAsString();
      throw Exception('FFmpeg export failed: $logs');
    }

    // Save to device gallery as well
    try {
      await Gal.putVideo(output.path, album: AppConstants.appName);
    } catch (_) {
      // Gallery save is best-effort; local My Creation still keeps the file.
    }

    // Studio grid thumbnail (first frame).
    unawaited(ensureCreationThumbnail(output));

    return output;
  }

  /// JPG beside the mp4: `video_….mp4` → `video_….jpg`
  static File thumbnailFileFor(File video) {
    final dir = video.parent.path;
    final base = p.basenameWithoutExtension(video.path);
    return File(p.join(dir, '$base.jpg'));
  }

  /// Creates a cached first-frame thumb if missing. Returns the thumb file.
  static Future<File?> ensureCreationThumbnail(File video) async {
    final thumb = thumbnailFileFor(video);
    if (await thumb.exists() && await thumb.length() > 0) return thumb;
    if (!await video.exists()) return null;
    try {
      final session = await FFmpegKit.execute(
        '-y -ss 0.05 -i "${video.path}" -frames:v 1 -q:v 3 "${thumb.path}"',
      );
      final code = await session.getReturnCode();
      if (ReturnCode.isSuccess(code) && await thumb.exists()) return thumb;
    } catch (_) {}
    return null;
  }

  static Future<List<File>> listCreations() async {
    final docs = await getApplicationDocumentsDirectory();
    final creations = Directory(
      p.join(docs.path, AppConstants.creationsFolder),
    );
    if (!await creations.exists()) return [];

    final files = <File>[];
    await for (final entity in creations.list()) {
      if (entity is File && entity.path.toLowerCase().endsWith('.mp4')) {
        files.add(entity);
      }
    }
    if (files.isEmpty) return files;

    final dated = await Future.wait(
      files.map((f) async => MapEntry(f, await f.lastModified())),
    );
    dated.sort((a, b) => b.value.compareTo(a.value));
    return dated.map((e) => e.key).toList();
  }

  static Future<String> _copyAssetToTemp(String assetPath) async {
    final data = await rootBundle.load(assetPath);
    final bytes = data.buffer.asUint8List();
    final tmp = await getTemporaryDirectory();
    final file = File(p.join(tmp.path, p.basename(assetPath)));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }
}
