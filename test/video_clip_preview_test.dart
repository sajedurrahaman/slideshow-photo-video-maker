import 'dart:async';
import 'dart:io';

import 'package:clip_craft_slideshow/app/models/models.dart';
import 'package:clip_craft_slideshow/app/screens/video_editor_screen.dart';
import 'package:clip_craft_slideshow/app/services/effects_catalog_api.dart';
import 'package:clip_craft_slideshow/app/services/transition_catalog_api.dart';
import 'package:clip_craft_slideshow/app/widgets/editor_media_sheets.dart';
import 'package:clip_craft_slideshow/app/widgets/editTool_sheet.dart';
import 'package:clip_craft_slideshow/app/widgets/effects_grid.dart';
import 'package:clip_craft_slideshow/app/widgets/frame_picker_panel.dart';
import 'package:clip_craft_slideshow/app/widgets/preparing_preview_overlay.dart';
import 'package:clip_craft_slideshow/app/widgets/video_canvas.dart';
import 'package:clip_craft_slideshow/app/widgets/video_sticker_sheet.dart';
import 'package:clip_craft_slideshow/app/widgets/video_transition.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _PreviewPlatform extends VideoPlayerPlatform {
  _PreviewPlatform({this.failStandby = false});

  final bool failStandby;
  final opened = <String>[];
  final played = <int>[];
  final disposed = <int>[];
  final positions = <int, Duration>{};
  final _events = <int, StreamController<VideoEvent>>{};

  @override
  Future<void> init() async {}

  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    final path = Uri.parse(options.dataSource.uri!).path;
    opened.add(path);
    final id = opened.length;
    _events[id] = StreamController<VideoEvent>(onCancel: () async {});
    if (id == 1) {
      initializePlayer(id);
    } else if (id == 2 && failStandby) {
      _events[id]!.addError(
        PlatformException(code: 'decoder', message: 'Decoder unavailable'),
      );
    }
    return id;
  }

  void initializePlayer(int id) {
    final portrait = opened[id - 1] == '/portrait.mp4';
    _events[id]!.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        size: portrait ? const Size(1080, 1920) : const Size(1920, 1080),
        duration: Duration(seconds: portrait ? 2 : 3),
      ),
    );
  }

  void completePlayer(int id) {
    _events[id]!.add(VideoEvent(eventType: VideoEventType.completed));
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async {
    disposed.add(playerId);
    unawaited(_events.remove(playerId)?.close());
  }

  @override
  Future<void> play(int playerId) async => played.add(playerId);

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    positions[playerId] = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      positions[playerId] ?? Duration.zero;

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      SizedBox.expand(key: ValueKey('player-${options.playerId}'));
}

const _portraitPath = '/portrait.mp4';
const _landscapePath = '/landscape.mp4';

Future<void> _openEditor(
  WidgetTester tester,
  _PreviewPlatform platform, {
  Map<String, dynamic>? initialDraft,
}) async {
  final original = VideoPlayerPlatform.instance;
  VideoPlayerPlatform.instance = platform;
  addTearDown(() => VideoPlayerPlatform.instance = original);
  tester.view.physicalSize = const Size(1080, 2460);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('flutter.arthenica.com/ffmpeg_kit_event'),
    (_) async => null,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: VideoEditorScreen(
        videoPaths: const [_portraitPath, _landscapePath],
        initialDraft: initialDraft,
      ),
    ),
  );
  await tester.pump();
}

Finder _player(int id) => find.byKey(ValueKey('player-$id'));

void _expectPreview(int id) {
  expect(_player(id), findsOneWidget);
  expect(find.byType(PreparingPreviewOverlay), findsNothing);
}

Future<void> _selectTransition(WidgetTester tester, String name) async {
  final effect = localTransitions.firstWhere((item) => item.name == name);
  final cache = Directory.systemTemp.createTempSync('cut-preview-');
  addTearDown(() => cache.deleteSync(recursive: true));
  final base = effect.assetPath.split('/').last.split('.').first;
  final version = switch (effect.id) {
    'cut_flare' => 'v13_tunnel',
    'cut_flash' => 'v16_laser',
    'cut_gold' => 'v15_gold_spiral',
    _ => 'v10_webm',
  };
  final size = effect.transitionMatteAsset != null ? 512 : 360;
  final frames = Directory(
    '${cache.path}/clipcraft_effect_frames_${effect.id}_${base}_${size}x${size}_${version}_30fps',
  )..createSync();
  final png = img.encodePng(img.Image(width: 2, height: 2));
  for (var i = 0; i < 30; i++) {
    File('${frames.path}/effect_${i.toString().padLeft(5, '0')}.png')
        .writeAsBytesSync(png);
  }
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (_) async => cache.path,
  );
  final grid = find.byType(EffectsGrid);
  expect(tester.widget<EffectsGrid>(grid).effects.take(5), localTransitions);
  await tester.runAsync(() async {
    await tester.tap(find.text(name));
  });
  for (var i = 0; i < 50; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (tester.widget<EffectsGrid>(grid).selectedId == effect.id) return;
  }
  fail('Transition did not finish loading');
}

void main() {
  testWidgets('Done opens sticker tools with the last picked bar selected', (
    tester,
  ) async {
    await _openEditor(tester, _PreviewPlatform());
    const sticker = 'assets/images/editor/stickers/sticker_02_whale.png';
    await tester.tap(find.text('Sticker'));
    await tester.pump();
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey(sticker)));
      await tester.pump();
      expect(find.byType(VideoStickerSheet), findsOneWidget);
    }
    await tester.tap(
      find.descendant(
        of: find.byType(VideoStickerSheet),
        matching: find.byIcon(Icons.check),
      ),
    );
    await tester.pump();
    expect(find.byType(VideoStickerSheet), findsNothing);
    expect(find.text('Sticker 2'), findsOneWidget);
    for (final label in ['Split', 'Delete', 'Mirror', 'Rotate']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('picked emoji is stored as a file for draft and export', (
    tester,
  ) async {
    final cache = Directory.systemTemp.createTempSync('video-emoji-');
    addTearDown(() => cache.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => cache.path,
    );
    await _openEditor(tester, _PreviewPlatform());
    await tester.tap(find.text('Sticker'));
    await tester.pump();
    final sheet = tester.widget<VideoStickerSheet>(
      find.byType(VideoStickerSheet),
    );
    await tester.runAsync(() async {
      sheet.onSelected(
        MemoryImage(
          Uint8List.fromList(img.encodePng(img.Image(width: 2, height: 2))),
        ),
      );
      final directory = Directory('${cache.path}/video_stickers');
      for (var attempt = 0; attempt < 30; attempt++) {
        if (directory.existsSync() && directory.listSync().isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    final emojiFiles = Directory('${cache.path}/video_stickers').listSync();
    expect(emojiFiles, hasLength(1));
    expect(find.byType(VideoStickerSheet), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(VideoStickerSheet),
        matching: find.byIcon(Icons.check),
      ),
    );
    await tester.pump();
    expect(find.byType(VideoStickerSheet), findsNothing);
    expect(find.text('Sticker 1'), findsOneWidget);
    expect(find.text('Mirror'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('overlapping sticker bars stack and can be trimmed', (
    tester,
  ) async {
    const sticker = 'assets/images/editor/stickers/sticker_02_whale.png';
    await _openEditor(
      tester,
      _PreviewPlatform(),
      initialDraft: {
        'stickers': [
          {
            'id': 'first',
            'path': sticker,
            'isAsset': true,
            'startSec': 0,
            'endSec': 3,
          },
          {
            'id': 'second',
            'path': sticker,
            'isAsset': true,
            'startSec': 0,
            'endSec': 2,
          },
        ],
      },
    );
    final first = find.byKey(const ValueKey('sticker-bar-first'));
    final second = find.byKey(const ValueKey('sticker-bar-second'));
    expect(first, findsOneWidget);
    expect(second, findsOneWidget);
    expect(
      tester.getTopLeft(second).dy,
      greaterThan(tester.getTopLeft(first).dy),
    );
    expect(find.byKey(const ValueKey('sticker-line-first')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sticker-line-first')));
    await tester.pump();
    final originalWidth = tester.getSize(first).width;
    await tester.drag(
      find.byKey(const ValueKey('sticker-end-first')),
      const Offset(-35, 0),
    );
    await tester.pump();
    expect(tester.getSize(first).width, lessThan(originalWidth));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('selected sticker tools split, transform, and delete', (
    tester,
  ) async {
    const sticker = 'assets/images/editor/stickers/sticker_02_whale.png';
    await _openEditor(
      tester,
      _PreviewPlatform(),
      initialDraft: {
        'stickers': [
          {
            'id': 'first',
            'path': sticker,
            'isAsset': true,
            'startSec': 0,
            'endSec': 3,
          },
        ],
      },
    );
    await tester.tap(find.byKey(const ValueKey('sticker-line-first')));
    await tester.pump();
    await tester.tap(find.text('Mirror'));
    await tester.tap(find.text('Rotate'));
    await tester.pump();

    final strip = tester
        .widget<ListView>(
          find.byWidgetPredicate(
            (widget) => widget is ListView && widget.controller != null,
          ),
        )
        .controller!;
    strip.jumpTo(44 * 360 / 390);
    await tester.pump(const Duration(milliseconds: 60));
    expect(
      tester
          .widget<InkWell>(
            find.ancestor(
              of: find.text('Split'),
              matching: find.byType(InkWell),
            ),
          )
          .onTap,
      isNotNull,
    );
    await tester.tap(find.text('Split'));
    await tester.pump();
    expect(find.byKey(const ValueKey('sticker-line-first')), findsOneWidget);
    final selectedHandle = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('sticker-end-'),
    );
    expect(selectedHandle, findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pump();
    expect(selectedHandle, findsNothing);
    expect(find.byKey(const ValueKey('sticker-line-first')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('video Frame tab uses slideshow picker and retains selection', (
    tester,
  ) async {
    await _openEditor(tester, _PreviewPlatform());
    final toolbar = find.ancestor(
      of: find.text('Music'),
      matching: find.byType(ListView),
    );
    await tester.drag(toolbar, const Offset(-360, 0));
    await tester.pump();
    final frameTool = find.text('Frame');
    expect(frameTool, findsOneWidget);
    await tester.tap(frameTool);
    await tester.pump();
    expect(find.byType(FramePickerPanel), findsOneWidget);
    expect(
      tester
          .widget<FramePickerPanel>(find.byType(FramePickerPanel))
          .selectedAsset,
      isNull,
    );

    await tester.tap(find.text('Frame 01'));
    await tester.pump();
    expect(
      tester
          .widget<FramePickerPanel>(find.byType(FramePickerPanel))
          .selectedAsset,
      'assets/frames/frame_01.png',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(SectionSheet),
        matching: find.byIcon(Icons.check),
      ),
    );
    await tester.pump();
    expect(find.byType(FramePickerPanel), findsNothing);

    await tester.tap(frameTool);
    await tester.pump();
    expect(
      tester
          .widget<FramePickerPanel>(find.byType(FramePickerPanel))
          .selectedAsset,
      'assets/frames/frame_01.png',
    );
    await tester.tap(find.text('Default'));
    await tester.pump();
    expect(
      tester
          .widget<FramePickerPanel>(find.byType(FramePickerPanel))
          .selectedAsset,
      isNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('music Split is available only while selected', (tester) async {
    await _openEditor(
      tester,
      _PreviewPlatform(),
      initialDraft: {
        'musicClips': [
          {
            'path': '/music.mp3',
            'title': 'Demo Music',
            'timelineStartSec': 0.0,
            'timelineEndSec': 5.0,
          },
        ],
      },
    );
    await tester.tap(find.text('Music'));
    await tester.pump();

    InkWell splitButton() => tester.widget<InkWell>(
      find.ancestor(of: find.text('Split'), matching: find.byType(InkWell)),
    );

    expect(splitButton().onTap, isNull);
    await tester.tap(find.text('Demo Music'));
    await tester.pump();
    expect(splitButton().onTap, isNotNull);
    final musicY = tester.getCenter(find.text('Demo Music')).dy;
    await tester.tapAt(Offset(20, musicY));
    await tester.pump();
    expect(splitButton().onTap, isNull);

    await tester.tap(find.text('Demo Music'));
    await tester.pump();
    expect(splitButton().onTap, isNotNull);

    final strip = tester
        .widget<ListView>(
          find.byWidgetPredicate(
            (widget) => widget is ListView && widget.controller != null,
          ),
        )
        .controller!;
    strip.jumpTo(strip.position.maxScrollExtent);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(Offset(320, musicY));
    await tester.pump();
    expect(splitButton().onTap, isNull);

    strip.jumpTo(44 * 360 / 390);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.text('Split'));
    await tester.pump();
    expect(find.text('Demo Music'), findsOneWidget);
    expect(splitButton().onTap, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('selected music clip can split at the playhead', (tester) async {
    await _openEditor(
      tester,
      _PreviewPlatform(),
      initialDraft: {
        'musicClips': [
          {
            'path': '/music.mp3',
            'title': 'Selected Music',
            'timelineStartSec': 0.0,
            'timelineEndSec': 2.0,
          },
        ],
      },
    );
    await tester.tap(find.text('Music'));
    await tester.pump();
    await tester.tap(find.text('Selected Music'));
    await tester.pump();
    final strip = tester
        .widget<ListView>(
          find.byWidgetPredicate(
            (widget) => widget is ListView && widget.controller != null,
          ),
        )
        .controller!;
    strip.jumpTo(44 * 360 / 390);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.text('Split'));
    await tester.pump();
    expect(find.text('Selected Music'), findsNWidgets(2));
    final selectedLane = tester
        .widgetList<Widget>(
          find.byWidgetPredicate(
            (widget) => widget.key is ValueKey<MusicTrack>,
          ),
        )
        .singleWhere((widget) => (widget as dynamic).selected == true);
    final selectedTrack = (selectedLane as dynamic).music as MusicTrack;
    expect(selectedTrack.timelineStartSec, closeTo(1, 0.05));
    expect(selectedTrack.clipStartSec, closeTo(1, 0.05));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Short and long cuts traverse the full effect sequence', (
    tester,
  ) async {
    final effect = localTransitions.first;
    final frames = List.generate(
      30,
      (i) => FileImage(File(effect.thumbPath), scale: i + 1.0),
    );
    final video = CutVideo(effect, frames);
    for (final ms in [600, 700, 1400]) {
      await tester.pumpWidget(
        CutOverlay(
          key: ValueKey(ms),
          video: video,
          progress: 0,
          playing: true,
          duration: Duration(milliseconds: ms),
        ),
      );
      ImageProvider frame() => tester.widget<Image>(find.byType(Image)).image;
      expect(frame(), frames.first);
      await tester.pump(Duration(milliseconds: ms ~/ 2));
      expect(frame(), frames[15]);
      await tester.pump(Duration(milliseconds: ms ~/ 2 - 1));
      expect(frame(), frames.last);
    }
  });

  testWidgets(
    'Picker combines bundled cuts and remote transitions, excluding timeline effects',
    (tester) async {
      final loaded = EffectsCatalogApi.loaded;
      final remote = EffectsCatalogApi.remote;
      final error = EffectsCatalogApi.lastError;
      final transitions = TransitionCatalogApi.remote;
      TransitionCatalogApi.remote = const [
        OverlayEffect(
          id: 'remote_cut_glow_splash',
          name: 'Glow Splash',
          assetPath: '',
          thumbPath: '',
          isRemote: true,
        ),
        OverlayEffect(
          id: 'remote_cut_paper_ball',
          name: 'Paper Ball',
          assetPath: '',
          thumbPath: '',
          isRemote: true,
        ),
      ];
      addTearDown(() {
        TransitionCatalogApi.remote = transitions;
        EffectsCatalogApi.loaded = loaded;
        EffectsCatalogApi.remote = remote;
        EffectsCatalogApi.lastError = error;
      });
      EffectsCatalogApi.loaded = true;
      EffectsCatalogApi.lastError = null;
      EffectsCatalogApi.remote = const [
        OverlayEffect(
          id: 'effect_07',
          name: 'Sparkles',
          assetPath: '',
          thumbPath: '',
          isRemote: true,
          remoteVideoUrl: 'https://example.com/sparkles.webm',
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TransitionSheet(
              value: (video: null, seconds: 1.4),
              maxSeconds: 1.4,
              applyAll: false,
              onApplyAll: (_) {},
              onChange: (_) {},
              onPreview: () {},
              onClose: () {},
              onConfirm: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      final grid = tester.widget<EffectsGrid>(find.byType(EffectsGrid));
      expect(grid.effects.map((effect) => effect.name), [
        'Heart Confetti',
        'Star Tunnel',
        'Laser Split',
        'Gold Spiral',
        'Violet Iris',
        'Glow Splash',
        'Paper Ball',
      ]);
      for (final effect in grid.effects.where((e) => !e.isRemote)) {
        expect(effect.isBundledAsset, isTrue);
        expect(File(effect.assetPath).lengthSync(), greaterThan(0));
        expect(File(effect.thumbPath).lengthSync(), greaterThan(0));
        if (effect.transitionMatteAsset case final matte?) {
          expect(File(matte).lengthSync(), greaterThan(0));
        }
      }
      expect(find.text('Sparkles'), findsNothing);
      expect(find.byIcon(Icons.cloud_download_outlined), findsNWidgets(2));
      expect(tester.widget<Slider>(find.byType(Slider)).max, 1.4);
      expect(tester.widget<Slider>(find.byType(Slider)).min, 0.5);
    },
  );

  testWidgets('Playback cuts to the preloaded clip and can replay both clips', (
    tester,
  ) async {
    final platform = _PreviewPlatform();
    await _openEditor(tester, platform);
    expect(platform.opened, [_portraitPath, _landscapePath]);
    _expectPreview(1);
    final projectRect = tester.getRect(find.byType(VideoCanvas));

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    platform.completePlayer(1);
    await tester.pump();
    _expectPreview(1);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

    platform.initializePlayer(2);
    await tester.pump();
    _expectPreview(2);
    expect(tester.getRect(find.byType(VideoCanvas)), projectRect);
    expect(tester.getSize(_player(2)).aspectRatio, closeTo(16 / 9, 0.001));
    expect(platform.played, [1, 2]);

    platform.completePlayer(2);
    await tester.pump();
    _expectPreview(2);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    _expectPreview(1);
    expect(platform.played, [1, 2, 1]);
    expect(platform.opened, [_portraitPath, _landscapePath]);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(platform.disposed, unorderedEquals([1, 2]));
  });

  testWidgets('Scrubbing crosses the cut in either direction while paused', (
    tester,
  ) async {
    final platform = _PreviewPlatform();
    await _openEditor(tester, platform);
    final strip = tester
        .widget<ListView>(
          find.byWidgetPredicate(
            (widget) => widget is ListView && widget.controller != null,
          ),
        )
        .controller!;
    final pixelsPerSecond = 44 * 360 / 390;

    strip.jumpTo(2.5 * pixelsPerSecond);
    await tester.pump(const Duration(milliseconds: 60));
    _expectPreview(1);

    strip.jumpTo(2.75 * pixelsPerSecond);
    await tester.pump(const Duration(milliseconds: 60));
    _expectPreview(1);

    platform.initializePlayer(2);
    await tester.pump();
    _expectPreview(2);
    expect(platform.positions[2], const Duration(milliseconds: 750));

    strip.jumpTo(pixelsPerSecond);
    await tester.pump(const Duration(milliseconds: 60));
    _expectPreview(1);
    expect(platform.positions[1], const Duration(seconds: 1));
    expect(platform.played, isEmpty);
    expect(platform.opened, [_portraitPath, _landscapePath]);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Timeline effect stays on the canvas across a mixed-ratio cut', (
    tester,
  ) async {
    final cache = Directory.systemTemp.createTempSync('clip-effect-preview-');
    addTearDown(() => cache.deleteSync(recursive: true));
    final frames = Directory(
      '${cache.path}/clipcraft_effect_frames_effect_01_effect_01_sakura_v2_506x900_v11_glow',
    )..createSync();
    for (var i = 1; i <= 4; i++) {
      final frame = img.Image(width: 2, height: 2)
        ..setPixelRgb(0, 0, i * 50, 0, 0);
      File('${frames.path}/effect_0000$i.png')
          .writeAsBytesSync(img.encodePng(frame));
    }
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => cache.path,
    );

    final platform = _PreviewPlatform();
    await _openEditor(tester, platform);
    platform.initializePlayer(2);
    await tester.pump();
    await tester.tap(find.text('Effects'));
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text('Sakura'));
      await tester.pump();
    });

    final effect = find.byKey(const ValueKey('timeline-effect-preview'));
    final paint = find.descendant(
      of: effect,
      matching: find.byType(CustomPaint),
    );
    for (var i = 0; i < 30 && paint.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(paint, findsOneWidget);
    final effectState = tester.state(effect);
    final firstPainter = tester.widget<CustomPaint>(paint).painter!;
    final canvas = find.byType(VideoCanvas);
    expect(tester.getRect(effect), tester.getRect(canvas));

    await tester.tap(
      find.descendant(
        of: find.byType(EditorEffectsPickerSheet),
        matching: find.byIcon(Icons.check),
      ),
    );
    await tester.pump();
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    platform.completePlayer(1);
    await tester.pump();

    _expectPreview(2);
    expect(platform.played, [1, 2]);
    expect(tester.state(effect), same(effectState));
    expect(tester.getRect(paint), tester.getRect(canvas));
    expect(
      tester.widget<CustomPaint>(paint).painter!.shouldRepaint(firstPainter),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Cut picker previews both sides and saves a transition', (
    tester,
  ) async {
    final platform = _PreviewPlatform();
    await _openEditor(tester, platform);
    platform.initializePlayer(2);
    await tester.pump();
    await tester.tap(find.byType(CutMarker));
    await tester.pump();
    expect(find.text('Transition'), findsOneWidget);
    await _selectTransition(tester, 'Star Tunnel');
    await tester.pump();
    expect(tester.widget<Slider>(find.byType(Slider)).value, 1.0);
    expect(platform.positions[1], const Duration(milliseconds: 1150));
    platform.completePlayer(1);
    await tester.pump();
    _expectPreview(2);
    expect(
      tester.widget<CutOverlay>(find.byType(CutOverlay)).video.effect.name,
      'Star Tunnel',
    );
    platform.positions[2] = const Duration(seconds: 1);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(CutOverlay), findsNothing);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.check));
    await tester.pump();
    expect(tester.widget<CutMarker>(find.byType(CutMarker)).selected, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Split preserves duration and creates an independent junction', (
    tester,
  ) async {
    final platform = _PreviewPlatform();
    await _openEditor(tester, platform);
    platform.initializePlayer(2);
    await tester.pump();
    final strip = tester
        .widget<ListView>(
          find.byWidgetPredicate(
            (widget) => widget is ListView && widget.controller != null,
          ),
        )
        .controller!;
    strip.jumpTo(44 * 360 / 390);
    await tester.pump(const Duration(milliseconds: 60));
    final before = strip.position.maxScrollExtent;
    await tester.tap(find.text('Edit'));
    await tester.pump();
    await tester.tap(find.text('Split'));
    await tester.pump();
    expect(strip.position.maxScrollExtent, closeTo(before, .01));
    final markers = find.byType(CutMarker);
    expect(markers, findsNWidgets(2));
    await tester.tap(markers.first);
    await tester.pump();
    await _selectTransition(tester, 'Laser Split');
    await tester.pump();
    final starts = platform.played.length;
    platform.positions[1] = const Duration(seconds: 1);
    await tester.pump(const Duration(milliseconds: 150));
    // The preview clock may run in the real I/O zone used to load frames.
    for (var i = 0; i < 30 && find.byType(CutOverlay).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(
      tester.widget<CutOverlay>(find.byType(CutOverlay)).video.effect.name,
      'Laser Split',
    );
    expect(platform.played.length, starts);
    await tester.tap(find.byIcon(Icons.check));
    await tester.pump();
    expect(tester.widget<CutMarker>(markers.first).selected, isTrue);
    expect(tester.widget<CutMarker>(markers.last).selected, isFalse);
    await tester.tap(markers.first);
    await tester.pump();
    await tester.tap(find.text('Apply to all'));
    await tester.tap(find.byIcon(Icons.check));
    await tester.pump();
    expect(tester.widget<CutMarker>(markers.last).selected, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Decoder retry keeps the preview canvas visible', (tester) async {
    final platform = _PreviewPlatform(failStandby: true);
    await _openEditor(tester, platform);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    platform.completePlayer(1);
    await tester.pump();

    expect(platform.opened, [_portraitPath, _landscapePath, _landscapePath]);
    expect(platform.disposed, containsAll([1, 2]));
    expect(find.byType(VideoCanvas), findsOneWidget);
    expect(find.byType(PreparingPreviewOverlay), findsNothing);

    platform.initializePlayer(3);
    await tester.pump();
    _expectPreview(3);
    expect(platform.played, [1, 3]);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
