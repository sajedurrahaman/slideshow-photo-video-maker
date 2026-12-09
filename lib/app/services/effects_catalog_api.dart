import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../core/constants/remote_asset_apis.dart';
import '../models/models.dart';
import 'firebase_bootstrap.dart';
import 'remote_media_cache.dart';

/// Loads overlay Effects from Firestore [RemoteAssetApis.effectsCollection].
///
/// Local fallback: `effect_01`–`effect_05`.
/// Select → download video from document `videoUrl`.
class EffectsCatalogApi {
  EffectsCatalogApi._();

  static List<OverlayEffect> remote = [];
  static bool loaded = false;
  static String? lastError;

  static List<OverlayEffect> get all {
    final local = OverlayEffect.localFallback;
    final localIds = local.map((e) => e.id).toSet();
    return [
      ...local,
      ...remote.where((e) => !localIds.contains(e.id)),
    ];
  }

  static OverlayEffect? byId(String? id) {
    if (id == null) return null;
    for (final e in all) {
      if (e.id == id) return e;
    }
    return null;
  }

  static Future<void> refresh({bool force = false}) async {
    if (loaded && !force) return;
    lastError = null;
    try {
      if (!FirebaseBootstrap.isReady) {
        throw Exception('Firebase not ready');
      }
      final snap = await FirebaseFirestore.instance
          .collection(RemoteAssetApis.effectsCollection)
          .get()
          .timeout(const Duration(seconds: 20));

      final localIds = OverlayEffect.localFallback.map((e) => e.id).toSet();
      final rows = <({int order, OverlayEffect effect})>[];
      for (final doc in snap.docs) {
        final data = doc.data();
        if (data['enabled'] == false) continue;
        final id = (data['id'] as String?)?.trim().isNotEmpty == true
            ? '${data['id']}'.trim()
            : doc.id;
        if (id.isEmpty || localIds.contains(id)) continue;
        final videoUrl = '${data['videoUrl'] ?? ''}'.trim();
        if (videoUrl.isEmpty) continue;
        final thumbUrl = '${data['thumbUrl'] ?? ''}'.trim();
        final blendRaw = '${data['blend'] ?? 'screen'}'.toLowerCase();
        final blend = blendRaw.contains('chroma')
            ? OverlayBlendMode.chromaGreen
            : OverlayBlendMode.screen;
        final order = (data['order'] as num?)?.toInt() ?? 999;
        rows.add((
          order: order,
          effect: OverlayEffect(
            id: id,
            name: '${data['name'] ?? id}',
            assetPath: '',
            thumbPath: thumbUrl,
            blend: blend,
            isRemote: true,
            remoteVideoUrl: videoUrl,
            remoteThumbUrl: thumbUrl.isEmpty ? null : thumbUrl,
          ),
        ));
      }
      rows.sort((a, b) => a.order.compareTo(b.order));
      remote = [for (final r in rows) r.effect];
      loaded = true;
    } catch (e, st) {
      lastError = '$e';
      debugPrint('EffectsCatalogApi.refresh failed: $e\n$st');
      loaded = true;
    }
  }

  static Future<OverlayEffect> ensureLocalFiles(OverlayEffect effect) async {
    if (!effect.isRemote) return effect;
    final videoUrl = effect.remoteVideoUrl;
    if (videoUrl == null || videoUrl.isEmpty) {
      throw Exception('Remote effect ${effect.id} missing videoUrl');
    }
    final vTag = _urlTag(videoUrl);
    final video = await RemoteMediaCache.ensureDownloaded(
      key: '${effect.id}_video$vTag',
      url: videoUrl,
      ext: _ext(videoUrl) ?? 'webm',
    );
    var thumbPath = effect.thumbPath;
    final thumbUrl = effect.remoteThumbUrl;
    if (thumbUrl != null && thumbUrl.isNotEmpty) {
      final tTag = _urlTag(thumbUrl);
      final thumb = await RemoteMediaCache.ensureDownloaded(
        key: '${effect.id}_thumb$tTag',
        url: thumbUrl,
        ext: _ext(thumbUrl) ?? 'jpg',
      );
      thumbPath = thumb.path;
    }
    return effect.copyWithResolved(
      assetPath: video.path,
      thumbPath: thumbPath,
    );
  }

  static String _urlTag(String url) {
    final q = Uri.tryParse(url)?.queryParameters['v'];
    if (q == null || q.isEmpty) return '';
    return '_v$q';
  }

  static String? _ext(String url) {
    final path = Uri.tryParse(url)?.path ?? url;
    final i = path.lastIndexOf('.');
    if (i < 0 || i == path.length - 1) return null;
    return path.substring(i + 1).split('?').first.toLowerCase();
  }
}
