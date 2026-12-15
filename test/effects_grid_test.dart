import 'package:clip_craft_slideshow/app/models/models.dart';
import 'package:clip_craft_slideshow/app/services/effects_catalog_api.dart';
import 'package:clip_craft_slideshow/app/widgets/editor_media_sheets.dart';
import 'package:clip_craft_slideshow/app/widgets/effects_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget panel(Widget child) => MaterialApp(
  home: Scaffold(body: SizedBox(width: 320, height: 184, child: child)),
);

void main() {
  testWidgets(
    'Video effects scroll vertically in rows of four under a fixed header',
    (tester) async {
      final loaded = EffectsCatalogApi.loaded;
      final remote = EffectsCatalogApi.remote;
      addTearDown(() {
        EffectsCatalogApi.loaded = loaded;
        EffectsCatalogApi.remote = remote;
      });
      EffectsCatalogApi.loaded = true;
      EffectsCatalogApi.remote = [
        for (var i = 1; i <= 10; i++)
          OverlayEffect(
            id: 'extra$i',
            name: 'Extra $i',
            assetPath: '',
            thumbPath: '',
            isRemote: true,
          ),
      ];
      final selections = <String?>[];
      await tester.pumpWidget(
        panel(
          EditorEffectsPickerSheet(
            height: 184,
            selectedId: 'effect_02',
            onClose: () {},
            onConfirm: () {},
            onSelect: (effect) => selections.add(effect?.id),
          ),
        ),
      );
      await tester.pump();
      final header = tester.getCenter(find.text('Effects'));
      final first = tester.getTopLeft(find.text('None'));
      for (final name in ['Sakura', 'Petals', 'Glitter Hearts']) {
        final tile = tester.getTopLeft(find.text(name));
        expect(tile.dy, first.dy);
        expect(tile.dx, greaterThan(first.dx));
      }
      expect(
        tester.getTopLeft(find.text('Butterflies')).dy,
        greaterThan(first.dy),
      );
      await tester.tap(find.text('Sakura'));
      await tester.tap(find.text('None'));
      expect(selections, ['effect_01', null]);

      await tester.drag(find.byType(GridView), const Offset(0, -280));
      await tester.pumpAndSettle();
      expect(find.text('Extra 10').hitTestable(), findsOneWidget);
      expect(tester.getCenter(find.text('Effects')), header);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Slideshow starts with four previews and blocks taps during download',
    (tester) async {
      final selections = <String>[];
      await tester.pumpWidget(
        panel(
          EffectsGrid(
            effects: OverlayEffect.localFallback,
            selectedId: 'effect_01',
            downloadingId: 'effect_02',
            onSelect: (effect) => selections.add(effect.id),
            preview: (effect) => const Icon(Icons.movie),
          ),
        ),
      );
      expect(find.byIcon(Icons.movie), findsNWidgets(5));
      expect(find.text('None'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final first = tester.getTopLeft(find.text('Sakura'));
      expect(tester.getTopLeft(find.text('Butterflies')).dy, first.dy);
      final fifth = tester.getTopLeft(find.text('Clover Glow'));
      expect(fifth.dy, greaterThan(first.dy));
      await tester.tap(find.text('Petals'));
      await tester.tap(find.text('Clover Glow'));
      expect(selections, ['effect_05']);
    },
  );
}
