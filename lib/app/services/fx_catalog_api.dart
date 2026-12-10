import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../core/constants/remote_asset_apis.dart';
import '../models/video_reveal_anim.dart';
import 'firebase_bootstrap.dart';
import 'remote_media_cache.dart';

/// Loads Animation FX from Firestore collections [RemoteAssetApis.fxInCollection]
/// and [RemoteAssetApis.fxOutCollection] (separate In / Out lists).
///
/// Local fallback: In `fx_01`–`fx_05`, Out `fx_out_01`–`fx_out_05`.
/// Select → download video from document URLs into app cache.
class FxCatalogApi {
  FxCatalogApi._();

  static List<VideoRevealAnim> remoteIn = [];
  static List<VideoRevealAnim> remoteOut = [];
  static bool loadedIn = false;
  static bool loadedOut = false;
  static String? lastInError;
  static String? lastOutError;

  static bool get loaded => loadedIn && loadedOut;
  static String? get lastError {
    final parts = <String>[
      if (lastInError != null) 'In: $lastInError',
      if (lastOutError != null) 'Out: $lastOutError',
    ];
    return parts.isEmpty ? null : parts.join(' | ');
  }

  static List<VideoRevealAnim> get inCatalog => [
        ...VideoRevealAnim.localCatalog,
        ...remoteIn,
      ];

  static List<VideoRevealAnim> get outCatalog => [
        ...VideoRevealAnim.localOutCatalog,
        ...remoteOut,
      ];

  static VideoRevealAnim? byId(String? id) {
    if (id == null) return null;
    for (final a in inCatalog) {
      if (a.id == id) return a;
    }
    for (final a in outCatalog) {
      if (a.id == id) return a;
    }
    return null;
  }

  static Future<void> refresh({bool force = false}) async {
    await Future.wait([
      refreshIn(force: force),
      refreshOut(force: force),
    ]);
  }

  static Future<void> refreshIn({bool force = false}) async {
    if (loadedIn && !force) return;
    lastInError = null;
    try {
      remoteIn = await _fetchCollection(
        collection: RemoteAssetApis.fxInCollection,
        localIds: VideoRevealAnim.localCatalog.map((e) => e.id).toSet(),
      );
      loadedIn = true;
    } catch (e, st) {
      lastInError = '$e';
      debugPrint('FxCatalogApi.refreshIn failed: $e\n$st');
      loadedIn = true;
    }
  }

  static Future<void> refreshOut({bool force = false}) async {
    if (loadedOut && !force) return;
    lastOutError = null;
    try {
      remoteOut = await _fetchCollection(
        collection: RemoteAssetApis.fxOutCollection,
        localIds: VideoRevealAnim.localOutCatalog.map((e) => e.id).toSet(),
      );
      loadedOut = true;
    } catch (e, st) {
      lastOutError = '$e';
      debugPrint('FxCatalogApi.refreshOut failed: $e\n$st');
      loadedOut = true;
    }
  }

  static Future<List<VideoRevealAnim>> _fetchCollection({
    required String collection,
    required Set<String> localIds,
  }) async {
    if (!FirebaseBootstrap.isReady) {
      throw Exception('Firebase not ready');
    }
    final snap = await FirebaseFirestore.instance
        .collection(collection)
        .get()
        .timeout(const Duration(seconds: 20));

    final rows = <({int order, VideoRevealAnim anim})>[];
    for (final doc in snap.docs) {
      final data = doc.data();
      if (data['enabled'] == false) continue;
      final id = (data['id'] as String?)?.trim().isNotEmpty == true
          ? '${data['id']}'.trim()
          : doc.id;
      if (id.isEmpty || localIds.contains(id)) continue;
      final colorUrl = '${data['colorUrl'] ?? ''}'.trim();
      final alphaUrl = '${data['alphaUrl'] ?? ''}'.trim();
      if (colorUrl.isEmpty || alphaUrl.isEmpty) continue;
      final thumbUrl = '${data['thumbUrl'] ?? ''}'.trim();
      final order = (data['order'] as num?)?.toInt() ?? 999;
      rows.add((
        order: order,
        anim: VideoRevealAnim(
          id: id,
          name: '${data['name'] ?? id}',
          assetPath: '',
          thumbPath: thumbUrl,
          durationSec: (data['durationSec'] as num?)?.toDouble() ?? 2.2,
          alphaMatteAssetPath: null,
          isRemote: true,
          remoteColorUrl: colorUrl,
          remoteAlphaUrl: alphaUrl,
          remoteThumbUrl: thumbUrl.isEmpty ? null : thumbUrl,
        ),
      ));
    }
    rows.sort((a, b) => a.order.compareTo(b.order));
    return [for (final r in rows) r.anim];
  }

  /// Ensures color + alpha (and optional thumb) are on disk for a remote FX.
  static Future<VideoRevealAnim> ensureLocalFiles(VideoRevealAnim anim) async {
    if (!anim.isRemote) return anim;
    final colorUrl = anim.remoteColorUrl;
    final alphaUrl = anim.remoteAlphaUrl;
    if (colorUrl == null || colorUrl.isEmpty) {
      throw Exception('Remote FX ${anim.id} missing colorUrl');
    }
    if (alphaUrl == null || alphaUrl.isEmpty) {
      throw Exception('Remote FX ${anim.id} missing alphaUrl');
    }
    final color = await RemoteMediaCache.ensureDownloaded(
      key: '${anim.id}_color${_urlVersionTag(colorUrl)}',
      url: colorUrl,
      ext: 'mp4',
    );
    final alpha = await RemoteMediaCache.ensureDownloaded(
      key: '${anim.id}_alpha${_urlVersionTag(alphaUrl)}',
      url: alphaUrl,
      ext: 'mp4',
    );
    String thumbPath = anim.thumbPath;
    final thumbUrl = anim.remoteThumbUrl;
    if (thumbUrl != null && thumbUrl.isNotEmpty) {
      final thumb = await RemoteMediaCache.ensureDownloaded(
        key: '${anim.id}_thumb${_urlVersionTag(thumbUrl)}',
        url: thumbUrl,
        ext: pExt(thumbUrl) ?? 'png',
      );
      thumbPath = thumb.path;
    }
    return anim.copyWithResolved(
      assetPath: color.path,
      alphaMatteAssetPath: alpha.path,
      thumbPath: thumbPath,
    );
  }

  /// `?v=2` on a URL → `_v2` in the cache key, so re-uploaded files refresh.
  static String _urlVersionTag(String url) {
    final v = Uri.tryParse(url)?.queryParameters['v'];
    return (v == null || v.isEmpty) ? '' : '_v$v';
  }

  static String? pExt(String url) {
    final path = Uri.tryParse(url)?.path ?? url;
    final i = path.lastIndexOf('.');
    if (i < 0 || i == path.length - 1) return null;
    return path.substring(i + 1).split('?').first.toLowerCase();
  }
}
