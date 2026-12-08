/// CapCut-style opening reveal overlays (applied at clip start).
class VideoRevealAnim {
  const VideoRevealAnim({
    required this.id,
    required this.name,
    required this.assetPath,
    required this.thumbPath,
    required this.durationSec,
    this.portalReveal = false,
    this.alphaMatteAssetPath,
    this.isRemote = false,
    this.remoteColorUrl,
    this.remoteAlphaUrl,
    this.remoteThumbUrl,
  });

  final String id;
  final String name;
  final String assetPath;
  final String thumbPath;
  final double durationSec;

  /// Legacy flag (unused — all In FX use color + alpha matte like Leaf Reveal).
  final bool portalReveal;

  /// Grayscale alpha matte paired with [assetPath] (Leaf Reveal pattern).
  final String? alphaMatteAssetPath;

  /// When true, [assetPath]/alpha/thumb are filled after download from API.
  final bool isRemote;
  final String? remoteColorUrl;
  final String? remoteAlphaUrl;
  final String? remoteThumbUrl;

  bool get isBundledAsset =>
      !isRemote && assetPath.startsWith('assets/');

  VideoRevealAnim copyWithResolved({
    required String assetPath,
    required String? alphaMatteAssetPath,
    required String thumbPath,
  }) {
    return VideoRevealAnim(
      id: id,
      name: name,
      assetPath: assetPath,
      thumbPath: thumbPath,
      durationSec: durationSec,
      portalReveal: portalReveal,
      alphaMatteAssetPath: alphaMatteAssetPath,
      isRemote: isRemote,
      remoteColorUrl: remoteColorUrl,
      remoteAlphaUrl: remoteAlphaUrl,
      remoteThumbUrl: remoteThumbUrl,
    );
  }

  /// Bundled fallback In FX (first 5) — always available offline.
  static const localCatalog = <VideoRevealAnim>[
    VideoRevealAnim(
      id: 'fx_01',
      name: 'Leaf Reveal',
      assetPath: 'assets/animations/fx_01_leaf_reveal.mp4',
      alphaMatteAssetPath: 'assets/animations/fx_01_leaf_reveal_alpha.mp4',
      thumbPath: 'assets/animations/fx_01_leaf_reveal_thumb.png',
      durationSec: 2.0,
    ),
    VideoRevealAnim(
      id: 'fx_02',
      name: 'Portal Burst',
      assetPath: 'assets/animations/fx_02_portal_burst.mp4',
      alphaMatteAssetPath: 'assets/animations/fx_02_portal_burst_alpha.mp4',
      thumbPath: 'assets/animations/fx_02_portal_burst_thumb.jpg',
      portalReveal: true,
      durationSec: 2.4,
    ),
    VideoRevealAnim(
      id: 'fx_03',
      name: 'Balloon Rise',
      assetPath: 'assets/animations/fx_03_balloon_rise.mp4',
      alphaMatteAssetPath: 'assets/animations/fx_03_balloon_rise_alpha.mp4',
      thumbPath: 'assets/animations/fx_03_balloon_rise_thumb.png',
      durationSec: 2.2,
    ),
    VideoRevealAnim(
      id: 'fx_04',
      name: 'Dollar Rain',
      assetPath: 'assets/animations/fx_04_dollar_rain.mp4',
      alphaMatteAssetPath: 'assets/animations/fx_04_dollar_rain_alpha.mp4',
      thumbPath: 'assets/animations/fx_04_dollar_rain_thumb.png',
      durationSec: 2.2,
    ),
    VideoRevealAnim(
      id: 'fx_05',
      name: 'Red Curtain',
      assetPath: 'assets/animations/fx_05_red_curtain.mp4',
      alphaMatteAssetPath: 'assets/animations/fx_05_red_curtain_alpha.mp4',
      thumbPath: 'assets/animations/fx_05_red_curtain_thumb.png',
      durationSec: 2.6,
    ),
  ];

  /// Bundled Out FX fallback (first 5). Extra Out items come from Firestore `fx_out`.
  static const localOutCatalog = <VideoRevealAnim>[
    VideoRevealAnim(
      id: 'fx_out_01',
      name: 'Glitch Static',
      assetPath: 'assets/animations/fx_out_01_glitch_static.mp4',
      alphaMatteAssetPath:
          'assets/animations/fx_out_01_glitch_static_alpha.mp4',
      thumbPath: 'assets/animations/fx_out_01_glitch_static_thumb.png',
      durationSec: 2.0,
    ),
    VideoRevealAnim(
      id: 'fx_out_02',
      name: 'Valentine',
      assetPath: 'assets/animations/fx_out_02_valentine.mp4',
      alphaMatteAssetPath: 'assets/animations/fx_out_02_valentine_alpha.mp4',
      thumbPath: 'assets/animations/fx_out_02_valentine_thumb.png',
      durationSec: 2.0,
    ),
    VideoRevealAnim(
      id: 'fx_out_03',
      name: 'New Year',
      assetPath: 'assets/animations/fx_out_03_new_year.mp4',
      alphaMatteAssetPath: 'assets/animations/fx_out_03_new_year_alpha.mp4',
      thumbPath: 'assets/animations/fx_out_03_new_year_thumb.png',
      durationSec: 2.0,
    ),
    VideoRevealAnim(
      id: 'fx_out_04',
      name: 'Leaf Cover',
      assetPath: 'assets/animations/fx_out_04_leaf_cover.mp4',
      alphaMatteAssetPath: 'assets/animations/fx_out_04_leaf_cover_alpha.mp4',
      thumbPath: 'assets/animations/fx_out_04_leaf_cover_thumb.png',
      durationSec: 2.0,
    ),
    VideoRevealAnim(
      id: 'fx_out_05',
      name: 'Ink Splash',
      assetPath: 'assets/animations/fx_out_05_ink_splash.mp4',
      alphaMatteAssetPath: 'assets/animations/fx_out_05_ink_splash_alpha.mp4',
      thumbPath: 'assets/animations/fx_out_05_ink_splash_thumb.png',
      durationSec: 2.2,
    ),
  ];

  /// Offline local lists only. Prefer [FxCatalogApi.inCatalog]/[outCatalog] in UI.
  static List<VideoRevealAnim> get catalog => localCatalog;
  static List<VideoRevealAnim> get outCatalog => localOutCatalog;

  static VideoRevealAnim? byId(String? id) {
    if (id == null) return null;
    for (final a in localCatalog) {
      if (a.id == id) return a;
    }
    for (final a in localOutCatalog) {
      if (a.id == id) return a;
    }
    return null;
  }
}

