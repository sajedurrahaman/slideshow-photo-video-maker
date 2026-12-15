import 'dart:async';
import 'dart:io';

import 'package:clip_craft_slideshow/app/services/emoji_catalog_api.dart';
import 'package:clip_craft_slideshow/app/services/sticker_catalog_api.dart';
import 'package:clip_craft_slideshow/app/widgets/video_sticker_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const local = 'assets/images/editor/stickers/sticker_02_whale.png';
const remote = 'https://example.com/orbit.png';

class _TestSticker extends RemoteSticker {
  _TestSticker()
    : super(
        id: 'orbit',
        name: 'Orbit',
        order: 15,
        category: StickerCategory.aesthetic,
        imageUrl: remote,
        thumbUrl: remote,
      );

  final downloadResult = Completer<File>();
  int requests = 0;

  @override
  Future<File> download({bool thumbnail = false}) {
    if (thumbnail) return Future.value(File(local));
    requests++;
    return downloadResult.future;
  }
}

Widget _sheet(
  Stream<List<RemoteSticker>> Function() watch,
  List<ImageProvider> selected,
) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        height: 358,
        width: 360,
        child: VideoStickerSheet(
          expanded: true,
          onExpand: () {},
          onCancel: () {},
          onConfirm: () {},
          watchRemote: watch,
          watchEmojis: () => Stream.value(
            EmojiCatalog(const [
              EmojiSection('smileys', 'Smileys & Emotions', []),
            ]),
          ),
          onClear: selected.clear,
          onSelected: selected.add,
        ),
      ),
    ),
  );
}

void main() {
  test('Skips invalid and disabled entries, sorts by order then ID', () {
    final items = StickerCatalogApi.parse({
      'z': {'imageUrl': remote, 'order': 'bad'},
      'b': {'imageUrl': remote, 'order': 2},
      'a': {
        'imageUrl': remote,
        'order': 2,
        'name': ' Orbit ',
        'category': ' Neon & Aesthetic ',
      },
      'first': {'imageUrl': remote, 'thumbUrl': '$remote?v=2', 'order': 1},
      'off': {'enabled': false, 'imageUrl': remote},
      'missing': {},
      'invalid': {'imageUrl': 42},
      'http': {'imageUrl': 'http://example.com/test.png'},
    });
    expect(items.map((s) => s.id), ['first', 'a', 'b', 'z']);
    expect(items.first.thumbUrl, '$remote?v=2');
    expect(items[1].name, 'Orbit');
    expect(items[1].category, StickerCategory.aesthetic);
    expect(items.last.category, isNull);
    expect(items.last.thumbUrl, remote);
  });

  testWidgets('Bundled images still work when Firestore fails and retries', (
    tester,
  ) async {
    final selected = <ImageProvider>[];
    var attempts = 0;
    await tester.pumpWidget(
      _sheet(
        () => ++attempts == 1
            ? Stream.error(Exception('offline'))
            : Stream.value([]),
        selected,
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey(local)));
    expect(selected.single, const AssetImage(local));
    await tester.ensureVisible(find.byTooltip('Retry stickers'));
    await tester.pump();
    await tester.tap(find.byTooltip('Retry stickers'));
    await tester.pump();
    await tester.pump();
    expect(attempts, 2);
    expect(find.byTooltip('Retry stickers'), findsNothing);
    expect(find.byKey(const ValueKey(local)), findsOneWidget);
  });

  testWidgets(
    'Remote choices follow local ones and None cancels pending taps',
    (tester) async {
      final selected = <ImageProvider>[];
      final sticker = _TestSticker();
      await tester.pumpWidget(_sheet(() => Stream.value([sticker]), selected));
      await tester.pump();
      final tile = find.byKey(const ValueKey('orbit'));
      expect(
        tester.getCenter(tile).dy,
        greaterThan(tester.getCenter(find.byKey(const ValueKey(local))).dy),
      );
      await tester.ensureVisible(tile);
      await tester.pump();
      await tester.tap(tile);
      await tester.tap(tile);
      await tester.pump();
      expect(sticker.requests, 1);
      await tester.ensureVisible(find.text('None'));
      await tester.pump();
      await tester.tap(find.text('None'));
      sticker.downloadResult.complete(File(local));
      await tester.pump();
      expect(selected, isEmpty);
    },
  );

  testWidgets('Places the downloaded full image and clears it', (tester) async {
    final selected = <ImageProvider>[];
    final sticker = _TestSticker();
    final file = File('hosting_public/stickers/sticker_15_orbit.png');
    await tester.pumpWidget(_sheet(() => Stream.value([sticker]), selected));
    await tester.pump();
    final tile = find.byKey(const ValueKey('orbit'));
    await tester.runAsync(() async {
      await precacheImage(FileImage(file), tester.element(tile));
    });
    await tester.ensureVisible(tile);
    await tester.pump();
    await tester.tap(tile);
    sticker.downloadResult.complete(file);
    await tester.pump();
    expect(selected.single, FileImage(file));
    await tester.ensureVisible(find.text('None'));
    await tester.pump();
    await tester.tap(find.text('None'));
    expect(selected, isEmpty);
  });

  testWidgets(
    'Categories filter local and remote tiles and scroll separately from the grid',
    (tester) async {
      await tester.pumpWidget(_sheet(() => Stream.value([_TestSticker()]), []));
      await tester.pump();
      final grid = find.byType(GridView);
      expect(tester.widget<GridView>(grid).scrollDirection, Axis.vertical);
      expect(
        tester.getCenter(find.text('All')).dy,
        lessThan(tester.getTopLeft(grid).dy),
      );
      final tabY = tester.getCenter(find.text('Cute Animals')).dy;
      await tester.drag(grid, const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.text('Cute Animals')).dy, tabY);
      expect(
        tester.getCenter(find.text('Orbit')).dy,
        lessThan(tester.getBottomLeft(grid).dy),
      );
      await tester.tap(find.text('Cute Animals'));
      await tester.pumpAndSettle();
      expect(find.text('Whale'), findsOneWidget);
      expect(find.text('Orbit'), findsNothing);
      expect(find.text('Cat Hearts'), findsNothing);
      expect(
        tester.getCenter(find.text('Whale')).dy,
        greaterThan(tester.getTopLeft(grid).dy),
      );
      await tester.dragUntilVisible(
        find.text('Neon & Aesthetic'),
        find.byType(ListView),
        const Offset(-160, 0),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Neon & Aesthetic'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Neon & Aesthetic'));
      await tester.pumpAndSettle();
      expect(find.text('Fairy'), findsOneWidget);
      expect(find.text('Orbit'), findsOneWidget);
      expect(find.text('Whale'), findsNothing);
      await tester.tap(find.text('Emoji'));
      await tester.pumpAndSettle();
      expect(find.text('Neon & Aesthetic'), findsNothing);
      expect(find.text('Smileys & Emotions'), findsOneWidget);
      await tester.tap(find.text('Sticker'));
      await tester.pumpAndSettle();
      expect(find.text('Orbit'), findsOneWidget);
      expect(find.text('Whale'), findsNothing);
    },
  );

  testWidgets('Search and bookmarks work on the sticker grid', (tester) async {
    await tester.pumpWidget(_sheet(() => Stream.value([_TestSticker()]), []));
    await tester.pump();
    await tester.tap(find.byTooltip('Search stickers'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'orb');
    await tester.pump();
    expect(find.text('Orbit'), findsOneWidget);
    expect(find.text('Whale'), findsNothing);
    await tester.longPress(find.text('Orbit'));
    await tester.pump();
    await tester.tap(find.byTooltip('Close search'));
    await tester.pump();
    await tester.tap(find.byTooltip('Bookmarks'));
    await tester.pump();
    expect(find.text('Orbit'), findsOneWidget);
    expect(find.text('Whale'), findsNothing);
  });
}
