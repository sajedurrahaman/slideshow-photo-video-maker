import 'package:clip_craft_slideshow/app/models/models.dart';
import 'package:clip_craft_slideshow/app/widgets/music_cover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('built-in tracks have loadable waveform covers', (tester) async {
    for (final track in MusicTrack.popular) {
      expect(track.coverAsset, isNotNull);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 72,
              height: 72,
              child: MusicCover(track: track, selected: false, playing: false),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
