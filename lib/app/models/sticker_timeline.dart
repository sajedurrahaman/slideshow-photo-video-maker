/// Assigns each sticker to the first free row. Stickers added at the same
/// time retain their input order, so the later sticker appears below.
List<int> stickerTimelineLanes(List<({double start, double end})> spans) {
  final order = List<int>.generate(spans.length, (index) => index)
    ..sort((a, b) {
      final byStart = spans[a].start.compareTo(spans[b].start);
      return byStart != 0 ? byStart : a.compareTo(b);
    });
  final rowEnds = <double>[];
  final lanes = List<int>.filled(spans.length, 0);
  for (final index in order) {
    var row = rowEnds.indexWhere((end) => end <= spans[index].start);
    if (row < 0) {
      row = rowEnds.length;
      rowEnds.add(spans[index].end);
    } else {
      rowEnds[row] = spans[index].end;
    }
    lanes[index] = row;
  }
  return lanes;
}
