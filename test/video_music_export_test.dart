import 'package:clip_craft_slideshow/app/core/constants/app_constants.dart';
import 'package:clip_craft_slideshow/app/models/models.dart';
import 'package:clip_craft_slideshow/app/models/video_grade.dart';
import 'package:clip_craft_slideshow/app/services/video_export_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('video export mixes every committed music clip', () {
    const first = MusicTrack(
      path: 'first.mp3',
      title: 'First',
      timelineStartSec: 0,
      timelineEndSec: 3,
    );
    const second = MusicTrack(
      path: 'second.mp3',
      title: 'Second',
      timelineStartSec: 3,
      timelineEndSec: 6,
    );
    final args = planVideoExportArguments(
      request: const VideoExportRequest(
        clips: [VideoExportClip(path: 'video.mp4', trimIn: 0, trimOut: 6)],
        aspectRatio: 1,
        grade: VideoGrade(),
        musicClips: [first, second],
      ),
      quality: ExportQuality.p480,
      clipHasAudio: const [false],
      outputPath: 'output.mp4',
      musicFilePaths: const ['first.mp3', 'second.mp3'],
    );
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(graph, contains('[msc0]'));
    expect(graph, contains('[msc1]'));
    expect(graph, contains('amix=inputs=3'));
    expect(graph, contains('adelay=3000|3000'));
  });

  test('existing single music exports remain supported', () {
    const music = MusicTrack(path: 'one.mp3', title: 'One');
    final args = planVideoExportArguments(
      request: const VideoExportRequest(
        clips: [VideoExportClip(path: 'video.mp4', trimIn: 0, trimOut: 3)],
        aspectRatio: 1,
        grade: VideoGrade(),
        music: music,
      ),
      quality: ExportQuality.p480,
      clipHasAudio: const [false],
      outputPath: 'output.mp4',
      musicFilePath: 'one.mp3',
    );
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(graph, contains('amix=inputs=2'));
  });
}
