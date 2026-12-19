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

  test('selected frame overlays the video before stickers', () {
    final args = planVideoExportArguments(
      request: const VideoExportRequest(
        clips: [VideoExportClip(path: 'video.mp4', trimIn: 0, trimOut: 3)],
        aspectRatio: 1,
        grade: VideoGrade(),
        frameAsset: 'assets/frames/frame_01.png',
        stickers: [
          VideoExportSticker(
            path: 'sticker.png',
            isAsset: false,
            nx: 0.5,
            ny: 0.5,
            scale: 1,
          ),
        ],
      ),
      quality: ExportQuality.p480,
      clipHasAudio: const [false],
      outputPath: 'output.mp4',
      stickerFilePaths: const ['sticker.png'],
      frameFilePath: '/tmp/frame_01.png',
    );
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(args, contains('/tmp/frame_01.png'));
    expect(graph, contains('[v0][frame]overlay=0:0:format=auto[vframe]'));
    expect(graph, contains('[vframe][st0]overlay='));
  });

  test('each sticker is exported only for its own timeline range', () {
    final args = planVideoExportArguments(
      request: const VideoExportRequest(
        clips: [VideoExportClip(path: 'video.mp4', trimIn: 0, trimOut: 6)],
        aspectRatio: 1,
        grade: VideoGrade(),
        stickers: [
          VideoExportSticker(
            path: 'one.png',
            isAsset: false,
            nx: .5,
            ny: .5,
            scale: 1,
            startSec: 1,
            endSec: 3,
          ),
          VideoExportSticker(
            path: 'two.png',
            isAsset: false,
            nx: .5,
            ny: .5,
            scale: 1,
            startSec: 2,
            endSec: 5,
          ),
        ],
      ),
      quality: ExportQuality.p480,
      clipHasAudio: const [false],
      outputPath: 'output.mp4',
      stickerFilePaths: const ['one.png', 'two.png'],
    );
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(graph, contains(r'enable=gte(t\,1.000)*lt(t\,3.000)'));
    expect(graph, contains(r'enable=gte(t\,2.000)*lt(t\,5.000)'));
    expect(args.where((arg) => arg == '-loop'), hasLength(2));
  });

  test('sticker mirror and rotation are baked into export', () {
    final args = planVideoExportArguments(
      request: const VideoExportRequest(
        clips: [VideoExportClip(path: 'video.mp4', trimIn: 0, trimOut: 3)],
        aspectRatio: 1,
        grade: VideoGrade(),
        stickers: [
          VideoExportSticker(
            path: 'sticker.png',
            isAsset: false,
            nx: .5,
            ny: .5,
            scale: 1,
            mirrored: true,
            quarterTurns: 1,
          ),
        ],
      ),
      quality: ExportQuality.p480,
      clipHasAudio: const [false],
      outputPath: 'output.mp4',
      stickerFilePaths: const ['sticker.png'],
    );
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(graph, contains('format=rgba,hflip,transpose=clock[st0]'));
  });
}
