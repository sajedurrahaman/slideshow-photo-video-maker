import 'package:clip_craft_slideshow/app/models/models.dart';
import 'package:clip_craft_slideshow/app/models/music_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

MusicTrack clip(String title, double start, double end) => MusicTrack(
  path: '$title.mp3',
  title: title,
  timelineStartSec: start,
  timelineEndSec: end,
);

void main() {
  test('Add places music at the playhead without overlapping nearby clips', () {
    final result = insertMusicClip(
      clips: [clip('first', 0, 8), clip('last', 14, 20)],
      incoming: clip('new', 5, 18),
      timelineDuration: 20,
    );
    expect(result.clips.map((track) => track.title), ['first', 'new', 'last']);
    expect(result.clips.map((track) => track.timelineStartSec), [0, 5, 14]);
    expect(result.clips.map((track) => track.timelineEndSec), [5, 14, 20]);
    expect(result.inserted.title, 'new');
  });

  test('Add rejects a position too close to the next clip', () {
    expect(
      () => insertMusicClip(
        clips: [clip('next', 10, 20)],
        incoming: clip('new', 9.8, 15),
        timelineDuration: 20,
      ),
      throwsStateError,
    );
  });

  test('Add never replaces an existing clip at the same position', () {
    expect(
      () => insertMusicClip(
        clips: [clip('existing', 4, 8)],
        incoming: clip('new', 4, 7),
        timelineDuration: 10,
      ),
      throwsStateError,
    );
  });

  test('preview uses each clip in sequence and stays silent in gaps', () {
    final clips = [clip('first', 0, 5), clip('second', 8, 12)];
    expect(musicClipAt(clips, 3, 12)?.title, 'first');
    expect(musicClipAt(clips, 6, 12), isNull);
    expect(musicClipAt(clips, 9, 12)?.title, 'second');
  });
}
