import 'package:clip_craft_slideshow/app/models/models.dart';
import 'package:clip_craft_slideshow/app/widgets/editor_media_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('music tabs show a vertically scrolling grid', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const localTrack = MusicTrack(path: '/tmp/local.mp3', title: 'Local Song');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EditorMusicPickerSheet(
            height: 224,
            selected: null,
            localTracks: const [localTrack],
            onClose: () {},
            onConfirm: () {},
            onSelect: (_) {},
            onOpenLibrary: () {},
            onImportLocal: () {},
            onExtracted: (_) {},
            syncWithHostPreview: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.text('My Music')).dx, lessThan(40));
    expect(tester.getTopLeft(find.text('Local')).dx, lessThan(180));
    final grid = tester.widget<GridView>(find.byType(GridView));
    expect(grid.scrollDirection, Axis.vertical);
    expect(find.text('Popular Beat'), findsOneWidget);
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(GridView),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    await tester.drag(find.byType(GridView), const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(0));

    await tester.tap(find.text('Local'));
    await tester.pumpAndSettle();
    expect(find.text('Local Song'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
