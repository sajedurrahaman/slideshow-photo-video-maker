import 'package:clip_craft_slideshow/app/models/video_grade.dart';
import 'package:clip_craft_slideshow/app/widgets/video_filter_sheet.dart';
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
  testWidgets('Filter preview, apply and cancel in the editor', (tester) async {
    const source = Size(1080, 1920);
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
    Future<void> tapLabel(String label) async {
      await tester.ensureVisible(find.text(label).last);
      await tester.pump();
      await tester.tap(find.text(label).last);
      await tester.pump();
    }

    await tester.dragFrom(const Offset(295, 785), const Offset(-260, 0));
    await tester.pumpAndSettle();

    final initialSize = tester.getSize(canvas);
    await tapLabel('Filter');
    expect(tester.getSize(canvas), initialSize);
    await tapLabel('B&W');
    Future<void> checkNavigationBar(double height) async {
      final padding = FakeViewPadding(bottom: height);
      tester.view.viewPadding = padding;
      tester.view.padding = padding;
      await tester.pumpAndSettle();
      final safeBottom =
          (tester.view.physicalSize.height - height) / tester.view.devicePixelRatio;
      for (final finder in [
        find.byTooltip('Bookmark filter'),
        find.byType(Slider),
        find.text('100%'),
      ]) {
        expect(tester.getRect(finder).bottom, lessThanOrEqualTo(safeBottom + .01));
      }
    }

    await checkNavigationBar(48);
    await checkNavigationBar(144);
    await tester.tap(find.byTooltip('Expand'));
    await tester.pumpAndSettle();
    await checkNavigationBar(48);
    await checkNavigationBar(0);
    expect(tester.getSize(canvas).height, lessThan(initialSize.height));
    await tester.tap(find.byTooltip('Search filters'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'green lake');
    await tester.pumpAndSettle();
    expect(find.text('Green Lake'), findsOneWidget);
    await tester.longPress(find.text('Green Lake'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close search'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Bookmarks'));
    await tester.pumpAndSettle();
    expect(find.text('Green Lake'), findsOneWidget);
    expect(find.text('Normal'), findsNothing);
    await tapLabel('Featured');
    await tapLabel('Sepia');
    final playerFilter = find.ancestor(
      of: find.byKey(const Key('video')),
      matching: find.byType(ColorFiltered),
    );
    expect(
      tester.widget<ColorFiltered>(playerFilter).colorFilter,
      const VideoGrade(look: VideoLook.sepia).colorFilter,
    );
    await tester.tap(find.byTooltip('Apply'));
    await tester.pumpAndSettle();
    expect(find.byType(VideoFilterSheet), findsNothing);
    expect(playerFilter, findsOneWidget);
    await tapLabel('Filter');
    await tapLabel('Normal');
    expect(playerFilter, findsNothing);
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ColorFiltered>(playerFilter).colorFilter,
      const VideoGrade(look: VideoLook.sepia).colorFilter,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
