import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../firebase_options.dart';
import '../core/constants/remote_asset_apis.dart';
import 'firebase_bootstrap.dart';
import 'remote_media_cache.dart';

class EmojiItem {
  const EmojiItem(this.id, this.name, this.packUrl, {this.base});
  final String id, name, packUrl;
  final String? base;
}

class EmojiSection {
  const EmojiSection(this.id, this.name, this.items);
  final String id, name;
  final List<EmojiItem> items;
}

class EmojiCatalog {
  EmojiCatalog(this.sections) {
    for (final section in sections) {
      for (final item in section.items) {
        byId[item.id] = item;
        if (item.base case final base?) {
          variants.putIfAbsent(base, () => []).add(item);
        }
      }
    }
  }

  final List<EmojiSection> sections;
  final byId = <String, EmojiItem>{};
  final variants = <String, List<EmojiItem>>{};

  List<EmojiItem> search(String query) {
    final normalized = query.trim().toLowerCase();
    final terms = normalized.split(RegExp(r'\s+'));
    final includeTones = normalized.contains('tone');
    return [
      for (final item in byId.values)
        if (item.id == query ||
            ((item.base == null || includeTones) &&
                terms.every(item.name.toLowerCase().contains)))
          item,
    ];
  }
}

abstract final class EmojiCatalogApi {
  static const _collection = RemoteAssetApis.emojisCollection;

  static Stream<EmojiCatalog> watch() async* {
    if (!FirebaseBootstrap.isReady) {
      // Same public collection on targets with no native Firebase config.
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

  static EmojiCatalog parse(Map<String, Map<String, dynamic>> docs) {
    final sections = <({num order, EmojiSection section})>[];
    final seen = <String>{};
    for (final doc in docs.entries) {
      final fields = doc.value;
      final packs = fields['packs'];
      final name = fields['name'];
      if (fields['enabled'] == false ||
          packs is! List ||
          name is! String ||
          name.trim().isEmpty) {
        continue;
      }
      final items = <EmojiItem>[];
      for (final pack in packs.whereType<Map>()) {
        final url = pack['url'];
        final entries = pack['items'];
        if (url is! String || entries is! List) continue;
        final uri = Uri.tryParse(url);
        if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) continue;
        for (final row in entries.whereType<Map>()) {
          final id = row['id'];
          final label = row['name'];
          final base = row['base'];
          if (row['enabled'] == false ||
              id is! String ||
              id.isEmpty ||
              label is! String ||
              label.isEmpty ||
              !seen.add(id)) {
            continue;
          }
          items.add(
            EmojiItem(id, label, url, base: base is String ? base : null),
          );
        }
      }
      if (items.isEmpty) continue;
      final order = fields['order'];
      sections.add((
        order: order is num ? order : double.infinity,
        section: EmojiSection(doc.key, name, items),
      ));
    }
    sections.sort((a, b) {
      final order = a.order.compareTo(b.order);
      return order == 0 ? a.section.id.compareTo(b.section.id) : order;
    });
    return EmojiCatalog([for (final row in sections) row.section]);
  }

  // Decode Firestore REST values into the same types used by the SDK.
  static dynamic _value(Map value) {
    if (value['mapValue'] case final Map map) {
      final fields = map['fields'] as Map? ?? const {};
      return <String, dynamic>{
        for (final field in fields.entries)
          field.key as String: _value(field.value),
      };
    }
    if (value['arrayValue'] case final Map array) {
      return [for (final v in array['values'] ?? const []) _value(v)];
    }
    if (value['integerValue'] case final String number) {
      return int.tryParse(number);
    }
    return value['stringValue'] ??
        value['booleanValue'] ??
        value['doubleValue'];
  }

  static Future<EmojiCatalog> _fetchPublic() async {
    const project = DefaultFirebaseOptions.android;
    final docs = <String, Map<String, dynamic>>{};
    String? next;
    do {
      final uri = Uri.https(
        'firestore.googleapis.com',
        '/v1/projects/${project.projectId}/databases/(default)/documents/$_collection',
        {'pageSize': '30', 'pageToken': ?next},
      );
      final response = await http.get(uri).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw HttpException('Emoji catalog HTTP ${response.statusCode}');
      }
      final page = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      for (final doc in page['documents'] ?? const []) {
        docs[(doc['name'] as String).split('/').last] = _value({
          'mapValue': doc,
        });
      }
      next = page['nextPageToken'];
    } while (next != null && next.isNotEmpty);
    return parse(docs);
  }
}

/// Each pack holds up to 48 PNGs. Coalesce concurrent tile requests and
/// retain a small working set while scrolling. The disk cache survives closing.
class EmojiPackCache {
  final _packs = <String, Future<Map<String, Uint8List>>>{};

  Future<Uint8List> image(EmojiItem item) async {
    final url = item.packUrl;
    final pack = _packs.remove(url) ?? _load(url);
    _packs[url] = pack;
    if (_packs.length > 8) _packs.remove(_packs.keys.first);
    try {
      final bytes = (await pack)[item.id];
      if (bytes == null) throw const FormatException('Missing emoji');
      return bytes;
    } catch (_) {
      if (identical(_packs[url], pack)) _packs.remove(url);
      rethrow;
    }
  }

  Future<Map<String, Uint8List>> _load(String url) async {
    final file = await RemoteMediaCache.ensureDownloaded(
      key: 'emoji_${sha256.convert(utf8.encode(url))}',
      url: url,
      ext: 'json',
    );
    try {
      final images =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      return images.map(
        (key, value) => MapEntry(key, base64Decode(value as String)),
      );
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }
}
