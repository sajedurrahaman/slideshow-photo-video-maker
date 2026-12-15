import 'package:clip_craft_slideshow/app/core/constants/app_constants.dart';
import 'package:clip_craft_slideshow/app/screens/video_editor_screen.dart';
import 'package:clip_craft_slideshow/app/widgets/video_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _Player extends VideoPlayerPlatform {
  _Player(this.size);
  final Size size;
  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      size: size,
      duration: const Duration(seconds: 15),
    ),
  );
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand(key: Key('video'));
}

void main() {
  for (final source in [
    const Size(1080, 1920),
    const Size(1920, 1080),
    const Size(720, 720),
    const Size(1080, 1440),
  ]) {
    testWidgets('Ratio preview with $source', (tester) async {
      final old = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = _Player(source);
      addTearDown(() => VideoPlayerPlatform.instance = old);
      tester.view.physicalSize = const Size(1080, 2460);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(home: VideoEditorScreen(videoPaths: ['/test.mp4'])),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final canvas = find.byType(VideoCanvas);
      expect(canvas, findsOneWidget);
      final original = tester.getRect(canvas);
      expect(original.size.aspectRatio, closeTo(source.aspectRatio, 0.0001));
      expect(tester.getRect(find.byKey(const Key('video'))), original);
      if (source.aspectRatio >= 1) {
        expect(original.width, closeTo(360, 0.001));
      }
      Future<void> tapLabel(String label) async {
        await tester.ensureVisible(find.text(label).last);
        await tester.pump();
        await tester.tap(find.text(label).last);
        await tester.pump();
      }

      await tester.dragFrom(const Offset(295, 785), const Offset(-260, 0));
      await tester.pumpAndSettle();
      await tapLabel('Ratio');
      for (final preset in AspectPreset.values) {
        await tapLabel(preset.label);
        final rect = tester.getRect(canvas);
        final video = tester.getRect(find.byKey(const Key('video')));
        final parts = preset.label.split(':').map(int.parse).toList();
        expect(
          rect.width / rect.height,
          closeTo(parts.first / parts.last, 0.0001),
        );
        expect(video.width / video.height, closeTo(source.aspectRatio, 0.0001));
        expect((video.center - rect.center).distance, lessThan(0.001));
        expect(video.width, lessThanOrEqualTo(rect.width + 0.001));
        expect(video.height, lessThanOrEqualTo(rect.height + 0.001));
        expect(
          (video.width - rect.width).abs() < 0.001 ||
              (video.height - rect.height).abs() < 0.001,
          isTrue,
        );
      }
      await tester.tap(find.byIcon(Icons.check).first);
      await tester.pump();
      expect(tester.getSize(canvas).aspectRatio, closeTo(2, 0.0001));
      await tapLabel('Ratio');
      await tapLabel('1:1');
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pump();
      await tapLabel('Ratio');
      await tapLabel('Original');
      await tester.tap(find.byIcon(Icons.check).first);
      await tester.pump();
      expect(tester.getRect(canvas), original);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
