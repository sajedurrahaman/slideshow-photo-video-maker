import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../firebase_options.dart';
import '../core/constants/remote_asset_apis.dart';
import 'firebase_bootstrap.dart';
import 'remote_media_cache.dart';

enum StickerCategory {
  animals('Cute Animals'),
  love('Love & Hearts'),
  funny('Funny Expressions'),
  birthday('Birthday & Celebration'),
  nature('Flowers & Nature'),
  aesthetic('Neon & Aesthetic'),
  text('Decorative Text');

  const StickerCategory(this.label);
  final String label;

  static StickerCategory? parse(dynamic value) {
    if (value is! String) return null;
    final name = value.trim().toLowerCase();
    return values.where((item) => item.label.toLowerCase() == name).firstOrNull;
  }
}

class RemoteSticker {
  const RemoteSticker({
    required this.id,
    required this.name,
    required this.imageUrl,
    required this.thumbUrl,
    required this.order,
    this.category,
  });

  final String id;
  final String name;
  final String imageUrl;
  final String thumbUrl;
  final num order;
  final StickerCategory? category;

  Future<File> download({bool thumbnail = false}) {
    final url = thumbnail ? thumbUrl : imageUrl;
    return RemoteMediaCache.ensureDownloaded(
      key: 'sticker_${sha256.convert(utf8.encode(url))}',
      url: url,
      ext: 'png',
    );
  }
}

abstract final class StickerCatalogApi {
  static const _collection = RemoteAssetApis.stickersCollection;

  static Stream<List<RemoteSticker>> watch() async* {
    if (!FirebaseBootstrap.isReady) {
      // The iOS target still has placeholder SDK options. This collection
      // allows public reads, so the same documents are available over HTTPS.
      yield await _fetchPublic();
      return;
    }
    yield* FirebaseFirestore.instance
        .collection(_collection)
        .snapshots()
        .map(
          (snapshot) =>
              parse({for (final doc in snapshot.docs) doc.id: doc.data()}),
        );
  }

  static List<RemoteSticker> parse(Map<String, Map<String, dynamic>> docs) {
    String? httpsUrl(dynamic value) {
      if (value is! String) return null;
      final uri = Uri.tryParse(value.trim());
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
      return value.trim();
    }

    final stickers = <RemoteSticker>[];
    for (final MapEntry(key: id, value: fields) in docs.entries) {
      if (fields['enabled'] != null && fields['enabled'] != true) continue;
      final image = httpsUrl(fields['imageUrl']);
      if (image == null) continue;
      final name = fields['name'];
      final order = fields['order'];
      stickers.add(
        RemoteSticker(
          id: id,
          name: name is String && name.trim().isNotEmpty ? name.trim() : id,
          imageUrl: image,
          thumbUrl: httpsUrl(fields['thumbUrl']) ?? image,
          category: StickerCategory.parse(fields['category']),
          order: order is num && order.isFinite ? order : double.infinity,
        ),
      );
    }
    stickers.sort((a, b) {
      final order = a.order.compareTo(b.order);
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
    return stickers;
  }

  static Future<List<RemoteSticker>> _fetchPublic() async {
    const project = DefaultFirebaseOptions.android;
    final docs = <String, Map<String, dynamic>>{};
    String? next;
    do {
      final uri = Uri.https(
        'firestore.googleapis.com',
        '/v1/projects/${project.projectId}/databases/(default)/documents/$_collection',
        {'pageSize': '100', 'pageToken': ?next},
      );
      final response = await http.get(uri).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw HttpException('Sticker catalog HTTP ${response.statusCode}');
      }
      final page = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      for (final doc in page['documents'] ?? const []) {
        final fields = doc['fields'] as Map? ?? const {};
        docs[(doc['name'] as String).split('/').last] = {
          'name': fields['name']?['stringValue'],
          'category': fields['category']?['stringValue'],
          'imageUrl': fields['imageUrl']?['stringValue'],
          'thumbUrl': fields['thumbUrl']?['stringValue'],
          'enabled': fields['enabled']?['booleanValue'],
          'order':
              fields['order']?['doubleValue'] ??
              int.tryParse(fields['order']?['integerValue'] ?? ''),
        };
      }
      next = page['nextPageToken'];
    } while (next != null && next.isNotEmpty);
    return parse(docs);
  }
}
