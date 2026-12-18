import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';

class MusicExtractionService {
  static bool isExtracted(MusicTrack track) =>
      p.basename(p.dirname(track.path)) == 'extracted_music';

  static Future<MusicTrack?> pickAndExtract() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.video);
    final source = picked?.files.singleOrNull?.path;
    if (source == null) return null;

    final directory = Directory(
      p.join((await getApplicationDocumentsDirectory()).path, 'extracted_music'),
    );
    await directory.create(recursive: true);
    final output = p.join(
      directory.path,
      '${p.basenameWithoutExtension(source)}_${DateTime.now().microsecondsSinceEpoch}.m4a',
    );
    final session = await FFmpegKit.executeWithArguments([
      '-y',
      '-i',
      source,
      '-vn',
      '-c:a',
      'aac',
      '-b:a',
      '192k',
      output,
    ]);
    final result = await session.getReturnCode();
    if (!ReturnCode.isSuccess(result) || !await File(output).exists()) {
      throw StateError('Could not extract audio from the selected video.');
    }
    return MusicTrack(
      path: output,
      title: p.basenameWithoutExtension(source),
    );
  }
}
