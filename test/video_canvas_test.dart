import 'package:clip_craft_slideshow/app/widgets/video_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Apply to all copies the fill while keeping individual sizes', () {
    final source = VideoCanvasSettings()
      ..opacity = 0.7
      ..imagePath = 'previous'
      ..selectColor(Colors.green);
    final target = VideoCanvasSettings()
      ..scale = 0.55
      ..blurLevel = 2
      ..copyFillFrom(source);
    expect(target.color, Colors.green);
    expect(target.opacity, 0.7);
    expect(target.imagePath, isNull);
    expect(target.blurLevel, isNull);
    expect(target.scale, 0.55);
  });

  test('Diamond exposes the center before the corners', () {
    final progress = ValueNotifier(0.0);
    final clipper = DiamondOutClipper(progress);
    const size = Size(200, 400);
    expect(clipper.getClip(size).contains(size.center(Offset.zero)), isTrue);
    progress.value = 0.35;
    final path = clipper.getClip(size);
    expect(path.contains(size.center(Offset.zero)), isFalse);
    for (final x in [5.0, 195.0]) {
      for (final y in [5.0, 395.0]) {
        expect(path.contains(Offset(x, y)), isTrue);
      }
    }
    progress.value = 1;
    expect(clipper.getClip(size).getBounds().isEmpty, isTrue);
    progress.dispose();
  });

  testWidgets('Pinch scales the clip and reveal inside the project canvas', (
    tester,
  ) async {
    final settings = VideoCanvasSettings();
    const clip = Key('clip');
    const fill = Key('fill');
    const effect = Key('effect');
    const reveal = Key('reveal');
    await tester.pumpWidget(
      MaterialApp(
        home: VideoCanvas(
          settings: settings,
          editing: true,
          background: const ColoredBox(key: fill, color: Colors.green),
          timelineEffect: const SizedBox.expand(key: effect),
          clipReveal: const SizedBox.expand(key: reveal),
          child: const SizedBox.expand(key: clip),
        ),
      ),
    );
    final a = await tester.startGesture(const Offset(200, 300));
    final b = await tester.startGesture(const Offset(600, 300));
    await a.moveTo(const Offset(250, 300));
    await b.moveTo(const Offset(550, 300));
    await a.moveTo(const Offset(300, 300));
    await b.moveTo(const Offset(500, 300));
    await a.up();
    await b.up();
    await tester.pump();
    expect(settings.scale, closeTo(0.5, 0.01));
    expect(tester.getTopLeft(find.byKey(clip)).dx, closeTo(200, 1));
    expect(
      tester.getTopLeft(find.byKey(reveal)),
      tester.getTopLeft(find.byKey(clip)),
    );
    expect(tester.getTopLeft(find.byKey(effect)), Offset.zero);
    expect(tester.getTopLeft(find.byKey(fill)), Offset.zero);
    await tester.tapAt(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 100));
    expect(settings.scale, 1);
  });
}
