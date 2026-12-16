import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'firebase_bootstrap.dart';

class TransitionCatalogApi {
  static List<OverlayEffect> remote = [];

  static Future<void> refresh() async {
    if (!FirebaseBootstrap.isReady) return;
    try {
      final snap = await FirebaseFirestore.instance
          .collection('transition')
          .get()
          .timeout(const Duration(seconds: 15));
      final docs = snap.docs.toList()
        ..sort((a, b) {
          final x = a.data()['order'], y = b.data()['order'];
          final order = (x is num ? x : 999).compareTo(y is num ? y : 999);
          return order == 0 ? a.id.compareTo(b.id) : order;
        });
      remote = [
        for (final doc in docs)
          if (doc.data()['enabled'] != false &&
              doc.data()['videoUrl'] is String &&
              Uri.tryParse(doc.data()['videoUrl'])?.scheme == 'https')
            OverlayEffect(
              id: 'remote_cut_${doc.id}',
              name: '${doc.data()['name'] ?? doc.id}',
              assetPath: '',
              thumbPath: '${doc.data()['thumbUrl'] ?? ''}',
              isRemote: true,
              remoteVideoUrl: doc.data()['videoUrl'],
              remoteMatteUrl: doc.data()['matteUrl'] is String
                  ? doc.data()['matteUrl']
                  : null,
              remoteThumbUrl: doc.data()['thumbUrl'] is String
                  ? doc.data()['thumbUrl']
                  : null,
            ),
      ];
    } catch (error) {
      debugPrint('Transition catalog unavailable: $error');
    }
  }
}
