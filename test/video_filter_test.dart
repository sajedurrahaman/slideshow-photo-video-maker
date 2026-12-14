import 'dart:ui' as ui;

import 'package:clip_craft_slideshow/app/models/video_grade.dart';
import 'package:clip_craft_slideshow/app/widgets/video_filter_sheet.dart';
import 'package:clip_craft_slideshow/app/widgets/video_grade_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> tapDone(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Done'));
  await tester.pumpAndSettle();
}

void main() {
  test('Smart tools use image statistics and reset together', () {
    final source = FrameStats.fromRgba([10, 20, 40, 255, 30, 40, 60, 255]);
    final reference = FrameStats.fromRgba([
      128,
      92,
      80,
      255,
      248,
      192,
      180,
      255,
    ]);
    expect(source.rgb, [20, 30, 50]);
    final grade = VideoGrade(source: source, reference: reference);
    final filters = <ColorFilter?>{};
    for (final item in VideoAdjustment.values.where((v) => v.smart)) {
      final next = grade.adjust(item, .7);
      expect(next.colorFilter, isNotNull);
      expect(filters.add(next.colorFilter), isTrue);
      expect(next.resetAdjustments().colorFilter, isNull);
      expect(next.adjust(item, 0).colorFilter, isNull);
    }
  });

  testWidgets('Tonal controls affect their intended luminance ranges', (
    tester,
  ) async {
    final key = GlobalKey();
    for (final item in [
      VideoAdjustment.shadows,
      VideoAdjustment.highlights,
      VideoAdjustment.blacks,
      VideoAdjustment.whites,
    ]) {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 80,
                height: 40,
                child: VideoGradePreview(
                  grade: const VideoGrade().adjust(item, 1),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: ColoredBox(color: Color(0xff242424))),
                      Expanded(child: ColoredBox(color: Color(0xffdddddd))),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final pixels = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return [
          for (final x in [10, 70]) data!.getUint8((80 * 20 + x) * 4),
        ];
      });
      final dark =
          item == VideoAdjustment.blacks || item == VideoAdjustment.shadows;
      expect(
        pixels![0],
        dark ? greaterThan(36) : closeTo(36, 1),
        reason: item.label,
      );
      expect(
        pixels[1],
        dark ? closeTo(221, 1) : greaterThan(221),
        reason: item.label,
      );
    }
  });

  test('All presets are distinct, preserve alpha and blend back to normal', () {
    final matrices = <String>{};
    for (final look in VideoLook.values) {
      final matrix = look.matrix;
      expect(matrix.length, 20);
      expect(matrix.every((v) => v.isFinite), isTrue);
      expect(matrix.skip(15), [0, 0, 0, 1, 0]);
      expect(matrices.add(matrix.join(',')), isTrue, reason: look.label);
      final grade = VideoGrade(look: look);
      expect(grade.withStrength(0).colorFilter, isNull);
      if (look != VideoLook.normal) {
        expect(grade.colorFilter, ColorFilter.matrix(matrix));
        expect(grade.withStrength(.5).colorFilter, isNot(grade.colorFilter));
      }
    }
  });

  test('Manual color adjustments are independent of preset strength', () {
    const grade = VideoGrade(look: VideoLook.sunnyDay, strength: .65);
    for (final key in [
      VideoAdjustment.brightness,
      VideoAdjustment.contrast,
      VideoAdjustment.saturation,
      VideoAdjustment.brilliance,
      VideoAdjustment.hsl,
      VideoAdjustment.temp,
      VideoAdjustment.hue,
      VideoAdjustment.fade,
    ]) {
      final changed = grade.adjust(key, .5);
      expect(changed.colorFilter, isNot(grade.colorFilter));
      expect(changed.withStrength(0).colorFilter, isNotNull);
      expect(changed.resetAdjustments().colorFilter, grade.colorFilter);
      expect(grade.value(key), 0);
    }
  });

  testWidgets(
    'Sharpen increases edge contrast and keeps flat areas unchanged',
    (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: const SizedBox(
                width: 80,
                height: 40,
                child: VideoSharpen(
                  amount: .75,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: ColoredBox(color: Color(0xff606060))),
                      Expanded(child: ColoredBox(color: Color(0xffa0a0a0))),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final values = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return [
          for (final x in [10, 39, 40, 70]) data!.getUint8((80 * 20 + x) * 4),
        ];
      });
      expect(values![0], closeTo(96, 3));
      expect(values[1], lessThan(94));
      expect(values[2], greaterThan(162));
      expect(values[3], closeTo(160, 3));
    },
  );

  testWidgets('Scroll through every look and adjust on a small phone', (
    tester,
  ) async {
    var grade = const VideoGrade();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 320,
            height: 184,
            child: StatefulBuilder(
              builder: (context, setState) => VideoFilterSheet(
                grade: grade,
                framePath: null,
                onChanged: (g) => setState(() => grade = g),
                onCancel: () {},
                onConfirm: () {},
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    for (final preset in VideoLook.values) {
      await tap(preset.label);
      expect(grade.look, preset);
    }
    await tester.tap(find.byType(Slider));
    await tester.pumpAndSettle();
    expect(grade.strength, closeTo(.5, .02));
    await tap('Adjust');
    await tap('Customize');
    for (final option in VideoAdjustment.values.where((v) => !v.smart)) {
      if ([
        VideoAdjustment.graphs,
        VideoAdjustment.hsl,
        VideoAdjustment.wheel,
      ].contains(option)) {
        await tap(option.label);
        if (option == VideoAdjustment.hsl) {
          await tester.tapAt(
            tester.getCenter(find.byType(Slider).last) + const Offset(34, 0),
          );
        } else {
          final pad = find.byWidgetPredicate(
            (w) => w is CustomPaint && w.size == const Size.square(152),
          );
          await tester.tapAt(tester.getCenter(pad) + const Offset(23, 27));
        }
        await tester.pumpAndSettle();
        await tapDone(tester);
        expect(grade.modified(option), isTrue);
        continue;
      }
      await tap(option.label);
      final slider = tester.getRect(find.byType(Slider));
      await tester.tapAt(slider.center + const Offset(50, 0));
      await tester.pumpAndSettle();
      expect(grade.value(option), greaterThan(0));
    }
    await tap('Reset');
    expect(grade.adjustments, isEmpty);
    expect(grade.look, VideoLook.vivid);
    await tap('Filters');
    expect(
      find.descendant(of: find.byType(GridView), matching: find.text('Vivid')),
      findsOneWidget,
    );
  });
}
