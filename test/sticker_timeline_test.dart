import 'package:clip_craft_slideshow/app/models/sticker_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('overlapping later stickers use lower rows, free rows are reused', () {
    final rows = stickerTimelineLanes([
      (start: 0.0, end: 3.0),
      (start: 0.0, end: 2.0),
      (start: 2.0, end: 4.0),
      (start: 3.0, end: 5.0),
    ]);
    expect(rows, [0, 1, 1, 0]);
  });
}
