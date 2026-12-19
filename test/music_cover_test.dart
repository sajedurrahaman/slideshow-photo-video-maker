import 'package:clip_craft_slideshow/app/models/models.dart';
import 'package:clip_craft_slideshow/app/widgets/music_cover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('music artwork changes to a playback control when selected', (
    tester,
  ) async {
    final track = MusicTrack.popular.first;
    Future<void> showCover({required bool selected, required bool playing}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 72,
                height: 72,
                child: MusicCover(
                  track: track,
                  selected: selected,
                  playing: playing,
                ),
              ),
            ),
          ),
        );

    await showCover(selected: false, playing: false);
    expect(find.byKey(const ValueKey('music-note-artwork')), findsOneWidget);

    await showCover(selected: true, playing: false);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

    await showCover(selected: true, playing: true);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
