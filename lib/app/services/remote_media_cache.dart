import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Downloads remote media once and reuses files under app documents.
class RemoteMediaCache {
  RemoteMediaCache._();

  static final Map<String, Future<File>> _jobs = {};

  static Future<Directory> _root() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'remote_media'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Stable cache file for [key] (e.g. `fx_06_color`, `effect_10_video`).
  static Future<File> fileFor(String key, String ext) async {
    final root = await _root();
    final safe = key.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File(p.join(root.path, '$safe.$ext'));
  }

  /// Returns cached file if present & non-empty; otherwise downloads [url].
  static Future<File> ensureDownloaded({
    required String key,
    required String url,
    required String ext,
  }) {
    final jobKey = '$key|$url';
    return _jobs.putIfAbsent(jobKey, () async {
      try {
        final out = await fileFor(key, ext);
        if (await out.exists() && await out.length() > 0) return out;

        final uri = Uri.parse(url);
        final res = await http.get(uri).timeout(const Duration(seconds: 60));
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw Exception('Download failed (${res.statusCode}) for $key');
        }
        await out.writeAsBytes(res.bodyBytes, flush: true);
        return out;
      } catch (e) {
        _jobs.remove(jobKey);
        rethrow;
      }
    });
  }

  static Future<bool> isCached(String key, String ext) async {
    final f = await fileFor(key, ext);
    return f.existsSync() && f.lengthSync() > 0;
  }
}
