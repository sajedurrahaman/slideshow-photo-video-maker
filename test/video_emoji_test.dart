import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clip_craft_slideshow/app/services/emoji_catalog_api.dart';
import 'package:clip_craft_slideshow/app/widgets/video_emoji_picker.dart';
import 'package:clip_craft_slideshow/app/widgets/video_sticker_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

EmojiCatalog _catalog() => EmojiCatalogApi.parse(
  Map<String, Map<String, dynamic>>.from(
    jsonDecode(File('tool/remote_catalogs/emojis.json').readAsStringSync()),
  ),
);

Future<Uint8List> _hostedImage(EmojiItem item) async {
  final pack = File('hosting_public${Uri.parse(item.packUrl).path}');
  return base64Decode(jsonDecode(pack.readAsStringSync())[item.id]);
}

void main() {
  test(
    'All categories and variants have matching PNGs in the hosted packs',
    () {
      final catalog = _catalog();
      expect(catalog.sections.map((e) => e.id), [
        'smileys',
        'people',
        'animals',
        'food',
        'travel',
        'activities',
        'objects',
        'symbols',
        'flags',
        'classic',
      ]);
      expect(catalog.byId.length, 3992);
      expect(catalog.sections.last.items.length, 29);
      expect(catalog.variants['👍'], hasLength(5));
      expect(catalog.search('bangladesh').single.id, '🇧🇩');
      expect(catalog.search('👍🏾').single.base, '👍');
      String? url;
      late Map pack;
      for (final entry in catalog.byId.values) {
        if (url != entry.packUrl) {
          url = entry.packUrl;
          pack = jsonDecode(
            File('hosting_public${Uri.parse(url).path}').readAsStringSync(),
          );
        }
        if (entry.base != null) expect(catalog.byId, contains(entry.base));
        expect(
          (pack[entry.id] as String).startsWith('iVBORw0KGgo'),
          isTrue,
          reason: entry.name,
        );
      }
    },
  );

  test('Skip hidden, duplicated and broken rows', () {
    final catalog = EmojiCatalogApi.parse({
      'smileys': {
        'name': 'Smileys',
        'packs': [
          {
            'url': 'http://example.com',
            'items': [
              {'id': 'bad', 'name': 'bad'},
            ],
          },
          {
            'url': 'https://example.com/emoji.json',
            'items': [
              {'id': 'ok', 'name': 'smile'},
              {'id': 'ok', 'name': 'duplicate'},
              {'id': 'hidden', 'name': 'disabled', 'enabled': false},
              {'name': 'missing'},
            ],
          },
        ],
      },
    });
    expect(catalog.byId.keys, ['ok']);
    expect(catalog.byId['ok']!.name, 'smile');
  });

  testWidgets(
    'Emoji is lazy, retries failed reads and preserves the Sticker tab',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 184,
              child: VideoStickerSheet(
                watchRemote: () => Stream.value([]),
                watchEmojis: () {
                  calls++;
                  return Stream.error(Exception('offline'));
                },
                onClear: () {},
                onSelected: (_) {},
                onCancel: () {},
                onConfirm: () {},
                expanded: false,
                onExpand: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, 0);
      await tester.tap(find.text('Emoji'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      await tester.tap(find.text('Retry emojis'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      await tester.tap(find.text('Sticker'));
      await tester.pumpAndSettle();
      expect(find.text('Whale'), findsOneWidget);
    },
  );

  testWidgets('Browse, search, select, use recent and pick a skin tone', (
    tester,
  ) async {
    final picks = <String>[];
    final catalog = _catalog();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 184,
            child: VideoEmojiPicker(
              selectedId: null,
              watch: () => Stream.value(catalog),
              loadImage: _hostedImage,
              onSelected: (key, image) {
                expect(image, isA<MemoryImage>());
                picks.add(key);
              },
              onClear: picks.clear,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final grid = tester.widget<GridView>(find.byType(GridView));
    expect(grid.scrollDirection, Axis.vertical);
    expect(
      (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
          .crossAxisCount,
      8,
    );
    await tester.tap(find.bySemanticsLabel('grinning face'));
    await tester.pumpAndSettle();
    expect(picks.single, 'emoji:😀');
    await tester.tap(find.byTooltip('Recent'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('grinning face'), findsOneWidget);
    await tester.tap(find.byTooltip('People & Body'));
    await tester.pumpAndSettle();
    await tester.longPress(find.bySemanticsLabel('waving hand'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('waving hand: dark skin tone'));
    await tester.pumpAndSettle();
    expect(picks.last, 'emoji:👋🏿');
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Bangladesh');
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('flag: Bangladesh'));
    await tester.pumpAndSettle();
    expect(picks.last, 'emoji:🇧🇩');
    await tester.tap(find.byTooltip('Close emoji search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('None'));
    expect(picks, isEmpty);
  });
}
