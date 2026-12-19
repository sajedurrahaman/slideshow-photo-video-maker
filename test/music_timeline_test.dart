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
  test('timeline range stays valid when a clip starts at the video end', () {
    expect(
      clampTimelineRange(start: 1, end: 2, duration: 1),
      (0.5, 1.0),
    );
    expect(
      clampTimelineRange(start: 0.1, end: 0.1, duration: 0.1),
      (0.0, 0.1),
    );
    expect(
      clampTimelineRange(start: 0, end: 0, duration: 0),
      (0.0, 0.0),
    );
  });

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

  test(
    'dragging a split part past its neighbor reorders without trimming audio',
    () {
      final left = clip('part 1', 0, 3).copyWith(clipEndSec: 3);
      final right = clip('part 2', 3, 10).copyWith(clipStartSec: 3);
      final result = moveMusicClip(
        clips: [left, right],
        moving: left,
        desiredStart: 7,
        timelineDuration: 10,
      );
      expect(result.clips.map((track) => track.title), ['part 2', 'part 1']);
      expect(result.clips.map((track) => track.timelineStartSec), [0, 7]);
      expect(result.clips.map((track) => track.timelineEndSec), [7, 10]);
      expect(result.moved.clipEndSec, 3);
      expect(result.clips.first.clipStartSec, 3);
    },
  );

  test('dragging into a gap moves only the selected part', () {
    final left = clip('left', 0, 2);
    final right = clip('right', 8, 10);
    final result = moveMusicClip(
      clips: [left, right],
      moving: left,
      desiredStart: 4,
      timelineDuration: 10,
    );
    expect(result.moved.timelineStartSec, 4);
    expect(result.moved.timelineEndSec, 6);
    expect(result.clips.last, same(right));
  });

  test('a longer split part can move before a shorter neighbor', () {
    final short = clip('short', 0, 3);
    final long = clip('long', 3, 10);
    final result = moveMusicClip(
      clips: [short, long],
      moving: long,
      desiredStart: 0,
      timelineDuration: 10,
    );
    expect(result.clips.map((track) => track.title), ['long', 'short']);
    expect(result.clips.map((track) => track.timelineStartSec), [0, 7]);
    expect(result.clips.map((track) => track.timelineEndSec), [7, 10]);
  });

  test('reordering preserves gaps and unaffected clips', () {
    final a = clip('a', 0, 2);
    final b = clip('b', 4, 7);
    final c = clip('c', 7, 9);
    final result = moveMusicClip(
      clips: [a, b, c],
      moving: b,
      desiredStart: 7,
      timelineDuration: 10,
    );
    expect(result.clips.map((track) => track.title), ['a', 'c', 'b']);
    expect(result.clips.map((track) => track.timelineStartSec), [0, 4, 6]);
    expect(result.clips.map((track) => track.timelineEndSec), [2, 6, 9]);
  });
}
