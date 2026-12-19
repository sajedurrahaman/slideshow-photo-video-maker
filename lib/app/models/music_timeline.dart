import 'dart:math' as math;

import 'models.dart';

MusicTrack? musicClipAt(
  List<MusicTrack> clips,
  double second,
  double timelineDuration,
) {
  for (final clip in clips) {
    final end = clip.timelineEndSec ?? timelineDuration;
    if (second >= clip.timelineStartSec && second < end) return clip;
  }
  return null;
}

/// Inserts a music clip at its timeline start, keeping clips on one lane.
/// A clip crossing that point is trimmed; the new clip stops at the next clip.
({List<MusicTrack> clips, MusicTrack inserted}) insertMusicClip({
  required List<MusicTrack> clips,
  required MusicTrack incoming,
  required double timelineDuration,
}) {
  const minimumLength = 0.5;
  final start = incoming.timelineStartSec.clamp(0.0, timelineDuration);
  if (clips.any(
    (clip) => (clip.timelineStartSec - start).abs() < minimumLength,
  )) {
    throw StateError('There is already a music clip at the playhead.');
  }
  final nextStart = clips
      .where((clip) => clip.timelineStartSec > start + 0.001)
      .fold<double>(
        timelineDuration,
        (end, clip) => math.min(end, clip.timelineStartSec),
      );
  final end = math.min(incoming.timelineEndSec ?? timelineDuration, nextStart);
  if (end - start < minimumLength) {
    throw StateError('No room for a music clip at the playhead.');
  }

  final result = <MusicTrack>[];
  for (final clip in clips) {
    final clipStart = clip.timelineStartSec;
    final clipEnd = clip.timelineEndSec ?? timelineDuration;
    if (clipStart < start && clipEnd > start) {
      if (start - clipStart >= minimumLength) {
        result.add(clip.copyWith(timelineEndSec: start));
      }
    } else {
      result.add(clip);
    }
  }
  final inserted = incoming.copyWith(
    timelineStartSec: start,
    timelineEndSec: end,
  );
  result.add(inserted);
  result.sort((a, b) => a.timelineStartSec.compareTo(b.timelineStartSec));
  return (clips: result, inserted: inserted);
}
