import 'dart:math' as math;

import 'models.dart';

/// Keeps a timeline range inside the video, including very short videos and
/// clips whose saved start is now beyond the video end.
(double, double) clampTimelineRange({
  required double start,
  required double end,
  required double duration,
  double minimumLength = 0.5,
}) {
  final limit = math.max(0.0, duration);
  final minLength = math.min(limit, math.max(0.0, minimumLength));
  final safeStart = start.clamp(0.0, limit - minLength).toDouble();
  final safeEnd = end.clamp(safeStart + minLength, limit).toDouble();
  return (safeStart, safeEnd);
}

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

/// Moves a clip into free space, or reorders the clips it is dragged across.
/// Reordering keeps each clip's source trim and the gaps between timeline slots.
({List<MusicTrack> clips, MusicTrack moved}) moveMusicClip({
  required List<MusicTrack> clips,
  required MusicTrack moving,
  required double desiredStart,
  required double timelineDuration,
}) {
  final ordered = [...clips]
    ..sort((a, b) => a.timelineStartSec.compareTo(b.timelineStartSec));
  final from = ordered.indexWhere((clip) => identical(clip, moving));
  if (from < 0) throw StateError('Music clip is no longer on the timeline.');

  final length =
      (moving.timelineEndSec ?? timelineDuration) - moving.timelineStartSec;
  final start = desiredStart
      .clamp(0.0, math.max(0.0, timelineDuration - length))
      .toDouble();
  final end = start + length;
  final others = [...ordered]..removeAt(from);
  final overlaps = others.where((clip) {
    final clipEnd = clip.timelineEndSec ?? timelineDuration;
    return start < clipEnd - 0.001 && end > clip.timelineStartSec + 0.001;
  }).toList();
  if (overlaps.isEmpty) {
    final moved = moving.copyWith(timelineStartSec: start, timelineEndSec: end);
    others.add(moved);
    others.sort((a, b) => a.timelineStartSec.compareTo(b.timelineStartSec));
    return (clips: others, moved: moved);
  }

  final center = (start + end) / 2;
  final target = overlaps.reduce((a, b) {
    final aCenter =
        (a.timelineStartSec + (a.timelineEndSec ?? timelineDuration)) / 2;
    final bCenter =
        (b.timelineStartSec + (b.timelineEndSec ?? timelineDuration)) / 2;
    return (center - aCenter).abs() <= (center - bCenter).abs() ? a : b;
  });
  final to = ordered.indexWhere((clip) => identical(clip, target));
  final targetCenter =
      (target.timelineStartSec + (target.timelineEndSec ?? timelineDuration)) /
      2;
  if ((to > from && end < targetCenter) ||
      (to < from && start > targetCenter)) {
    return (clips: ordered, moved: moving);
  }

  // The affected slots have the same total length after reordering. Preserve
  // their original gaps, so clips outside this block stay at their positions.
  final first = math.min(from, to);
  final last = math.max(from, to);
  final reordered = [...ordered]..removeAt(from);
  reordered.insert(to, moving);
  var cursor = ordered[first].timelineStartSec;
  MusicTrack? moved;
  for (var i = first; i <= last; i++) {
    final oldClip = ordered[i];
    final newClip = reordered[i];
    final duration =
        (newClip.timelineEndSec ?? timelineDuration) - newClip.timelineStartSec;
    final replacement = newClip.copyWith(
      timelineStartSec: cursor,
      timelineEndSec: cursor + duration,
    );
    reordered[i] = replacement;
    if (identical(newClip, moving)) moved = replacement;
    final oldEnd = oldClip.timelineEndSec ?? timelineDuration;
    final gap = i < last
        ? math.max(0.0, ordered[i + 1].timelineStartSec - oldEnd)
        : 0.0;
    cursor += duration + gap;
  }
  return (clips: reordered, moved: moved!);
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
