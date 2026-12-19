import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';
import 'package:path_provider/path_provider.dart';
import 'package:image/image.dart' as img;

import '../core/constants/app_constants.dart';
import '../models/models.dart';
import '../models/video_grade.dart';
import 'effect_overlay_service.dart';
import 'effects_catalog_api.dart';
import 'frame_compositor.dart';
import 'photo_animation_engine.dart';
import 'text_overlay_host.dart';
import 'transition_engine.dart';

class _PreparedPhotoLayers {
  const _PreparedPhotoLayers({
    required this.composed,
    required this.background,
    required this.subject,
    required this.subjectDx,
    required this.subjectDy,
  });

  final img.Image composed;
  final img.Image background;
  final img.Image subject;
  final int subjectDx;
  final int subjectDy;
}

Map<String, Object> _preparePhotoInWorker(Map<String, Object> args) {
  final decoded = img.decodeImage(args['bytes'] as Uint8List);
  if (decoded == null) throw const FormatException('Unsupported image file');

  final outW = args['width'] as int;
  final outH = args['height'] as int;
  // Cap source before filter/crop — full 12MP + blur was OOM/ANR on check.
  final maxSide = math.max(outW, outH) * 2;
  var source = decoded;
  final longest = math.max(source.width, source.height);
  if (longest > maxSide && maxSide > 0) {
    final scale = maxSide / longest;
    source = img.copyResize(
      source,
      width: math.max(1, (source.width * scale).round()),
      height: math.max(1, (source.height * scale).round()),
      interpolation: img.Interpolation.average,
    );
  }

  final filter = PhotoFilterPreset.values[args['filter'] as int];
  var filtered = FrameCompositor.applyFilter(source, filter);
  final gradeMatrix = (args['videoGradeMatrix'] as List?)
      ?.whereType<num>()
      .map((value) => value.toDouble())
      .toList();
  if (gradeMatrix != null && gradeMatrix.length == 20) {
    filtered = FrameCompositor.applyColorMatrix(filtered, gradeMatrix);
  }
  final cropLeft = (args['cropLeft'] as num?)?.toDouble() ?? 0;
  final cropTop = (args['cropTop'] as num?)?.toDouble() ?? 0;
  final cropWidthN = (args['cropWidth'] as num?)?.toDouble() ?? 1;
  final cropHeightN = (args['cropHeight'] as num?)?.toDouble() ?? 1;
  final hasRect =
      cropLeft < -0.001 ||
      cropTop < -0.001 ||
      cropLeft + cropWidthN > 1.001 ||
      cropTop + cropHeightN > 1.001 ||
      cropWidthN < 0.999 ||
      cropHeightN < 0.999;
  final cropDegrees = (args['cropDegrees'] as num?)?.toDouble() ?? 0;
  if (cropDegrees.abs() > 0.05 || hasRect) {
    final srcW = filtered.width.toDouble();
    final srcH = filtered.height.toDouble();
    final outW = (cropWidthN * srcW).round().clamp(1, 8000);
    final outH = (cropHeightN * srcH).round().clamp(1, 8000);
    final rad = cropDegrees.abs() * math.pi / 180;
    final cosA = math.cos(rad);
    final sinA = math.sin(rad);
    final cover = math.max(
      (srcW * cosA + srcH * sinA) / srcW,
      (srcW * sinA + srcH * cosA) / srcH,
    );
    final zoom = math.max(cropWidthN, cropHeightN);
    final scale = cover * (zoom > 1.001 ? zoom : 1);
    var picture = filtered;
    if (scale > 1.01) {
      picture = img.copyResize(
        picture,
        width: (srcW * scale).round(),
        height: (srcH * scale).round(),
        interpolation: img.Interpolation.linear,
      );
    }
    if (cropDegrees.abs() > 0.05) {
      if (picture.numChannels < 4) {
        picture = picture.convert(numChannels: 4);
      }
      picture = img.copyRotate(
        picture,
        angle: cropDegrees,
        interpolation: img.Interpolation.linear,
      );
    }
    final centerX = zoom > 1.001 ? outW / 2 : -cropLeft * srcW + srcW / 2;
    final centerY = zoom > 1.001 ? outH / 2 : -cropTop * srcH + srcH / 2;
    final canvas = img.Image(width: outW, height: outH, numChannels: 4);
    img.fill(canvas, color: img.ColorRgba8(0, 0, 0, 255));
    img.compositeImage(
      canvas,
      picture,
      dstX: (centerX - picture.width / 2).round(),
      dstY: (centerY - picture.height / 2).round(),
      dstW: picture.width,
      dstH: picture.height,
    );
    filtered = canvas;
  } else {
    final cropAspectRatio = args['cropAspectRatio'] as double;
    if (cropAspectRatio > 0) {
      final sourceAspectRatio = filtered.width / filtered.height;
      var cropWidth = filtered.width;
      var cropHeight = filtered.height;
      if (sourceAspectRatio > cropAspectRatio) {
        cropWidth = (filtered.height * cropAspectRatio).round();
      } else {
        cropHeight = (filtered.width / cropAspectRatio).round();
      }
      filtered = img.copyCrop(
        filtered,
        x: (filtered.width - cropWidth) ~/ 2,
        y: (filtered.height - cropHeight) ~/ 2,
        width: cropWidth,
        height: cropHeight,
      );
    }
  }
  if (args['mirrored'] as bool) img.flipHorizontal(filtered);
  if (args['flipped'] as bool) img.flipVertical(filtered);
  final rotationQuarterTurns = args['rotationQuarterTurns'] as int;
  if (rotationQuarterTurns != 0) {
    filtered = img.copyRotate(
      filtered,
      angle: rotationQuarterTurns * 90,
      interpolation: img.Interpolation.linear,
    );
  }

  final blurLevel = args['backgroundBlurLevel'] as int?;
  // Match live _blurFill (BoxFit.cover) — stretch-to-fit left black bars
  // when the plate aspect differs from the canvas.
  final blurPlate = blurLevel != null
      ? TransitionEngine.coverCrop(filtered, outW, outH)
      : null;
  final layers = FrameCompositor.placeOnCanvasLayers(
    src: filtered,
    w: outW,
    h: outH,
    bgArgb: args['photoBackground'] as int,
    blurPlate: blurPlate,
    blurLevel: blurLevel ?? 0,
  );
  return {
    'composed': Uint8List.fromList(img.encodeJpg(layers.composed, quality: 90)),
    'background': Uint8List.fromList(
      img.encodeJpg(layers.background, quality: 90),
    ),
    'subject': Uint8List.fromList(img.encodePng(layers.subject)),
    'subjectDx': layers.dx,
    'subjectDy': layers.dy,
  };
}

Map<String, Object> _transitionImageWorkerData(img.Image source) {
  var image = source;
  if (image.hasPalette ||
      image.format != img.Format.uint8 ||
      image.numChannels < 3) {
    image = image.convert(format: img.Format.uint8, numChannels: 4);
  }
  return {
    'bytes': image.toUint8List(),
    'width': image.width,
    'height': image.height,
    'channels': image.numChannels,
    'rowStride': image.rowStride,
  };
}

Map<String, Object> _renderTransitionBatchInWorker(Map<String, Object> args) {
  img.Image decodeWorkerImage(Map<String, Object> data) {
    final bytes = data['bytes'] as Uint8List;
    return img.Image.fromBytes(
      width: data['width'] as int,
      height: data['height'] as int,
      bytes: bytes.buffer,
      bytesOffset: bytes.offsetInBytes,
      numChannels: data['channels'] as int,
      rowStride: data['rowStride'] as int,
    );
  }

  final sourceData = (args['fromFrames'] as List).cast<Map<String, Object>>();
  final sources = sourceData.map(decodeWorkerImage).toList(growable: false);
  final target = decodeWorkerImage(args['toImage'] as Map<String, Object>);
  final type = SlideTransitionType.values[args['type'] as int];
  final frameCount = args['frameCount'] as int;
  final rendered = <Uint8List>[];

  for (var frameIndex = 0; frameIndex < frameCount; frameIndex++) {
    final from = sources.length == 1 ? sources.first : sources[frameIndex];
    final frame = TransitionEngine.apply(
      from: from,
      to: target,
      type: type,
      progress: (frameIndex + 1) / frameCount,
      gridCols: args['gridCols'] as int,
      gridRows: args['gridRows'] as int,
      reverseDiagonal: args['reverseDiagonal'] as bool,
      topToBottom: args['topToBottom'] as bool,
      pivotNx: args['pivotNx'] as double,
      pivotNy: args['pivotNy'] as double,
    );
    rendered.add(TransitionEngine.encodePreviewFrame(frame));
  }
  return {'frames': rendered};
}

class SlideshowProject extends ChangeNotifier implements TextOverlayHost {
  final List<SlideshowPhoto> photos = [];
  SlideTheme selectedTheme = AppThemes.all.first;
  bool isEffectOverlayEnabled = false;

  /// Active particle/FX overlay clip (null when overlay is off).
  OverlayEffect? selectedOverlayEffect;
  OverlayEffect? startingRevealEffect;
  OverlayEffect? endingRevealEffect;
  double startingRevealDurationSec = 2;
  double endingRevealDurationSec = 2;

  /// Source trim of the overlay clip (seconds within the effect video).
  double overlayClipStartSec = 0;
  double? overlayClipEndSec;
  double? overlaySourceDurationSec;

  /// Where the effect sits on the video timeline (like music timelineStart/End).
  double overlayTimelineStartSec = 0;
  double? overlayTimelineEndSec;
  int? selectedPhotoIndex;
  SlideTransitionOption selectedSlideTransition =
      SlideTransitionOption.all.first;

  /// Per-cut overrides. Key is `leftPhotoId|rightPhotoId`.
  /// Empty means every cut uses [selectedSlideTransition].
  final Map<String, String> junctionTransitionIds = {};
  String? selectedFrameAsset;
  double slideDurationSec = AppConstants.defaultDurationSec;
  MusicTrack? music;
  final List<MusicTrack> splitMusicClips = [];

  List<MusicTrack> get allMusicClips => [
    if (music != null) music!,
    ...splitMusicClips,
  ];

  /// Adjacent split pieces from one source can be rendered as one input.
  MusicTrack? get mergedMusicForExport {
    final clips = allMusicClips;
    if (clips.isEmpty) return null;
    if (clips.length == 1) return clips.first;
    final ordered = [...clips]..sort((a, b) => a.timelineStartSec.compareTo(b.timelineStartSec));
    final first = ordered.first;
    final last = ordered.last;
    return first.copyWith(
      timelineEndSec: last.timelineEndSec,
      clearTimelineEnd: last.timelineEndSec == null,
      clipEndSec: last.clipEndSec,
      clearClipEnd: last.clipEndSec == null,
      fadeOut: last.fadeOut,
    );
  }

  /// Device imports shown under the Local music tab.
  final List<MusicTrack> localMusicTracks = [];
  AspectPreset aspectRatio = AspectPreset.square;
  ExportQuality exportQuality = ExportQuality.p720;
  int backgroundArgb = 0xFF000000;
  PhotoFilterPreset globalFilter = PhotoFilterPreset.original;
  VideoGrade videoGrade = const VideoGrade();
  TitleCard? startingCard;
  TitleCard? endingCard;
  @override
  final List<SlideOverlay> overlays = [];

  /// When set, back-save updates this draft instead of creating a new one.
  String? activeDraftId;

  bool isPlaying = false;
  bool isPreviewPlaying = false;

  /// True while building in-memory preview frames after transition select.
  bool isPreparingPreview = false;

  /// True when cache is ready — Play starts smooth playback immediately.
  bool isPreviewReady = false;
  bool isProcessing = false;
  double processProgress = 0;
  double previewPositionSec = 0;
  Uint8List? previewFrameBytes;
  int previewFrameIndex = 0;
  List<File> generatedFrames = [];

  /// Lightweight listeners — avoid rebuilding the whole editor every frame.
  final ValueNotifier<Uint8List?> previewFrameListenable =
      ValueNotifier<Uint8List?>(null);
  final ValueNotifier<double> previewPositionListenable = ValueNotifier<double>(
    0,
  );

  /// Photo under the playhead while the user scrubs a paused timeline
  /// before preview frames exist.
  final ValueNotifier<({int index, double fraction})?> scrubLive =
      ValueNotifier<({int index, double fraction})?>(null);

  /// In-memory preview frames (uncompressed BMP — no JPEG).
  final List<Uint8List> _previewMemoryFrames = [];

  /// Pristine default (None) hold timeline — never mutated by effect splices.
  final List<Uint8List> _previewBaseMemoryFrames = [];
  final List<img.Image?> _decodedPreview = [];
  final List<_PreparedPhotoLayers?> _decodedPreviewLayers = [];
  final List<String> _decodedPreviewKeys = [];
  final List<int> _previewSegmentCounts = [];
  String? _previewCacheKey;
  String? _previewBaseCacheKey;
  bool _isWarmingPreviewCache = false;
  Completer<void>? _defaultWarmCompleter;
  int _previewGeneration = 0;

  /// In-flight [preparePreviewFrames] — final Done joins this instead of restarting.
  Future<void>? _previewPrepareFuture;

  /// Bumped by [cancelExport] so in-flight frame bake stops and clears UI.
  int _exportGeneration = 0;

  Timer? _previewTimer;
  Timer? _transitionPreviewDebounce;
  Timer? _transitionDemoTimer;
  Timer? _preparingOverlayDelay;

  /// A→B TransitionEngine preview strips — reused across effect taps.
  /// After an effect is used, EVERY photo-pair strip for it stays cached.
  final LinkedHashMap<String, List<Uint8List>> _transitionStripCache =
      LinkedHashMap();

  /// ~8 effects × ~7 pairs (max photos) without evicting a just-used effect.
  static const int _transitionStripCacheMax = 64;
  final LinkedHashSet<String> _cachedEffectIds = LinkedHashSet();
  static const int _cachedEffectIdsMax = 10;

  /// Editor Play button — mixes selected music with the frame preview.
  AudioPlayer? _previewMusic;
  String? _previewMusicPath;

  void _setPreviewFrame(Uint8List? bytes, {bool syncLegacy = true}) {
    previewFrameListenable.value = bytes;
    if (syncLegacy) previewFrameBytes = bytes;
  }

  void _setPreviewPosition(double sec) {
    previewPositionSec = sec;
    previewPositionListenable.value = sec;
  }

  int get photoCount => photos.length;

  (int, int) get outputSize => aspectRatio.sizeForQuality(exportQuality);

  /// Editor preview size — default 480P; export uses [outputSize].
  (int, int) get previewSize => aspectRatio.sizeForQuality(ExportQuality.p480);

  double get previewFps =>
      (AppConstants.previewFramesPerTransition + AppConstants.holdFrames) /
      slideDurationSec;

  /// Export timeline FPS (keeps full [framesPerTransition] quality).
  double get exportFps =>
      (AppConstants.framesPerTransition + AppConstants.holdFrames) /
      slideDurationSec;

  int frameCountForDuration(double seconds) =>
      (seconds * previewFps).round().clamp(1, 10000);

  int exportFrameCountForDuration(double seconds) =>
      (seconds * exportFps).round().clamp(1, 10000);

  double _animSeconds(double seconds, double photoDuration) {
    final cap = photoDuration < 0.1 ? 0.1 : photoDuration;
    return seconds.clamp(0.1, cap);
  }

  int _animFrames(
    double seconds,
    double photoDuration, {
    bool forExport = false,
  }) {
    final sec = _animSeconds(seconds, photoDuration);
    return forExport
        ? exportFrameCountForDuration(sec)
        : frameCountForDuration(sec);
  }

  (int, int) _splitAnimFrames(
    SlideshowPhoto photo,
    int totalFrames, {
    bool forExport = false,
  }) {
    final hasIn = photo.animationIn != PhotoAnimationType.none;
    final hasOut = photo.animationOut != PhotoAnimationType.none;
    var inFrames = hasIn
        ? _animFrames(
            photo.animationInDurationSec,
            photo.durationSec,
            forExport: forExport,
          )
        : 0;
    var outFrames = hasOut
        ? _animFrames(
            photo.animationOutDurationSec,
            photo.durationSec,
            forExport: forExport,
          )
        : 0;
    if (inFrames > totalFrames) inFrames = totalFrames;
    if (outFrames > totalFrames - inFrames) {
      outFrames = totalFrames - inFrames;
    }
    return (inFrames, outFrames);
  }

  /// In motion occupies the opening frames. Out motion occupies the closing frames.
  img.Image _animatePhotoFrame({
    required img.Image source,
    required SlideshowPhoto photo,
    required int frameIndex,
    required int totalFrames,
    required int inFrames,
    required int outFrames,
    required int background,
    _PreparedPhotoLayers? layers,
  }) {
    final outStart = totalFrames - outFrames;
    final useLayers = layers != null;
    img.Image applyMotion({
      required PhotoAnimationType type,
      required double progress,
      required bool reverse,
      required img.Image current,
    }) {
      if (useLayers) {
        return PhotoAnimationEngine.applyLayered(
          background: layers.background,
          subject: layers.subject,
          subjectDx: layers.subjectDx,
          subjectDy: layers.subjectDy,
          type: type,
          progress: progress,
          backgroundArgb: background,
          reverse: reverse,
        );
      }
      return PhotoAnimationEngine.apply(
        image: reverse ? source : current,
        type: type,
        progress: progress,
        backgroundArgb: background,
        reverse: reverse,
      );
    }

    var frame = source;
    if (photo.animationIn != PhotoAnimationType.none &&
        inFrames > 0 &&
        frameIndex < outStart) {
      final progress = frameIndex < inFrames
          ? (frameIndex + 1) / inFrames
          : 1.0;
      frame = applyMotion(
        type: photo.animationIn,
        progress: progress,
        reverse: false,
        current: source,
      );
    }
    if (photo.animationOut != PhotoAnimationType.none &&
        outFrames > 0 &&
        frameIndex >= outStart) {
      final outIndex = frameIndex - outStart;
      frame = applyMotion(
        type: photo.animationOut,
        progress: (outIndex + 1) / outFrames,
        reverse: true,
        current: source,
      );
    }
    if (photo.animationLoop != PhotoAnimationType.none) {
      final loopFrames = math.max(
        1,
        _animFrames(photo.animationLoopDurationSec, photo.durationSec),
      );
      if (useLayers) {
        frame = PhotoAnimationEngine.applyLayered(
          background: layers.background,
          subject: layers.subject,
          subjectDx: layers.subjectDx,
          subjectDy: layers.subjectDy,
          type: photo.animationLoop,
          progress: (frameIndex % loopFrames) / loopFrames,
          backgroundArgb: background,
        );
      } else {
        frame = PhotoAnimationEngine.apply(
          image: frame,
          type: photo.animationLoop,
          progress: (frameIndex % loopFrames) / loopFrames,
          backgroundArgb: background,
        );
      }
    }
    return frame;
  }

  int photoFrameStartIndex(int photoIndex) {
    var index = startingCard == null
        ? 0
        : frameCountForDuration(startingCard!.durationSec);
    for (var i = 0; i < photoIndex && i < photos.length; i++) {
      index += frameCountForDuration(photos[i].durationSec);
    }
    return index;
  }

  final List<_EditorSnapshot> _undoStack = [];
  final List<_EditorSnapshot> _redoStack = [];

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  _EditorSnapshot _snapshot() => _EditorSnapshot(
    photos: List<SlideshowPhoto>.from(photos),
    transitionId: selectedSlideTransition.id,
    junctionTransitionIds: Map<String, String>.from(junctionTransitionIds),
    selectedPhotoIndex: selectedPhotoIndex,
  );

  void _recordHistory() {
    _undoStack.add(_snapshot());
    if (_undoStack.length > 30) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(_snapshot());
    _restore(_undoStack.removeLast());
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(_snapshot());
    _restore(_redoStack.removeLast());
  }

  void _restore(_EditorSnapshot snap) {
    photos
      ..clear()
      ..addAll(snap.photos);
    selectedSlideTransition = SlideTransitionOption.all.firstWhere(
      (o) => o.id == snap.transitionId,
      orElse: () => SlideTransitionOption.all.first,
    );
    junctionTransitionIds
      ..clear()
      ..addAll(snap.junctionTransitionIds);
    selectedPhotoIndex = snap.selectedPhotoIndex == null || photos.isEmpty
        ? null
        : snap.selectedPhotoIndex!.clamp(0, photos.length - 1).toInt();
    generatedFrames = [];
    stopPreviewPlayback();
    _invalidatePreviewCache();
    notifyListeners();
    if (photos.length >= AppConstants.minPhotos) {
      unawaited(preparePreviewFrames());
    } else if (photos.isNotEmpty) {
      unawaited(_refreshPhotoPreview(selectedPhotoIndex ?? 0));
    } else {
      _setPreviewFrame(null);
    }
  }

  void setPhotos(List<SlideshowPhoto> list) {
    cancelExport();
    stopPreviewPlayback();
    photos
      ..clear()
      ..addAll(list);
    // Fresh pick from gallery — clear previous draft/session edits so only
    // opening a draft item restores that draft's music/effects/text/etc.
    _resetSessionEdits();
    generatedFrames = [];
    _setPreviewFrame(null);
    _clearDecodedPreview();
    _invalidatePreviewCache();
    selectedPhotoIndex = null;
    activeDraftId = null;
    _undoStack.clear();
    _redoStack.clear();
    _setPreviewPosition(0);
    notifyListeners();
  }

  /// Clears music / effects / overlays / transition / frame / cards, etc.
  /// Photos list is left as-is (caller sets them).
  void _resetSessionEdits() {
    selectedTheme = AppThemes.all.first;
    isEffectOverlayEnabled = false;
    selectedOverlayEffect = null;
    startingRevealEffect = null;
    endingRevealEffect = null;
    startingRevealDurationSec = 2;
    endingRevealDurationSec = 2;
    overlayClipStartSec = 0;
    overlayClipEndSec = null;
    overlaySourceDurationSec = null;
    overlayTimelineStartSec = 0;
    overlayTimelineEndSec = null;
    selectedSlideTransition = SlideTransitionOption.all.first;
    junctionTransitionIds.clear();
    selectedFrameAsset = null;
    slideDurationSec = AppConstants.defaultDurationSec;
    music = null;
    splitMusicClips.clear();
    localMusicTracks.clear();
    aspectRatio = AspectPreset.square;
    exportQuality = ExportQuality.p720;
    backgroundArgb = 0xFF000000;
    globalFilter = PhotoFilterPreset.original;
    videoGrade = const VideoGrade();
    startingCard = null;
    endingCard = null;
    overlays.clear();
  }

  /// Restore a saved editor draft (photos + edits). Does not export video.
  void restoreFromDraftJson(Map<String, dynamic> map) {
    cancelExport();
    stopPreviewPlayback();

    T enumByName<T extends Enum>(List<T> values, String? name, T fallback) {
      if (name == null) return fallback;
      for (final v in values) {
        if (v.name == name) return v;
      }
      return fallback;
    }

    final photoMaps = (map['photos'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    final restoredPhotos = photoMaps.map((m) {
      return SlideshowPhoto(
        id:
            m['id'] as String? ??
            'photo_${DateTime.now().microsecondsSinceEpoch}',
        path: m['path'] as String,
        filter: enumByName(
          PhotoFilterPreset.values,
          m['filter'] as String?,
          PhotoFilterPreset.original,
        ),
        durationSec:
            (m['durationSec'] as num?)?.toDouble() ??
            AppConstants.defaultDurationSec,
        backgroundArgb: m['backgroundArgb'] as int?,
        backgroundBlurLevel: m['backgroundBlurLevel'] as int?,
        cropAspectRatio: (m['cropAspectRatio'] as num?)?.toDouble(),
        cropLeft: (m['cropLeft'] as num?)?.toDouble() ?? 0,
        cropTop: (m['cropTop'] as num?)?.toDouble() ?? 0,
        cropWidth: (m['cropWidth'] as num?)?.toDouble() ?? 1,
        cropHeight: (m['cropHeight'] as num?)?.toDouble() ?? 1,
        cropDegrees: (m['cropDegrees'] as num?)?.toDouble() ?? 0,
        mirrored: m['mirrored'] as bool? ?? false,
        flipped: m['flipped'] as bool? ?? false,
        rotationQuarterTurns: m['rotationQuarterTurns'] as int? ?? 0,
        animationIn: enumByName(
          PhotoAnimationType.values,
          m['animationIn'] as String?,
          PhotoAnimationType.none,
        ),
        animationOut: enumByName(
          PhotoAnimationType.values,
          m['animationOut'] as String?,
          PhotoAnimationType.none,
        ),
        animationLoop: enumByName(
          PhotoAnimationType.values,
          m['animationLoop'] as String?,
          PhotoAnimationType.none,
        ),
        animationInDurationSec:
            (m['animationInDurationSec'] as num?)?.toDouble() ?? 1,
        animationOutDurationSec:
            (m['animationOutDurationSec'] as num?)?.toDouble() ?? 1,
        animationLoopDurationSec:
            (m['animationLoopDurationSec'] as num?)?.toDouble() ?? 1,
      );
    }).toList();

    photos
      ..clear()
      ..addAll(restoredPhotos);

    final transitionId = map['transitionId'] as String?;
    selectedSlideTransition = SlideTransitionOption.all.firstWhere(
      (e) => e.id == transitionId,
      orElse: () => SlideTransitionOption.all.first,
    );
    junctionTransitionIds.clear();
    final savedJunctions = map['junctionTransitions'];
    if (savedJunctions is Map) {
      for (final entry in savedJunctions.entries) {
        final id = entry.value;
        if (id is String && id.isNotEmpty) {
          junctionTransitionIds[entry.key.toString()] = id;
        }
      }
    }

    final themeId = map['themeId'] as String?;
    selectedTheme = AppThemes.all.firstWhere(
      (e) => e.id == themeId,
      orElse: () => AppThemes.all.first,
    );

    selectedFrameAsset = map['selectedFrameAsset'] as String?;
    slideDurationSec =
        (map['slideDurationSec'] as num?)?.toDouble() ??
        AppConstants.defaultDurationSec;
    aspectRatio = enumByName(
      AspectPreset.values,
      map['aspectRatio'] as String?,
      AspectPreset.square,
    );
    exportQuality = enumByName(
      ExportQuality.values,
      map['exportQuality'] as String?,
      ExportQuality.p720,
    );
    backgroundArgb = map['backgroundArgb'] as int? ?? 0xFF000000;
    globalFilter = enumByName(
      PhotoFilterPreset.values,
      map['globalFilter'] as String?,
      PhotoFilterPreset.original,
    );
    videoGrade = _videoGradeFromJson(
      map['videoGrade'] as Map<String, dynamic>?,
    );

    MusicTrack readMusic(Map<String, dynamic> musicMap) {
      final durationMs = musicMap['durationMs'] as int?;
      return MusicTrack(
        path: musicMap['path'] as String,
        title: musicMap['title'] as String? ?? 'Music',
        duration: durationMs == null
            ? null
            : Duration(milliseconds: durationMs),
        isAsset: musicMap['isAsset'] as bool? ?? false,
        volume: musicMap['volume'] as int? ?? 100,
        timelineStartSec:
            (musicMap['timelineStartSec'] as num?)?.toDouble() ?? 0,
        timelineEndSec: (musicMap['timelineEndSec'] as num?)?.toDouble(),
        clipStartSec: (musicMap['clipStartSec'] as num?)?.toDouble() ?? 0,
        clipEndSec: (musicMap['clipEndSec'] as num?)?.toDouble(),
        fadeIn: musicMap['fadeIn'] as bool? ?? false,
        fadeOut: musicMap['fadeOut'] as bool? ?? false,
      );
    }
    final musicMaps = (map['musicClips'] as List?)
        ?.whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
    if (musicMaps != null) {
      final clips = musicMaps.map(readMusic).toList();
      music = clips.isEmpty ? null : clips.first;
      splitMusicClips
        ..clear()
        ..addAll(clips.skip(1));
    } else {
      final musicMap = map['music'] as Map<String, dynamic>?;
      music = musicMap == null ? null : readMusic(musicMap);
      splitMusicClips.clear();
    }

    final effectId = map['overlayEffectId'] as String?;
    OverlayEffect? effect;
    if (effectId != null) {
      effect = EffectsCatalogApi.byId(effectId);
      if (effect == null) {
        for (final e in OverlayEffect.localFallback) {
          if (e.id == effectId) {
            effect = e;
            break;
          }
        }
      }
    }
    selectedOverlayEffect = effect;
    isEffectOverlayEnabled =
        map['isEffectOverlayEnabled'] as bool? ?? selectedOverlayEffect != null;
    overlayClipStartSec = (map['overlayClipStartSec'] as num?)?.toDouble() ?? 0;
    overlayClipEndSec = (map['overlayClipEndSec'] as num?)?.toDouble();
    overlaySourceDurationSec = (map['overlaySourceDurationSec'] as num?)
        ?.toDouble();
    overlayTimelineStartSec =
        (map['overlayTimelineStartSec'] as num?)?.toDouble() ?? 0;
    overlayTimelineEndSec = (map['overlayTimelineEndSec'] as num?)?.toDouble();

    TitleCard? cardFrom(Map<String, dynamic>? m) {
      if (m == null) return null;
      return TitleCard(
        title: m['title'] as String? ?? 'My Slideshow',
        subtitle: m['subtitle'] as String? ?? '',
        backgroundArgb: m['backgroundArgb'] as int? ?? 0xFF00BFA5,
        durationSec: (m['durationSec'] as num?)?.toDouble() ?? 2,
      );
    }

    startingCard = cardFrom(map['startingCard'] as Map<String, dynamic>?);
    endingCard = cardFrom(map['endingCard'] as Map<String, dynamic>?);

    overlays
      ..clear()
      ..addAll(
        ((map['overlays'] as List?) ?? const [])
            .cast<Map<String, dynamic>>()
            .map((m) {
              return SlideOverlay(
                id:
                    m['id'] as String? ??
                    'overlay_${DateTime.now().microsecondsSinceEpoch}',
                kind: enumByName(
                  OverlayKind.values,
                  m['kind'] as String?,
                  OverlayKind.text,
                ),
                nx: (m['nx'] as num?)?.toDouble() ?? 0.5,
                ny: (m['ny'] as num?)?.toDouble() ?? 0.5,
                scale: (m['scale'] as num?)?.toDouble() ?? 1,
                rotation: (m['rotation'] as num?)?.toDouble() ?? 0,
                text: m['text'] as String?,
                colorArgb: m['colorArgb'] as int? ?? 0xFFFFFFFF,
                opacity: (m['opacity'] as num?)?.toDouble() ?? 1,
                fontFamily: m['fontFamily'] as String? ?? '',
                fontWeight: m['fontWeight'] as int? ?? 700,
                fontSize: (m['fontSize'] as num?)?.toDouble() ?? 20,
                align: enumByName(
                  TextAlignMode.values,
                  m['align'] as String?,
                  TextAlignMode.center,
                ),
                textCase: enumByName(
                  TextCaseMode.values,
                  m['textCase'] as String?,
                  TextCaseMode.none,
                ),
                letterSpacing: (m['letterSpacing'] as num?)?.toDouble() ?? 0,
                lineHeight: (m['lineHeight'] as num?)?.toDouble() ?? 1.2,
                curve: (m['curve'] as num?)?.toDouble() ?? 0,
                strokeColorArgb: m['strokeColorArgb'] as int?,
                strokeWidth: (m['strokeWidth'] as num?)?.toDouble() ?? 0,
                strokeDoubleColorArgb: m['strokeDoubleColorArgb'] as int?,
                bgColorArgb: m['bgColorArgb'] as int?,
                bgOpacity: (m['bgOpacity'] as num?)?.toDouble() ?? 0.15,
                bgCorner: (m['bgCorner'] as num?)?.toDouble() ?? 10,
                shadowColorArgb: m['shadowColorArgb'] as int?,
                shadowDistance: (m['shadowDistance'] as num?)?.toDouble() ?? 4,
                shadowAngle: (m['shadowAngle'] as num?)?.toDouble() ?? 45,
                shadowOpacity: (m['shadowOpacity'] as num?)?.toDouble() ?? 0.6,
                shadowBlur: (m['shadowBlur'] as num?)?.toDouble() ?? 6,
                gradientEndArgb: m['gradientEndArgb'] as int?,
                templateId: m['templateId'] as String?,
                stickerEmoji: m['stickerEmoji'] as String?,
                stickerImagePath: m['stickerImagePath'] as String?,
                stickerImageIsAsset: m['stickerImageIsAsset'] as bool? ?? false,
              );
            }),
      );

    activeDraftId = map['id'] as String?;
    selectedPhotoIndex = null;
    generatedFrames = [];
    _setPreviewFrame(null);
    _clearDecodedPreview();
    _invalidatePreviewCache();
    _setPreviewPosition(0);
    notifyListeners();

    if (photos.length >= AppConstants.minPhotos) {
      unawaited(preparePreviewFrames(showLoading: false));
    } else if (photos.isNotEmpty) {
      unawaited(_refreshPhotoPreview(0));
    }
  }

  /// Stop export / frame bake (Export screen X). Clears "Exporting %" overlay.
  void cancelExport() {
    _exportGeneration++;
    if (!isProcessing && processProgress == 0) return;
    isProcessing = false;
    processProgress = 0;
    notifyListeners();
  }

  /// Insert newly picked photos before [index] on the image timeline.
  /// [index] is clamped to `0..photos.length` (length = append at end).
  void insertPhotosAt(int index, List<SlideshowPhoto> list) {
    if (list.isEmpty) return;
    final room = AppConstants.maxPhotos - photos.length;
    if (room <= 0) return;
    final toAdd = list.take(room).toList();
    if (toAdd.isEmpty) return;
    final at = index.clamp(0, photos.length).toInt();
    _recordHistory();
    photos.insertAll(at, toAdd);
    if (selectedPhotoIndex != null && selectedPhotoIndex! >= at) {
      selectedPhotoIndex = selectedPhotoIndex! + toAdd.length;
    }
    generatedFrames = [];
    stopPreviewPlayback();
    _clearDecodedPreview();
    _invalidatePreviewCache();
    notifyListeners();
    if (photos.length >= AppConstants.minPhotos) {
      unawaited(preparePreviewFrames());
    } else if (photos.isNotEmpty) {
      unawaited(_refreshPhotoPreview(at.clamp(0, photos.length - 1)));
    }
  }

  void selectTimelinePhoto(int index) {
    if (index < 0 || index >= photos.length) return;
    selectedPhotoIndex = index;
    stopPreviewPlayback();
    if (_previewMemoryFrames.isNotEmpty && isPreviewReady) {
      final frameIndex = photoFrameStartIndex(index)
          .clamp(0, _previewMemoryFrames.length - 1)
          .toInt();
      previewFrameIndex = frameIndex;
      _setPreviewPosition(frameIndex / previewFps);
      _setPreviewFrame(_previewMemoryFrames[frameIndex]);
    } else {
      unawaited(_refreshPhotoPreview(index));
    }
    notifyListeners();
  }

  void clearTimelinePhotoSelection({
    bool preservePlayback = false,
    bool refreshIfEmpty = true,
  }) {
    if (selectedPhotoIndex == null && preservePlayback) {
      notifyListeners();
      return;
    }
    selectedPhotoIndex = null;
    // Play path must not bump _previewGeneration — that cancels default warm.
    if (!preservePlayback) {
      stopPreviewPlayback();
    }
    if (_previewMemoryFrames.isNotEmpty) {
      if (!isPreviewPlaying) {
        previewFrameIndex = 0;
        _setPreviewPosition(0);
        _setPreviewFrame(_previewMemoryFrames.first);
      }
    } else if (photos.isNotEmpty && !preservePlayback && refreshIfEmpty) {
      unawaited(_refreshPhotoPreview(0));
    }
    notifyListeners();
  }

  void applyBackgroundToAll(int sourceIndex, {bool bakePreview = true}) {
    if (sourceIndex < 0 || sourceIndex >= photos.length) return;
    final source = photos[sourceIndex];
    _recordHistory();
    for (var i = 0; i < photos.length; i++) {
      photos[i] = photos[i].copyWith(
        backgroundArgb: source.backgroundArgb,
        clearBackgroundArgb: source.backgroundArgb == null,
        backgroundBlurLevel: source.backgroundBlurLevel,
        clearBackgroundBlur: source.backgroundBlurLevel == null,
      );
    }
    generatedFrames = [];
    stopPreviewPlayback();
    _invalidatePreviewCache();
    notifyListeners();
    if (bakePreview && photos.length >= AppConstants.minPhotos) {
      unawaited(preparePreviewFrames(showLoading: false));
    }
  }

  void updatePhoto(int index, SlideshowPhoto photo, {bool bakePreview = true}) {
    if (index < 0 || index >= photos.length) return;
    final previous = photos[index];
    _recordHistory();
    photos[index] = photo;
    generatedFrames = [];
    stopPreviewPlayback();
    if (_samePreviewPixels(previous, photo)) {
      // Duration / animation are baked into JPEG preview frames — must rebake
      // or full Play keeps the old static holds (GPU live only while sheet open).
      final durationChanged =
          (previous.durationSec - photo.durationSec).abs() > 0.001;
      final animationChanged =
          previous.animationIn != photo.animationIn ||
          previous.animationOut != photo.animationOut ||
          previous.animationLoop != photo.animationLoop ||
          (previous.animationInDurationSec - photo.animationInDurationSec)
                  .abs() >
              0.001 ||
          (previous.animationOutDurationSec - photo.animationOutDurationSec)
                  .abs() >
              0.001 ||
          (previous.animationLoopDurationSec - photo.animationLoopDurationSec)
                  .abs() >
              0.001;
      if (durationChanged || animationChanged) {
        _invalidatePreviewCache();
        notifyListeners();
        if (bakePreview && photos.length >= AppConstants.minPhotos) {
          unawaited(preparePreviewFrames(showLoading: false));
        }
      } else {
        notifyListeners();
      }
      return;
    }
    // Pixel change (blur/BG/crop/filter): drop stale frames so Play cannot
    // keep using the old black letterbox while the rebake is in flight.
    _invalidatePreviewCache();
    notifyListeners();
    if (!bakePreview) return;
    if (photos.length >= AppConstants.minPhotos) {
      unawaited(preparePreviewFrames(showLoading: false));
    } else {
      unawaited(_refreshPhotoPreview(index));
    }
  }

  void changePhotoDuration(int index, double seconds) {
    if (index < 0 || index >= photos.length) return;
    final duration = seconds.clamp(2.0, 10.0).toDouble();
    if ((photos[index].durationSec - duration).abs() < 0.001) return;
    final current = photos[index];
    updatePhoto(
      index,
      current.copyWith(
        durationSec: duration,
        animationInDurationSec: _animSeconds(
          current.animationInDurationSec,
          duration,
        ),
        animationOutDurationSec: _animSeconds(
          current.animationOutDurationSec,
          duration,
        ),
        animationLoopDurationSec: _animSeconds(
          current.animationLoopDurationSec,
          duration,
        ),
      ),
    );
  }

  void reorderPhoto(int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;
    if (oldIndex < 0 || oldIndex >= photos.length) return;
    if (newIndex < 0 || newIndex >= photos.length) return;
    _recordHistory();
    final item = photos.removeAt(oldIndex);
    photos.insert(newIndex, item);
    // Keep selection on the moved clip.
    if (selectedPhotoIndex == oldIndex) {
      selectedPhotoIndex = newIndex;
    } else if (selectedPhotoIndex != null) {
      final s = selectedPhotoIndex!;
      if (oldIndex < s && newIndex >= s) {
        selectedPhotoIndex = s - 1;
      } else if (oldIndex > s && newIndex <= s) {
        selectedPhotoIndex = s + 1;
      }
    }
    stopPreviewPlayback();
    _clearDecodedPreview();
    _invalidatePreviewCache();
    notifyListeners();
    if (photos.length >= AppConstants.minPhotos) {
      unawaited(preparePreviewFrames(showLoading: false));
    }
  }

  void removePhoto(int index) {
    if (index < 0 || index >= photos.length) return;
    _recordHistory();
    photos.removeAt(index);
    final previouslySelected = selectedPhotoIndex;
    if (photos.isEmpty) {
      selectedPhotoIndex = null;
    } else if (previouslySelected == index) {
      selectedPhotoIndex = index >= photos.length ? photos.length - 1 : index;
    } else if (previouslySelected != null && previouslySelected > index) {
      selectedPhotoIndex = previouslySelected - 1;
    }
    generatedFrames = [];
    stopPreviewPlayback();
    _clearDecodedPreview();
    _invalidatePreviewCache();
    notifyListeners();
    if (photos.length >= AppConstants.minPhotos) {
      unawaited(preparePreviewFrames());
    } else if (photos.isNotEmpty) {
      unawaited(_refreshPhotoPreview(selectedPhotoIndex ?? 0));
    } else {
      _setPreviewFrame(null);
    }
  }

  Future<void> _refreshPhotoPreview(int index) async {
    if (index < 0 || index >= photos.length) return;
    try {
      final (w, h) = previewSize;
      final image = await _preparePhoto(photos[index], w, h);
      final baked = await _finalize(
        image,
        includeDecorativeFrame: false,
        includeTextOverlays: false,
      );
      _setPreviewFrame(TransitionEngine.encodePreviewFrame(baked));
      notifyListeners();
    } catch (_) {
      // Keep the current frame if a replacement image cannot be decoded.
    }
  }

  void selectTheme(SlideTheme theme) {
    final shouldPrepare = selectedTheme.id != theme.id;
    selectedTheme = theme;
    if (music == null || music!.isAsset) {
      if (theme.musicAsset != null) {
        music = MusicTrack(
          path: theme.musicAsset!,
          title: p.basenameWithoutExtension(theme.musicAsset!),
          isAsset: true,
        );
      }
    }
    if (shouldPrepare) {
      generatedFrames = [];
      stopPreviewPlayback();
      _invalidatePreviewCache();
    }
    notifyListeners();
    if (shouldPrepare) unawaited(preparePreviewFrames());
  }

  /// Instant select — live VideoPlayer overlay; no frame rebuild.
  void previewPickOverlayEffect(OverlayEffect effect) {
    if (selectedOverlayEffect?.id == effect.id) {
      isEffectOverlayEnabled = true;
      notifyListeners();
      return;
    }
    selectedOverlayEffect = effect;
    isEffectOverlayEnabled = true;
    overlayClipStartSec = 0;
    overlayClipEndSec = null;
    overlaySourceDurationSec = null;
    overlayTimelineStartSec = 0;
    overlayTimelineEndSec = null;
    notifyListeners();
  }

  /// Live overlay needs no bake — kept for Play path compatibility.
  Future<void> ensureOverlayReadyForPreview() async {
    final current = selectedOverlayEffect;
    if (current == null) return;
    if (current.isRemote &&
        (current.assetPath.isEmpty || !File(current.assetPath).existsSync())) {
      try {
        final resolved = await EffectsCatalogApi.ensureLocalFiles(current);
        selectedOverlayEffect = resolved;
        final i = EffectsCatalogApi.remote.indexWhere(
          (e) => e.id == resolved.id,
        );
        if (i >= 0) EffectsCatalogApi.remote[i] = resolved;
      } catch (e, st) {
        debugPrint('Effect ensure failed (${current.id}): $e\n$st');
      }
    }
    if (!isEffectOverlayEnabled) {
      isEffectOverlayEnabled = true;
      notifyListeners();
    }
  }

  /// Confirm effect — live layer only (no Preparing preview).
  void commitOverlayEffect({bool resetClip = false}) {
    final effect = selectedOverlayEffect;
    if (effect == null) return;
    isEffectOverlayEnabled = true;
    if (resetClip) {
      overlayClipStartSec = 0;
      overlayClipEndSec = null;
      overlaySourceDurationSec = null;
      overlayTimelineStartSec = 0;
      overlayTimelineEndSec = null;
    }
    notifyListeners();
  }

  void selectOverlayEffect(OverlayEffect effect, {bool resetClip = true}) {
    previewPickOverlayEffect(effect);
    if (resetClip) {
      overlayClipStartSec = 0;
      overlayClipEndSec = null;
      overlaySourceDurationSec = null;
      overlayTimelineStartSec = 0;
      overlayTimelineEndSec = null;
    }
    commitOverlayEffect(resetClip: false);
  }

  void setEdgeRevealEffect(
    OverlayEffect? effect, {
    required bool starting,
    double? durationSec,
  }) {
    if (starting) {
      startingRevealEffect = effect;
      if (durationSec != null) startingRevealDurationSec = durationSec;
    } else {
      endingRevealEffect = effect;
      if (durationSec != null) endingRevealDurationSec = durationSec;
    }
    notifyListeners();
  }

  void clearOverlayEffect() {
    if (!isEffectOverlayEnabled && selectedOverlayEffect == null) return;
    selectedOverlayEffect = null;
    isEffectOverlayEnabled = false;
    overlayClipStartSec = 0;
    overlayClipEndSec = null;
    overlaySourceDurationSec = null;
    overlayTimelineStartSec = 0;
    overlayTimelineEndSec = null;
    notifyListeners();
  }

  void setOverlayTimelineRange(
    double startSec,
    double endSec, {
    bool notify = true,
  }) {
    if (!isEffectOverlayEnabled || selectedOverlayEffect == null) return;
    final maxDur = estimatedDurationSec;
    if (maxDur <= 0.5) return;
    const minLen = 0.5;
    final start = startSec.clamp(0.0, maxDur - minLen);
    final end = endSec.clamp(start + minLen, maxDur);
    if ((overlayTimelineStartSec - start).abs() < 0.001 &&
        ((overlayTimelineEndSec ?? maxDur) - end).abs() < 0.001) {
      return;
    }
    overlayTimelineStartSec = start;
    overlayTimelineEndSec = end;
    if (notify) notifyListeners();
  }

  /// Timeline drag end — instant, no frame rebuild (live compositor).
  void commitOverlayTimelineRange(double startSec, double endSec) {
    if (!isEffectOverlayEnabled || selectedOverlayEffect == null) return;
    final maxDur = estimatedDurationSec;
    if (maxDur <= 0.5) return;
    const minLen = 0.5;
    overlayTimelineStartSec = startSec.clamp(0.0, maxDur - minLen);
    overlayTimelineEndSec = endSec.clamp(
      overlayTimelineStartSec + minLen,
      maxDur,
    );
    notifyListeners();
  }

  void setOverlaySourceDuration(double sec) {
    if (sec <= 0) return;
    final prev = overlaySourceDurationSec;
    final end = overlayClipEndSec;
    final trimEnd = end != null && end > sec;
    if (prev != null && (prev - sec).abs() < 0.001 && !trimEnd) return;
    overlaySourceDurationSec = sec;
    if (trimEnd) overlayClipEndSec = sec;
    notifyListeners();
  }

  /// Clip start at playhead — source trim (live; no bake).
  void setOverlayClipStartAtPlayhead() {
    if (!isEffectOverlayEnabled || selectedOverlayEffect == null) return;
    final dur = overlaySourceDurationSec ?? 5.0;
    final t = previewPositionSec % dur;
    final end = overlayClipEndSec ?? dur;
    overlayClipStartSec = t.clamp(0.0, math.max(0.0, end - 0.15));
    notifyListeners();
  }

  /// Clip end at playhead — source trim (live; no bake).
  void setOverlayClipEndAtPlayhead() {
    if (!isEffectOverlayEnabled || selectedOverlayEffect == null) return;
    final dur = overlaySourceDurationSec ?? 5.0;
    final t = previewPositionSec % dur;
    overlayClipEndSec = t.clamp(overlayClipStartSec + 0.15, dur).toDouble();
    notifyListeners();
  }

  bool get isLiveEffectVisible => isEffectVisibleAt(previewPositionSec);

  bool isEffectVisibleAt(double timelineSec) {
    if (!isEffectOverlayEnabled || selectedOverlayEffect == null) return false;
    final start = overlayTimelineStartSec;
    final end = overlayTimelineEndSec ?? estimatedDurationSec;
    return timelineSec >= start && timelineSec <= end;
  }

  /// Local time inside the effect clip for seeking the live VideoPlayer.
  double liveEffectLocalSec() => effectLocalSecAt(previewPositionSec);

  double effectLocalSecAt(double timelineSec) {
    final start = overlayTimelineStartSec;
    final local = (timelineSec - start).clamp(0.0, 36000.0);
    final clip0 = overlayClipStartSec;
    final clip1 = overlayClipEndSec ?? overlaySourceDurationSec;
    if (clip1 != null && clip1 > clip0 + 0.05) {
      final span = clip1 - clip0;
      return clip0 + (local % span);
    }
    return local;
  }

  /// True while default warm / effect strip bake is running (block other taps).
  bool get isSlideEffectBusy => isPreparingPreview || _isWarmingPreviewCache;

  /// Transition used between `photos[fromIndex]` and the next photo.
  SlideTransitionOption transitionForJunction(int fromIndex) {
    final key = _junctionPairKey(fromIndex);
    final id = key == null ? null : junctionTransitionIds[key];
    if (id == null) return selectedSlideTransition;
    return SlideTransitionOption.all.firstWhere(
      (o) => o.id == id,
      orElse: () => selectedSlideTransition,
    );
  }

  /// True when this cut was set from the timeline button (not navbar Slide).
  bool junctionHasCustomTransition(int fromIndex) {
    final key = _junctionPairKey(fromIndex);
    if (key == null) return false;
    final id = junctionTransitionIds[key];
    if (id == null) return false;
    return id != SlideTransitionOption.all.first.id;
  }

  String? _junctionPairKey(int fromIndex) {
    if (fromIndex < 0 || fromIndex >= photos.length - 1) return null;
    return '${photos[fromIndex].id}|${photos[fromIndex + 1].id}';
  }

  String _junctionSignature() {
    if (junctionTransitionIds.isEmpty) return '';
    final entries = junctionTransitionIds.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((e) => '${e.key}=${e.value}').join(',');
  }

  /// [onlyJunction] is the cut from the timeline button — only that cut changes.
  /// Null = navbar Slide: keep existing per-cut overrides; fill every other cut.
  void selectSlideTransition(
    SlideTransitionOption option, {
    int? onlyJunction,
  }) {
    // Caller should toast when busy — do not switch mid-render.
    if (isSlideEffectBusy) return;

    if (onlyJunction != null) {
      final key = _junctionPairKey(onlyJunction);
      if (key == null) return;
      if (junctionTransitionIds[key] == option.id &&
          isPreviewReady &&
          _previewMemoryFrames.isNotEmpty) {
        _playTransitionDemo(onlyJunction);
        return;
      }
      _recordHistory();
      if (option.type == SlideTransitionType.none) {
        junctionTransitionIds.remove(key);
      } else {
        junctionTransitionIds[key] = option.id;
      }
      _previewTimer?.cancel();
      _previewTimer = null;
      _transitionDemoTimer?.cancel();
      _transitionDemoTimer = null;
      _transitionPreviewDebounce?.cancel();
      _preparingOverlayDelay?.cancel();
      unawaited(_stopPreviewMusic());
      isPreviewPlaying = false;
      isPlaying = false;
      isPreparingPreview = false;
      notifyListeners();
      unawaited(_applyJunctionTransitions(onlyJunction));
      return;
    }

    if (selectedSlideTransition.id == option.id) {
      if (isPreviewReady && _previewMemoryFrames.isNotEmpty) {
        unawaited(_playFirstTransitionDemo());
        return;
      }
      if (!_isWarmingPreviewCache && !isPreparingPreview) {
        if (junctionTransitionIds.isEmpty) {
          unawaited(_applySlideTransitionFast(option));
        } else {
          unawaited(_applyJunctionTransitions(0));
        }
      }
      return;
    }
    _recordHistory();
    // Keep per-cut overrides from timeline buttons; only unset cuts get [option].
    selectedSlideTransition = option;
    // Keep prepared photos + base frames; only swap transition strips.
    _previewTimer?.cancel();
    _previewTimer = null;
    _transitionDemoTimer?.cancel();
    _transitionDemoTimer = null;
    _transitionPreviewDebounce?.cancel();
    _preparingOverlayDelay?.cancel();
    unawaited(_stopPreviewMusic());
    isPreviewPlaying = false;
    isPlaying = false;
    // Do NOT flash Lottie immediately — strip cache / first-pair rebuild is fast.
    isPreparingPreview = false;
    notifyListeners();

    _transitionPreviewDebounce = Timer(const Duration(milliseconds: 40), () {
      _transitionPreviewDebounce = null;
      if (junctionTransitionIds.isEmpty) {
        unawaited(_applySlideTransitionFast(option));
      } else {
        unawaited(_applyJunctionTransitions(0));
      }
    });
  }

  /// Fast path: reuse base preview; rebuild/cache only A→B transition strips.
  Future<void> _applySlideTransitionFast(SlideTransitionOption option) async {
    if (photos.length < AppConstants.minPhotos || isProcessing) return;
    // Cancel any in-flight prepare/demo from a previous tile.
    _previewGeneration++;
    var generation = _previewGeneration;
    final baseKey = _buildPreviewBaseCacheKey();
    final fullKey = _buildPreviewCacheKey(option);

    // Show Lottie only if work is still running after a short grace period.
    _preparingOverlayDelay?.cancel();
    _preparingOverlayDelay = Timer(const Duration(milliseconds: 140), () {
      if (generation != _previewGeneration) return;
      if (isPreviewReady && _previewCacheKey == fullKey) return;
      isPreparingPreview = true;
      notifyListeners();
    });

    try {
      final hasBase =
          _previewBaseCacheKey == baseKey &&
          _previewMemoryFrames.isNotEmpty &&
          _previewSegmentCounts.length == photos.length;

      if (!hasBase) {
        // Hold-only base (none) — effect strips are spliced after.
        await preparePreviewFrames(
          showLoading: false,
          transitionOption: SlideTransitionOption.all.first,
        );
        generation = _previewGeneration;
        if (_previewMemoryFrames.isEmpty) return;
      }

      if (option.type == SlideTransitionType.none) {
        if (_previewBaseMemoryFrames.isEmpty) {
          await preparePreviewFrames(
            showLoading: false,
            transitionOption: SlideTransitionOption.all.first,
          );
          generation = _previewGeneration;
          if (_previewMemoryFrames.isNotEmpty) {
            _storeBaseMemoryFramesFromWorking();
          }
        }
        _restoreDefaultNoneFrames();
        return;
      }

      // Start from clean None holds, then splice this effect's strips.
      if (_previewBaseMemoryFrames.isEmpty && _previewMemoryFrames.isNotEmpty) {
        _storeBaseMemoryFramesFromWorking();
      }
      _resetWorkingFramesFromBase();

      // All pairs already cached for this effect → splice full timeline instantly.
      if (_allStripsCachedForEffect(option)) {
        _spliceAllCachedStrips(option);
        _previewCacheKey = fullKey;
        _previewBaseCacheKey = baseKey;
        isPreviewReady = true;
        isPreparingPreview = false;
        _preparingOverlayDelay?.cancel();
        _rememberCachedEffect(option.id);
        notifyListeners();
        unawaited(_playFirstTransitionDemo());
        return;
      }

      // Instant first A→B (warmed or just baked), then cache remaining pairs.
      final strip = await _ensureTransitionStrip(
        fromIndex: 0,
        toIndex: 1,
        option: option,
        generation: generation,
      );
      if (generation != _previewGeneration || strip == null) return;

      _spliceTransitionStrip(photoIndex: 0, strip: strip);
      _previewCacheKey = fullKey;
      _previewBaseCacheKey = baseKey;
      isPreviewReady = true;
      isPreparingPreview = false;
      _preparingOverlayDelay?.cancel();
      _rememberCachedEffect(option.id);
      notifyListeners();
      unawaited(_playFirstTransitionDemo());

      // Idle-warm remaining pairs after first A→B paints (don't block marking).
      unawaited(_idleCacheRemainingStrips(option));
    } finally {
      _preparingOverlayDelay?.cancel();
      _preparingOverlayDelay = null;
      if (generation == _previewGeneration) {
        isPreparingPreview = false;
        notifyListeners();
      }
    }
  }

  /// Editor open / background: quietly ready default (None) — no Lottie.
  Future<void> warmPreviewCache({bool showLoading = false}) async {
    if (_isWarmingPreviewCache ||
        isProcessing ||
        photos.length < AppConstants.minPhotos) {
      return _defaultWarmCompleter?.future ?? Future<void>.value();
    }

    // Already have default base — nothing to show.
    if (!showLoading &&
        _previewBaseMemoryFrames.isNotEmpty &&
        _previewBaseCacheKey == _buildPreviewBaseCacheKey() &&
        isPreviewReady) {
      return;
    }

    _isWarmingPreviewCache = true;
    _defaultWarmCompleter = Completer<void>();
    if (showLoading) {
      isPreparingPreview = true;
      notifyListeners();
    }
    try {
      await _ensureDefaultNonePreviewReady();
      if (junctionTransitionIds.isNotEmpty) {
        _resetWorkingFramesFromBase();
        await _spliceCurrentJunctions(
          _previewGeneration,
          ignoreGeneration: true,
        );
        _previewCacheKey = _buildPreviewCacheKey(selectedSlideTransition);
        if (_previewMemoryFrames.isNotEmpty) {
          isPreviewReady = true;
          previewFrameIndex = 0;
          _setPreviewPosition(0);
          _setPreviewFrame(_previewMemoryFrames.first);
        }
      } else {
        final def = selectedSlideTransition;
        if (def.type != SlideTransitionType.none && photos.length >= 2) {
          await _cacheAllStripsForEffect(def);
        }
      }
    } finally {
      _isWarmingPreviewCache = false;
      if (showLoading) {
        isPreparingPreview = false;
        notifyListeners();
      }
      final c = _defaultWarmCompleter;
      _defaultWarmCompleter = null;
      if (c != null && !c.isCompleted) c.complete();
      // Sharpen may have changed paths — quiet re-warm only, never show Lottie.
      if (_previewBaseCacheKey != _buildPreviewBaseCacheKey()) {
        unawaited(warmPreviewCache());
      }
    }
  }

  /// First open of Slide sheet: show Lottie until default None is ready.
  Future<void> prepareDefaultSlideForSheet() async {
    if (photos.length < AppConstants.minPhotos || isProcessing) return;
    if (_previewBaseMemoryFrames.isNotEmpty &&
        _previewBaseCacheKey == _buildPreviewBaseCacheKey() &&
        (_previewMemoryFrames.isNotEmpty || isPreviewReady)) {
      // Ensure working frames are the clean default if None is selected.
      if (selectedSlideTransition.type == SlideTransitionType.none &&
          junctionTransitionIds.isEmpty) {
        _restoreDefaultNoneFrames();
      }
      return;
    }
    await warmPreviewCache(showLoading: true);
  }

  /// Default red-mark "None" timeline (hold frames for A→B→C→…).
  Future<void> _ensureDefaultNonePreviewReady() async {
    final none = SlideTransitionOption.all.first;
    final baseKey = _buildPreviewBaseCacheKey();
    final noneKey = _buildPreviewCacheKey(none);
    if (_previewBaseMemoryFrames.isNotEmpty &&
        _previewBaseCacheKey == baseKey &&
        _previewSegmentCounts.length == photos.length) {
      if (selectedSlideTransition.type == SlideTransitionType.none &&
          junctionTransitionIds.isEmpty) {
        _restoreDefaultNoneFrames();
      }
      return;
    }

    await preparePreviewFrames(showLoading: false, transitionOption: none);
    if (_previewMemoryFrames.isEmpty) return;

    _storeBaseMemoryFramesFromWorking();
    _previewCacheKey = noneKey;
    _previewBaseCacheKey = baseKey;
    if (selectedSlideTransition.type == SlideTransitionType.none &&
        junctionTransitionIds.isEmpty) {
      isPreviewReady = true;
      isPreparingPreview = false;
      previewFrameIndex = 0;
      _setPreviewPosition(0);
      _setPreviewFrame(_previewMemoryFrames.first);
      notifyListeners();
    }
  }

  /// One timeline cut changed. Keep every other cut, then play that cut.
  Future<void> _applyJunctionTransitions(int fromIndex) async {
    if (photos.length < AppConstants.minPhotos || isProcessing) return;
    _previewGeneration++;
    var generation = _previewGeneration;
    final baseKey = _buildPreviewBaseCacheKey();

    _preparingOverlayDelay?.cancel();
    _preparingOverlayDelay = Timer(const Duration(milliseconds: 140), () {
      if (generation != _previewGeneration) return;
      if (isPreviewReady &&
          _previewCacheKey == _buildPreviewCacheKey(selectedSlideTransition)) {
        return;
      }
      isPreparingPreview = true;
      notifyListeners();
    });

    try {
      if (_previewBaseMemoryFrames.isEmpty ||
          _previewBaseCacheKey != baseKey ||
          _previewSegmentCounts.length != photos.length) {
        await preparePreviewFrames(
          showLoading: false,
          transitionOption: SlideTransitionOption.all.first,
        );
        generation = _previewGeneration;
        if (_previewMemoryFrames.isEmpty) return;
      }
      if (_previewBaseMemoryFrames.isEmpty && _previewMemoryFrames.isNotEmpty) {
        _storeBaseMemoryFramesFromWorking();
      }
      _resetWorkingFramesFromBase();
      // Selected cut first so demo can start; other cuts warm in idle.
      final ok = await _spliceCurrentJunctions(
        generation,
        priorityJunction: fromIndex,
      );
      if (!ok || generation != _previewGeneration) return;
      _previewCacheKey = _buildPreviewCacheKey(selectedSlideTransition);
      _previewBaseCacheKey = baseKey;
      isPreviewReady = true;
      isPreparingPreview = false;
      _preparingOverlayDelay?.cancel();
      notifyListeners();
      _playTransitionDemo(fromIndex);
      unawaited(
        _idleSpliceRemainingJunctions(generation, skipJunction: fromIndex),
      );
    } finally {
      _preparingOverlayDelay?.cancel();
      _preparingOverlayDelay = null;
      if (generation == _previewGeneration) {
        isPreparingPreview = false;
        notifyListeners();
      }
    }
  }

  Future<bool> _spliceCurrentJunctions(
    int generation, {
    bool ignoreGeneration = false,
    int? priorityJunction,
  }) async {
    final order = <int>[];
    if (priorityJunction != null &&
        priorityJunction >= 0 &&
        priorityJunction < photos.length - 1) {
      order.add(priorityJunction);
    }
    for (var i = 0; i < photos.length - 1; i++) {
      if (i == priorityJunction) continue;
      // With a priority cut, only bake that cut now — rest idle-warm.
      if (priorityJunction != null) break;
      order.add(i);
    }
    for (final i in order) {
      if (!ignoreGeneration && generation != _previewGeneration) return false;
      final option = transitionForJunction(i);
      if (option.type == SlideTransitionType.none) continue;
      final strip = await _ensureTransitionStrip(
        fromIndex: i,
        toIndex: i + 1,
        option: option,
        generation: generation,
        ignoreGeneration: ignoreGeneration,
      );
      if (strip == null) return false;
      if (strip.isEmpty) continue;
      _spliceTransitionStrip(photoIndex: i, strip: strip);
    }
    return true;
  }

  Future<void> _idleSpliceRemainingJunctions(
    int generation, {
    required int skipJunction,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (generation != _previewGeneration) return;
    for (var i = 0; i < photos.length - 1; i++) {
      if (i == skipJunction) continue;
      if (generation != _previewGeneration) return;
      final option = transitionForJunction(i);
      if (option.type == SlideTransitionType.none) continue;
      final strip = await _ensureTransitionStrip(
        fromIndex: i,
        toIndex: i + 1,
        option: option,
        generation: generation,
        ignoreGeneration: true,
      );
      if (strip == null || strip.isEmpty) continue;
      if (generation == _previewGeneration) {
        _spliceTransitionStrip(photoIndex: i, strip: strip);
      }
      await Future<void>.delayed(Duration.zero);
    }
  }

  void _storeBaseMemoryFramesFromWorking() {
    _previewBaseMemoryFrames
      ..clear()
      ..addAll(_previewMemoryFrames);
  }

  void _resetWorkingFramesFromBase() {
    if (_previewBaseMemoryFrames.isEmpty) return;
    _previewMemoryFrames
      ..clear()
      ..addAll(_previewBaseMemoryFrames);
  }

  /// Switch back to default None — restore pristine holds (not spliced FX).
  void _restoreDefaultNoneFrames() {
    final none = SlideTransitionOption.all.first;
    final baseKey = _buildPreviewBaseCacheKey();
    if (_previewBaseMemoryFrames.isEmpty) return;
    _resetWorkingFramesFromBase();
    _previewCacheKey = _buildPreviewCacheKey(none);
    _previewBaseCacheKey = baseKey;
    isPreviewReady = true;
    isPreparingPreview = false;
    previewFrameIndex = 0;
    _setPreviewPosition(0);
    _setPreviewFrame(_previewMemoryFrames.first);
    notifyListeners();
  }

  bool _photoHasMotion(SlideshowPhoto photo) =>
      photo.animationIn != PhotoAnimationType.none ||
      photo.animationOut != PhotoAnimationType.none ||
      photo.animationLoop != PhotoAnimationType.none;

  String _transitionStripKey(
    int fromIndex,
    int toIndex,
    SlideTransitionOption option,
  ) {
    return '${_previewPixelKey(photos[fromIndex])}|'
        '${_previewPixelKey(photos[toIndex])}|${option.id}';
  }

  void _storeTransitionStrip(String key, List<Uint8List> frames) {
    _transitionStripCache.remove(key);
    _transitionStripCache[key] = frames;
    while (_transitionStripCache.length > _transitionStripCacheMax) {
      _transitionStripCache.remove(_transitionStripCache.keys.first);
    }
  }

  void _rememberCachedEffect(String effectId) {
    _cachedEffectIds.remove(effectId);
    _cachedEffectIds.add(effectId);
    while (_cachedEffectIds.length > _cachedEffectIdsMax) {
      _cachedEffectIds.remove(_cachedEffectIds.first);
    }
  }

  bool _allStripsCachedForEffect(SlideTransitionOption option) {
    if (option.type == SlideTransitionType.none || photos.length < 2) {
      return true;
    }
    for (var i = 0; i < photos.length - 1; i++) {
      final key = _transitionStripKey(i, i + 1, option);
      final hit = _transitionStripCache[key];
      if (hit == null || hit.isEmpty) return false;
    }
    return true;
  }

  void _spliceAllCachedStrips(SlideTransitionOption option) {
    for (var i = 0; i < photos.length - 1; i++) {
      final key = _transitionStripKey(i, i + 1, option);
      final strip = _transitionStripCache[key];
      if (strip == null || strip.isEmpty) continue;
      // LRU touch
      _transitionStripCache.remove(key);
      _transitionStripCache[key] = strip;
      _spliceTransitionStrip(photoIndex: i, strip: strip);
    }
  }

  Future<List<Uint8List>?> _ensureTransitionStrip({
    required int fromIndex,
    required int toIndex,
    required SlideTransitionOption option,
    required int generation,
    bool ignoreGeneration = false,
  }) async {
    if (option.type == SlideTransitionType.none ||
        fromIndex < 0 ||
        toIndex <= fromIndex ||
        toIndex >= photos.length) {
      return const [];
    }
    bool cancelled() => !ignoreGeneration && generation != _previewGeneration;

    final key = _transitionStripKey(fromIndex, toIndex, option);
    final hit = _transitionStripCache.remove(key);
    if (hit != null && hit.isNotEmpty) {
      _transitionStripCache[key] = hit;
      return hit;
    }

    final (w, h) = previewSize;
    final fromLayers = await _cachedPreviewLayers(fromIndex, w, h);
    final toLayers = await _cachedPreviewLayers(toIndex, w, h);
    if (cancelled()) return null;

    final photo = photos[fromIndex];
    final totalFrames = frameCountForDuration(photo.durationSec);
    final transitionFrames = math.min(
      AppConstants.previewFramesPerTransition,
      totalFrames,
    );
    final background = photo.backgroundArgb ?? backgroundArgb;
    final (inFrames, outFrames) = _splitAnimFrames(photo, totalFrames);
    final soloFrames = totalFrames - transitionFrames;

    // No motion → one shared composed image (worker already supports this).
    final List<img.Image> fromFrames;
    if (!_photoHasMotion(photo) || (inFrames == 0 && outFrames == 0)) {
      fromFrames = <img.Image>[fromLayers.composed];
    } else {
      fromFrames = <img.Image>[];
      for (var t = 0; t < transitionFrames; t++) {
        if (cancelled()) return null;
        fromFrames.add(
          _animatePhotoFrame(
            source: fromLayers.composed,
            photo: photo,
            frameIndex: soloFrames + t,
            totalFrames: totalFrames,
            inFrames: inFrames,
            outFrames: outFrames,
            background: background,
            layers: fromLayers,
          ),
        );
      }
    }

    final rendered = await _renderTransitionFramesOffThread(
      fromFrames: fromFrames,
      toImage: toLayers.composed,
      option: option,
      frameCount: transitionFrames,
    );
    if (cancelled()) return null;
    _storeTransitionStrip(key, rendered);
    return rendered;
  }

  /// Split a baked strip across the junction: end of A + start of B.
  void _spliceTransitionStrip({
    required int photoIndex,
    required List<Uint8List> strip,
  }) {
    if (_previewSegmentCounts.length != photos.length ||
        photoIndex >= _previewSegmentCounts.length ||
        photoIndex + 1 >= _previewSegmentCounts.length ||
        strip.isEmpty) {
      return;
    }
    var segmentStart = startingCard == null
        ? 0
        : frameCountForDuration(startingCard!.durationSec)
              .clamp(4, 300)
              .toInt();
    for (var i = 0; i < photoIndex; i++) {
      segmentStart += _previewSegmentCounts[i];
    }
    final aCount = _previewSegmentCounts[photoIndex];
    final bCount = _previewSegmentCounts[photoIndex + 1];
    final bStart = segmentStart + aCount;

    var outN = AppConstants.transitionOutFrames(strip.length);
    var inN = AppConstants.transitionInFrames(strip.length);
    outN = math.min(outN, aCount);
    inN = math.min(inN, bCount);
    // Keep strip indices contiguous even if one side is clamped.
    if (outN + inN > strip.length) {
      inN = strip.length - outN;
    }

    final aTail = segmentStart + aCount - outN;
    if (aTail >= 0 && aTail + outN <= _previewMemoryFrames.length) {
      for (var t = 0; t < outN; t++) {
        _previewMemoryFrames[aTail + t] = strip[t];
      }
    }
    if (bStart >= 0 && bStart + inN <= _previewMemoryFrames.length) {
      for (var t = 0; t < inN; t++) {
        _previewMemoryFrames[bStart + t] = strip[outN + t];
      }
    }
  }

  /// How many transition frames fit at the end (out) / start (in) of a photo.
  (int outTake, int inTake) _transitionTakes({
    required int totalFrames,
    required bool hasOutgoing,
    required bool hasIncoming,
    required int fullTrans,
  }) {
    var outTake = hasOutgoing ? AppConstants.transitionOutFrames(fullTrans) : 0;
    var inTake = hasIncoming ? AppConstants.transitionInFrames(fullTrans) : 0;
    if (outTake + inTake <= totalFrames) return (outTake, inTake);
    // Short clip: shrink both sides to fit.
    if (!hasOutgoing) {
      return (0, math.min(inTake, totalFrames));
    }
    if (!hasIncoming) {
      return (math.min(outTake, totalFrames), 0);
    }
    final outH = AppConstants.transitionOutFrames(fullTrans);
    final inH = AppConstants.transitionInFrames(fullTrans);
    final scaledOut = ((outH / (outH + inH)) * totalFrames).round().clamp(
      0,
      totalFrames,
    );
    return (scaledOut, totalFrames - scaledOut);
  }

  /// After first A→B paints: bake remaining pairs in idle (ignoreGeneration).
  Future<void> _idleCacheRemainingStrips(SlideTransitionOption option) async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await _cacheAllStripsForEffect(option);
  }

  /// Bake+keep every photo-pair strip in cache for [option].
  /// Continues even if the user taps another effect (ignoreGeneration).
  Future<void> _cacheAllStripsForEffect(SlideTransitionOption option) async {
    if (option.type == SlideTransitionType.none || photos.length < 2) return;
    for (var i = 0; i < photos.length - 1; i++) {
      final strip = await _ensureTransitionStrip(
        fromIndex: i,
        toIndex: i + 1,
        option: option,
        generation: _previewGeneration,
        ignoreGeneration: true,
      );
      if (strip == null || strip.isEmpty) continue;
      // Live timeline only if this effect is still selected.
      if (junctionTransitionIds.isEmpty &&
          selectedSlideTransition.id == option.id) {
        _spliceTransitionStrip(photoIndex: i, strip: strip);
      }
      await Future<void>.delayed(Duration.zero);
    }
    _rememberCachedEffect(option.id);
  }

  Future<void> _playFirstTransitionDemo() async {
    _playTransitionDemo(0);
  }

  void _playTransitionDemo(int fromIndex) {
    if (_previewMemoryFrames.isEmpty || !isPreviewReady) return;
    _transitionDemoTimer?.cancel();
    _previewTimer?.cancel();
    _previewTimer = null;
    isPreviewPlaying = false;
    isPlaying = false;

    if (fromIndex < 0 || fromIndex >= photos.length - 1) return;
    if (transitionForJunction(fromIndex).type == SlideTransitionType.none) {
      return;
    }

    final totalA = frameCountForDuration(photos[fromIndex].durationSec);
    final totalB = frameCountForDuration(photos[fromIndex + 1].durationSec);
    final fullTrans = AppConstants.previewFramesPerTransition;
    final (outTake, inTake) = _transitionTakes(
      totalFrames: totalA,
      hasOutgoing: true,
      hasIncoming: false,
      fullTrans: fullTrans,
    );
    // Incoming half is budgeted against B's length.
    final (_, inOnB) = _transitionTakes(
      totalFrames: totalB,
      hasOutgoing: false,
      hasIncoming: true,
      fullTrans: fullTrans,
    );
    final playOut = outTake;
    final playIn = inOnB;
    var origin = 0;
    if (startingCard != null) {
      origin = frameCountForDuration(startingCard!.durationSec).clamp(4, 300);
    }
    for (var i = 0; i < fromIndex; i++) {
      origin += i < _previewSegmentCounts.length
          ? _previewSegmentCounts[i]
          : frameCountForDuration(photos[i].durationSec);
    }
    // Demo spans end of A + start of B (full transition across the cut).
    final start = (origin + totalA - playOut).clamp(
      0,
      _previewMemoryFrames.length - 1,
    );
    final end = (origin + totalA + playIn)
        .clamp(0, _previewMemoryFrames.length)
        .toInt();
    if (start >= end - 1) return;

    previewFrameIndex = start;
    _setPreviewFrame(_previewMemoryFrames[start]);
    _setPreviewPosition(start / previewFps);
    notifyListeners();

    final generation = _previewGeneration;
    final stepMs = (1000 / previewFps).round().clamp(28, 48);
    var i = start;
    _transitionDemoTimer = Timer.periodic(Duration(milliseconds: stepMs), (
      timer,
    ) {
      if (generation != _previewGeneration) {
        timer.cancel();
        return;
      }
      i++;
      if (i >= end || i >= _previewMemoryFrames.length) {
        timer.cancel();
        _transitionDemoTimer = null;
        return;
      }
      previewFrameIndex = i;
      _setPreviewFrame(_previewMemoryFrames[i]);
      _setPreviewPosition(i / previewFps);
    });
  }

  void _invalidatePreviewCache() {
    _previewMemoryFrames.clear();
    _previewBaseMemoryFrames.clear();
    _previewSegmentCounts.clear();
    _previewCacheKey = null;
    _previewBaseCacheKey = null;
    isPreviewReady = false;
    _transitionStripCache.clear();
    _cachedEffectIds.clear();
    // Drop decoded layers too — otherwise a blur/BG change can briefly
    // (or fully) replay stale black-letterbox frames while rebake runs.
    _clearDecodedPreview();
  }

  String _previewPixelKey(SlideshowPhoto photo) {
    final (w, h) = previewSize;
    // Overlays are live — not part of baked pixel identity.
    return '${photo.path}|${photo.filter.index}|${photo.backgroundArgb}|'
        '${photo.backgroundBlurLevel}|'
        '${photo.cropAspectRatio}|${photo.cropLeft}|${photo.cropTop}|'
        '${photo.cropWidth}|${photo.cropHeight}|${photo.cropDegrees}|'
        '${photo.mirrored}|${photo.flipped}|'
        '${photo.rotationQuarterTurns}|$backgroundArgb|${w}x$h|'
        '${selectedFrameAsset ?? ''}';
  }

  bool _samePreviewPixels(SlideshowPhoto a, SlideshowPhoto b) =>
      _previewPixelKey(a) == _previewPixelKey(b);

  void _clearDecodedPreview() {
    _decodedPreview.clear();
    _decodedPreviewLayers.clear();
    _decodedPreviewKeys.clear();
  }

  Future<_PreparedPhotoLayers> _cachedPreviewLayers(
    int index,
    int w,
    int h,
  ) async {
    if (index < 0 || index >= photos.length) {
      throw RangeError.index(index, photos, 'photos');
    }
    final key = _previewPixelKey(photos[index]);
    void ensureSlot() {
      while (_decodedPreview.length <= index) {
        _decodedPreview.add(null);
        _decodedPreviewLayers.add(null);
        _decodedPreviewKeys.add('');
      }
    }

    ensureSlot();
    final cached = _decodedPreviewLayers[index];
    if (cached != null && _decodedPreviewKeys[index] == key) return cached;
    final layers = await _preparePhotoLayers(photos[index], w, h);
    // Blur/BG invalidate clears these lists during await — re-pad before write.
    if (index >= photos.length) return layers;
    if (_previewPixelKey(photos[index]) != key) return layers;
    ensureSlot();
    _decodedPreview[index] = layers.composed;
    _decodedPreviewLayers[index] = layers;
    _decodedPreviewKeys[index] = key;
    return layers;
  }

  /// Join an in-flight warm (from tool check) or bake with optional loading UI.
  Future<void> ensurePreviewReady({bool showLoading = true}) async {
    if (isPreviewReady && _previewMemoryFrames.isNotEmpty) return;
    final inFlight = _previewPrepareFuture;
    if (inFlight != null) {
      if (showLoading && !isPreparingPreview) {
        isPreparingPreview = true;
        notifyListeners();
      }
      await inFlight;
      if (showLoading) {
        isPreparingPreview = false;
        notifyListeners();
      }
      if (isPreviewReady && _previewMemoryFrames.isNotEmpty) return;
    }
    await preparePreviewFrames(showLoading: showLoading);
  }

  /// Build frames in background after transition select (shows loading UI).
  /// Duration and animation edits pass [showLoading] false so the current
  /// frame stays on screen while only the changed work runs.
  Future<void> preparePreviewFrames({
    bool showLoading = true,
    SlideTransitionOption? transitionOption,
  }) async {
    final run = _preparePreviewFramesBody(
      showLoading: showLoading,
      transitionOption: transitionOption,
    );
    _previewPrepareFuture = run;
    try {
      await run;
    } finally {
      if (identical(_previewPrepareFuture, run)) {
        _previewPrepareFuture = null;
      }
    }
  }

  Future<void> _preparePreviewFramesBody({
    required bool showLoading,
    SlideTransitionOption? transitionOption,
  }) async {
    _transitionPreviewDebounce?.cancel();
    _transitionPreviewDebounce = null;
    if (photos.length < AppConstants.minPhotos || isProcessing) {
      isPreviewReady = false;
      isPreparingPreview = false;
      notifyListeners();
      return;
    }

    final baseKey = _buildPreviewBaseCacheKey();
    final liveSelection = transitionOption == null;
    final perJunction = liveSelection && junctionTransitionIds.isNotEmpty;
    final option = transitionOption ?? selectedSlideTransition;
    final key = _buildPreviewCacheKey(option, includeJunctions: liveSelection);
    if (_previewCacheKey == key && _previewMemoryFrames.isNotEmpty) {
      isPreviewReady = true;
      isPreparingPreview = false;
      notifyListeners();
      return;
    }

    final generation = ++_previewGeneration;
    if (showLoading) {
      isPreparingPreview = true;
      isPreviewReady = false;
      notifyListeners();
    }

    try {
      final canRebuildTransitionsOnly =
          !perJunction &&
          option.type != SlideTransitionType.none &&
          _previewBaseCacheKey == baseKey &&
          _previewMemoryFrames.isNotEmpty &&
          _previewSegmentCounts.length == photos.length;
      final built = canRebuildTransitionsOnly
          ? await _rebuildTransitionFrames(
              generation: generation,
              option: option,
            )
          : await _buildPreviewMemoryFrames(
              generation: generation,
              cacheKey: key,
              transitionOption: option,
              perJunction: perJunction,
            );
      if (generation != _previewGeneration || built == null) return;
      _previewMemoryFrames
        ..clear()
        ..addAll(built.frames);
      _previewSegmentCounts
        ..clear()
        ..addAll(built.counts);
      // Keep a pristine None copy whenever we bake the default hold timeline.
      if (option.type == SlideTransitionType.none) {
        _storeBaseMemoryFramesFromWorking();
      }
      _previewCacheKey = key;
      _previewBaseCacheKey = baseKey;
      final forSelected =
          key ==
          _buildPreviewCacheKey(
            selectedSlideTransition,
            includeJunctions: liveSelection,
          );
      isPreviewReady = _previewMemoryFrames.isNotEmpty && forSelected;
      if (_previewMemoryFrames.isNotEmpty && forSelected) {
        final selectedStart = selectedPhotoIndex == null
            ? 0
            : photoFrameStartIndex(selectedPhotoIndex!);
        previewFrameIndex = selectedStart
            .clamp(0, _previewMemoryFrames.length - 1)
            .toInt();
        _setPreviewPosition(previewFrameIndex / previewFps);
        _setPreviewFrame(_previewMemoryFrames[previewFrameIndex]);
      }
    } finally {
      if (generation == _previewGeneration) {
        isPreparingPreview = false;
        notifyListeners();
      }
    }
  }

  String _buildPreviewCacheKey(
    SlideTransitionOption transitionOption, {
    bool includeJunctions = true,
  }) {
    final extra = includeJunctions ? _junctionSignature() : '';
    final id = '${_buildPreviewBaseCacheKey()}::${transitionOption.id}';
    if (extra.isEmpty) return id;
    return '$id::$extra';
  }

  String _buildPreviewBaseCacheKey() {
    return [
      photos
          .map(
            (e) =>
                '${e.path}:${e.filter.name}:${e.durationSec}:'
                '${e.backgroundArgb}:${e.backgroundBlurLevel}:${e.cropAspectRatio}:'
                '${e.cropLeft}:${e.cropTop}:${e.cropWidth}:${e.cropHeight}:'
                '${e.cropDegrees}:${e.mirrored}:'
                '${e.flipped}:${e.rotationQuarterTurns}:'
                '${e.animationIn.name}:${e.animationOut.name}:'
                '${e.animationLoop.name}:'
                '${e.animationInDurationSec.toStringAsFixed(2)}:'
                '${e.animationOutDurationSec.toStringAsFixed(2)}:'
                '${e.animationLoopDurationSec.toStringAsFixed(2)}',
          )
          .join('|'),
      selectedTheme.id,
      // Text/FX overlays are live-composited — not part of baked preview cache.
      slideDurationSec,
      aspectRatio.name,
      backgroundArgb,
      startingCard?.title,
      startingCard?.durationSec,
      endingCard?.title,
      endingCard?.durationSec,
    ].join('::');
  }

  Future<({List<Uint8List> frames, List<int> counts})?>
  _rebuildTransitionFrames({
    required int generation,
    required SlideTransitionOption option,
  }) async {
    for (var i = 0; i < photos.length - 1; i++) {
      if (generation != _previewGeneration) return null;
      final strip = await _ensureTransitionStrip(
        fromIndex: i,
        toIndex: i + 1,
        option: option,
        generation: generation,
      );
      if (generation != _previewGeneration || strip == null) return null;
      _spliceTransitionStrip(photoIndex: i, strip: strip);
    }
    if (generation != _previewGeneration) return null;
    return (
      frames: List<Uint8List>.of(_previewMemoryFrames),
      counts: List<int>.of(_previewSegmentCounts),
    );
  }

  void stopPreviewPlayback() {
    _transitionPreviewDebounce?.cancel();
    _transitionPreviewDebounce = null;
    _preparingOverlayDelay?.cancel();
    _preparingOverlayDelay = null;
    _transitionDemoTimer?.cancel();
    _transitionDemoTimer = null;
    _previewGeneration++;
    _previewTimer?.cancel();
    _previewTimer = null;
    unawaited(_stopPreviewMusic());
    final wasPreparing = isPreparingPreview;
    isPreparingPreview = false;
    if (isPreviewPlaying || wasPreparing) {
      isPreviewPlaying = false;
      isPlaying = false;
      notifyListeners();
    }
  }

  static const _previewMusicFadeSec = 1.5;

  Future<void> _stopPreviewMusic() async {
    try {
      await _previewMusic?.pause();
    } catch (_) {}
  }

  /// Volume at [videoSec] respecting Fade In / Fade Out switches.
  double _previewMusicVolumeAt(double videoSec, MusicTrack m) {
    final target = (m.volume / 100.0).clamp(0.0, 1.0);
    final tStart = m.timelineStartSec;
    final tEnd = m.timelineEndSec ?? estimatedDurationSec;
    final window = (tEnd - tStart).clamp(0.1, 36000.0);
    if (videoSec < tStart || videoSec >= tEnd) return 0;

    var vol = target;
    final into = videoSec - tStart;
    final remain = tEnd - videoSec;
    final fadeDur = math.min(_previewMusicFadeSec, window / 2);

    if (m.fadeIn && into < fadeDur) {
      vol = target * (into / fadeDur).clamp(0.0, 1.0);
    }
    if (m.fadeOut && remain < fadeDur) {
      vol = math.min(vol, target * (remain / fadeDur).clamp(0.0, 1.0));
    }
    return vol;
  }

  MusicTrack? _musicClipAt(double videoSec) {
    for (final clip in allMusicClips) {
      final end = clip.timelineEndSec ?? estimatedDurationSec;
      if (videoSec >= clip.timelineStartSec && videoSec < end) {
        return mergedMusicForExport;
      }
    }
    return null;
  }

  Future<void> _applyPreviewMusicVolume(double videoSec) async {
    final m = _musicClipAt(videoSec);
    final player = _previewMusic;
    if (m == null || player == null) return;
    try {
      await player.setVolume(_previewMusicVolumeAt(videoSec, m));
    } catch (_) {}
  }

  Future<void> _startPreviewMusicAt(
    double videoSec, {
    bool forceSeek = true,
  }) async {
    final m = _musicClipAt(videoSec);
    if (m == null) {
      await _stopPreviewMusic();
      return;
    }
    try {
      _previewMusic ??= AudioPlayer();
      final clipStart = m.clipStartSec;

      if (_previewMusicPath != m.path) {
        if (m.isAsset) {
          await _previewMusic!.setAsset(m.path);
        } else {
          await _previewMusic!.setFilePath(m.path);
        }
        _previewMusicPath = m.path;
      }

      final tStart = m.timelineStartSec;
      final tEnd = m.timelineEndSec ?? estimatedDurationSec;
      if (videoSec < tStart || videoSec >= tEnd) {
        await _previewMusic!.pause();
        return;
      }

      final sourceDur = m.duration?.inMilliseconds != null
          ? m.duration!.inMilliseconds / 1000.0
          : (_previewMusic!.duration?.inMilliseconds ?? 60000) / 1000.0;
      final clipEnd = (m.clipEndSec ?? sourceDur).clamp(
        clipStart + 0.1,
        sourceDur,
      );
      final clipLen = math.max(0.1, clipEnd - clipStart);
      final into = videoSec - tStart;
      final audioSec = clipStart + (into % clipLen);

      await _previewMusic!.setVolume(_previewMusicVolumeAt(videoSec, m));

      if (forceSeek || !_previewMusic!.playing) {
        await _previewMusic!.seek(
          Duration(milliseconds: (audioSec * 1000).round()),
        );
      }
      if (!_previewMusic!.playing) {
        await _previewMusic!.play();
      }
    } catch (_) {
      // Video preview still works if audio fails to load.
    }
  }

  /// Selected-photo motion plays on the GPU. No JPEG frames.
  void startLiveClip() {
    _previewTimer?.cancel();
    _previewTimer = null;
    _previewGeneration++;
    isPreviewPlaying = true;
    isPlaying = true;
    notifyListeners();
  }

  void finishLiveClip() {
    if (!isPreviewPlaying && !isPlaying) return;
    isPreviewPlaying = false;
    isPlaying = false;
    notifyListeners();
  }

  int? _pendingClockPhoto;
  double? _pendingClockFraction;
  bool _clockCallbackScheduled = false;

  void setLivePreviewClock(int photoIndex, double clipFraction) {
    if (photoIndex < 0 || photoIndex >= photos.length) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      _pendingClockPhoto = photoIndex;
      _pendingClockFraction = clipFraction;
      if (_clockCallbackScheduled) return;
      _clockCallbackScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _clockCallbackScheduled = false;
        final index = _pendingClockPhoto;
        final fraction = _pendingClockFraction;
        _pendingClockPhoto = null;
        _pendingClockFraction = null;
        if (index == null || fraction == null || index >= photos.length) {
          return;
        }
        _applyLivePreviewClock(index, fraction);
      });
      return;
    }
    _applyLivePreviewClock(photoIndex, clipFraction);
  }

  void _applyLivePreviewClock(int photoIndex, double clipFraction) {
    final start = photoFrameStartIndex(photoIndex);
    final clipFrames = frameCountForDuration(photos[photoIndex].durationSec);
    final frame = start + clipFraction.clamp(0.0, 1.0) * clipFrames;
    _setPreviewPosition(frame / previewFps);
  }

  /// Play: default None → direct (warmed cache, no Lottie). Other effects use
  /// their strip cache after selection.
  Future<void> togglePreviewPlayback() async {
    if (isPreviewPlaying) {
      stopPreviewPlayback();
      return;
    }
    if (selectedOverlayEffect != null) {
      await ensureOverlayReadyForPreview();
    }

    final isDefaultNone =
        selectedSlideTransition.type == SlideTransitionType.none;

    if (isDefaultNone) {
      // Stale holds after animation/duration edit — cache key must match.
      final needsBake =
          _previewMemoryFrames.isEmpty ||
          !isPreviewReady ||
          _previewBaseCacheKey != _buildPreviewBaseCacheKey() ||
          _previewCacheKey != _buildPreviewCacheKey(selectedSlideTransition);
      if (needsBake) {
        final pendingWarm = _defaultWarmCompleter;
        if (_isWarmingPreviewCache && pendingWarm != null) {
          if (!isPreparingPreview) {
            isPreparingPreview = true;
            notifyListeners();
          }
          await pendingWarm.future;
          isPreparingPreview = false;
          notifyListeners();
        }
        if (_previewMemoryFrames.isEmpty ||
            !isPreviewReady ||
            _previewBaseCacheKey != _buildPreviewBaseCacheKey()) {
          await ensurePreviewReady(showLoading: true);
        }
        if (_previewMemoryFrames.isEmpty) {
          await ensurePreviewReady(showLoading: true);
        }
      }
      if (_previewMemoryFrames.isEmpty) return;
      selectedPhotoIndex = null;
      isPreviewReady = true;
      isPreparingPreview = false;
      playSmoothPreview();
      return;
    }

    if (_previewMemoryFrames.isEmpty || isPreparingPreview) {
      await ensurePreviewReady(showLoading: true);
      if (_previewMemoryFrames.isEmpty) {
        await _applySlideTransitionFast(selectedSlideTransition);
      }
      if (_previewMemoryFrames.isEmpty) return;
    }
    selectedPhotoIndex = null;
    isPreviewReady = true;
    playSmoothPreview();
  }

  void playSmoothPreview() {
    if (photos.length < AppConstants.minPhotos || isProcessing) return;
    if (_previewMemoryFrames.isEmpty) return;
    isPreviewReady = true;

    _previewTimer?.cancel();
    _transitionDemoTimer?.cancel();
    _transitionDemoTimer = null;
    final generation = _previewGeneration;

    isPreviewPlaying = true;
    isPlaying = true;
    final selected = selectedPhotoIndex;
    final selectedStart = selected == null ? 0 : photoFrameStartIndex(selected);
    final selectedEnd = selected == null
        ? _previewMemoryFrames.length
        : (selectedStart + frameCountForDuration(photos[selected].durationSec))
              .clamp(0, _previewMemoryFrames.length)
              .toInt();
    previewFrameIndex = selectedStart
        .clamp(0, _previewMemoryFrames.length - 1)
        .toInt();
    _setPreviewPosition(previewFrameIndex / previewFps);
    _setPreviewFrame(_previewMemoryFrames[previewFrameIndex]);
    notifyListeners(); // play/pause icon only
    unawaited(_startPreviewMusicAt(previewPositionSec));

    // Slightly gentler than encode FPS so JPEG decode can keep up (less blink).
    // Match the baked timeline's FPS. Capping this at 90 ms made previews
    // run too fast when slideDurationSec was above roughly 2.7 seconds
    // (the configured preview FPS can be as low as 4.8 FPS).
    final frameMs = (1000 / previewFps).round().clamp(28, 250);
    var musicSyncCounter = 0;
    _previewTimer = Timer.periodic(Duration(milliseconds: frameMs), (timer) {
      if (generation != _previewGeneration || !isPreviewPlaying) {
        timer.cancel();
        return;
      }
      final next = previewFrameIndex + 1;
      if (next >= selectedEnd) {
        timer.cancel();
        _previewTimer = null;
        isPreviewPlaying = false;
        isPlaying = false;
        previewFrameIndex = selectedStart
            .clamp(0, _previewMemoryFrames.length - 1)
            .toInt();
        _setPreviewPosition(previewFrameIndex / previewFps);
        if (_previewMemoryFrames.isNotEmpty) {
          _setPreviewFrame(_previewMemoryFrames[previewFrameIndex]);
        }
        unawaited(_stopPreviewMusic());
        notifyListeners(); // stop icon
        return;
      }
      previewFrameIndex = next;
      // Only update listenables — do NOT notifyListeners (avoids full rebuild blink).
      _setPreviewPosition(next / previewFps);
      _setPreviewFrame(_previewMemoryFrames[next]);
      // Fade volume every couple of frames; full sync less often.
      musicSyncCounter++;
      if (musicSyncCounter % 2 == 0) {
        unawaited(_applyPreviewMusicVolume(previewPositionSec));
      }
      if (musicSyncCounter % 15 == 0) {
        unawaited(_startPreviewMusicAt(previewPositionSec, forceSeek: false));
      }
    });
  }

  Future<({List<Uint8List> frames, List<int> counts})?>
  _buildPreviewMemoryFrames({
    required int generation,
    required String cacheKey,
    required SlideTransitionOption transitionOption,
    bool perJunction = false,
  }) async {
    final frames = <Uint8List>[];
    final counts = <int>[];
    final (w, h) = previewSize;
    final layers = <_PreparedPhotoLayers>[];
    for (var i = 0; i < photos.length; i++) {
      if (generation != _previewGeneration) return null;
      layers.add(await _cachedPreviewLayers(i, w, h));
    }
    if (layers.length < 2) return null;
    final decoded = layers.map((e) => e.composed).toList(growable: false);

    final overlays = await _loadPreviewOverlays(w, h);
    final cursor = <int>[0];

    if (startingCard != null) {
      final cardImg = await FrameCompositor.makeTitleCard(
        card: startingCard!,
        w: w,
        h: h,
      );
      final n = frameCountForDuration(startingCard!.durationSec).clamp(4, 300);
      final cardFrames = await _encodeStill(
        cardImg,
        n,
        generation,
        overlays: overlays,
        frameCursor: cursor,
      );
      if (cardFrames == null) return null;
      frames.addAll(cardFrames);
    }

    for (var i = 0; i < decoded.length; i++) {
      if (generation != _previewGeneration) return null;
      final segment = await _renderPhotoSegment(
        index: i,
        decoded: decoded,
        layers: layers,
        generation: generation,
        transitionOption: perJunction
            ? transitionForJunction(i)
            : transitionOption,
        overlays: overlays,
        frameCursor: cursor,
      );
      if (segment == null) return null;
      counts.add(segment.length);
      frames.addAll(segment);
    }

    if (generation != _previewGeneration) return null;
    if (endingCard != null) {
      final cardImg = await FrameCompositor.makeTitleCard(
        card: endingCard!,
        w: w,
        h: h,
      );
      final n = frameCountForDuration(endingCard!.durationSec).clamp(4, 300);
      final cardFrames = await _encodeStill(
        cardImg,
        n,
        generation,
        overlays: overlays,
        frameCursor: cursor,
      );
      if (cardFrames == null) return null;
      frames.addAll(cardFrames);
    }

    if (generation != _previewGeneration) return null;
    _previewCacheKey = cacheKey;
    return (frames: frames, counts: counts);
  }

  /// Editor preview never bakes FX — live VideoPlayer layer handles it.
  Future<List<img.Image>> _loadPreviewOverlays(int w, int h) async {
    return const [];
  }

  Future<Uint8List> _previewEncodedFrame(
    img.Image image,
    List<img.Image> overlays,
    List<int> frameCursor,
  ) async {
    final baked = await _finalize(
      image,
      includeDecorativeFrame: false,
      includeTextOverlays: false,
    );
    frameCursor[0] = frameCursor[0] + 1;
    return TransitionEngine.encodePreviewFrame(baked);
  }

  Future<List<Uint8List>> _renderTransitionFramesOffThread({
    required List<img.Image> fromFrames,
    required img.Image toImage,
    required SlideTransitionOption option,
    int? frameCount,
  }) async {
    if (fromFrames.isEmpty) return const [];
    final first = fromFrames.first;
    final sources = fromFrames.every((frame) => identical(frame, first))
        ? <img.Image>[first]
        : fromFrames;
    final count = frameCount ?? fromFrames.length;
    final result = await compute(_renderTransitionBatchInWorker, {
      'fromFrames': sources
          .map(_transitionImageWorkerData)
          .toList(growable: false),
      'toImage': _transitionImageWorkerData(toImage),
      'type': option.type.index,
      'frameCount': count,
      'gridCols': option.gridCols,
      'gridRows': option.gridRows,
      'reverseDiagonal': option.reverseDiagonal,
      'topToBottom': option.topToBottom,
      'pivotNx': option.pivotNx,
      'pivotNy': option.pivotNy,
    });
    return (result['frames'] as List).cast<Uint8List>();
  }

  Future<List<Uint8List>?> _encodeStill(
    img.Image image,
    int count,
    int generation, {
    List<img.Image> overlays = const [],
    List<int>? frameCursor,
  }) async {
    if (generation != _previewGeneration) return null;
    final cursor = frameCursor ?? <int>[0];
    if (overlays.isEmpty) {
      final bytes = await _previewEncodedFrame(image, overlays, cursor);
      cursor[0] = cursor[0] + count - 1;
      return List<Uint8List>.filled(count, bytes);
    }
    final frames = <Uint8List>[];
    for (var i = 0; i < count; i++) {
      if (generation != _previewGeneration) return null;
      frames.add(await _previewEncodedFrame(image, overlays, cursor));
    }
    return frames;
  }

  Future<List<Uint8List>?> _renderPhotoSegment({
    required int index,
    required List<img.Image> decoded,
    required List<_PreparedPhotoLayers> layers,
    required int generation,
    required SlideTransitionOption transitionOption,
    List<img.Image> overlays = const [],
    List<int>? frameCursor,
  }) async {
    if (generation != _previewGeneration) return null;
    final photo = photos[index];
    final pairs = decoded.length - 1;
    final totalFrames = frameCountForDuration(photo.durationSec);
    final fullTrans = AppConstants.previewFramesPerTransition;

    final inOption = index > 0 ? transitionForJunction(index - 1) : null;
    final hasIncoming =
        inOption != null && inOption.type != SlideTransitionType.none;
    final hasOutgoing =
        index < pairs && transitionOption.type != SlideTransitionType.none;

    final (outTake, inTake) = _transitionTakes(
      totalFrames: totalFrames,
      hasOutgoing: hasOutgoing,
      hasIncoming: hasIncoming,
      fullTrans: fullTrans,
    );

    final background = photo.backgroundArgb ?? backgroundArgb;
    final (animInFrames, animOutFrames) = _splitAnimFrames(photo, totalFrames);
    final soloFrames = totalFrames - outTake - inTake;
    final photoLayers = index < layers.length ? layers[index] : null;
    final frames = <Uint8List>[];
    final cursor = frameCursor ?? <int>[0];
    Uint8List? lastBytes;
    img.Image? lastSource;

    Future<bool> pushFrame(img.Image image) async {
      if (generation != _previewGeneration) return false;
      if (overlays.isEmpty &&
          identical(image, lastSource) &&
          lastBytes != null) {
        frames.add(lastBytes!);
        cursor[0] = cursor[0] + 1;
        return true;
      }
      final bytes = await _previewEncodedFrame(image, overlays, cursor);
      if (generation != _previewGeneration) return false;
      lastSource = image;
      lastBytes = bytes;
      frames.add(bytes);
      return true;
    }

    // 1) Incoming half — start of this photo (end of previous junction strip).
    if (inTake > 0 && inOption != null) {
      if (overlays.isEmpty) {
        final rendered = await _ensureTransitionStrip(
          fromIndex: index - 1,
          toIndex: index,
          option: inOption,
          generation: generation,
        );
        if (generation != _previewGeneration || rendered == null) return null;
        final start = (rendered.length - inTake).clamp(0, rendered.length);
        frames.addAll(rendered.sublist(start));
        cursor[0] = cursor[0] + (rendered.length - start);
        lastSource = null;
        lastBytes = null;
      } else {
        final outH = AppConstants.transitionOutFrames(fullTrans);
        for (var t = 0; t < inTake; t++) {
          if (generation != _previewGeneration) return null;
          final progress = ((outH + t + 1) / fullTrans).clamp(0.0, 1.0);
          final blended = TransitionEngine.apply(
            from: decoded[index - 1],
            to: decoded[index],
            type: inOption.type,
            progress: progress,
            gridCols: inOption.gridCols,
            gridRows: inOption.gridRows,
            reverseDiagonal: inOption.reverseDiagonal,
            topToBottom: inOption.topToBottom,
            pivotNx: inOption.pivotNx,
            pivotNy: inOption.pivotNy,
          );
          final kept = await pushFrame(blended);
          if (!kept) return null;
          await Future<void>.delayed(Duration.zero);
        }
      }
    }

    // 2) Solo hold / motion of this photo.
    for (var hold = 0; hold < soloFrames; hold++) {
      if (generation != _previewGeneration) return null;
      final kept = await pushFrame(
        _animatePhotoFrame(
          source: decoded[index],
          photo: photo,
          frameIndex: inTake + hold,
          totalFrames: totalFrames,
          inFrames: animInFrames,
          outFrames: animOutFrames,
          background: background,
          layers: photoLayers,
        ),
      );
      if (!kept) return null;
      // Let taps and frames run. A tight image loop ANRs Android and the
      // process is killed ("Lost connection to device").
      await Future<void>.delayed(Duration.zero);
    }

    // 3) Outgoing half — end of this photo (start of next junction strip).
    if (outTake > 0) {
      if (overlays.isEmpty) {
        final rendered = await _ensureTransitionStrip(
          fromIndex: index,
          toIndex: index + 1,
          option: transitionOption,
          generation: generation,
        );
        if (generation != _previewGeneration || rendered == null) return null;
        final n = math.min(outTake, rendered.length);
        frames.addAll(rendered.sublist(0, n));
        cursor[0] = cursor[0] + n;
        lastSource = null;
        lastBytes = null;
      } else {
        final option = transitionOption;
        final staticFrom =
            !_photoHasMotion(photo) ||
            (animInFrames == 0 && animOutFrames == 0);
        for (var t = 0; t < outTake; t++) {
          if (generation != _previewGeneration) return null;
          final fromFrame = staticFrom
              ? decoded[index]
              : _animatePhotoFrame(
                  source: decoded[index],
                  photo: photo,
                  frameIndex: inTake + soloFrames + t,
                  totalFrames: totalFrames,
                  inFrames: animInFrames,
                  outFrames: animOutFrames,
                  background: background,
                  layers: photoLayers,
                );
          final blended = TransitionEngine.apply(
            from: fromFrame,
            to: decoded[index + 1],
            type: option.type,
            progress: (t + 1) / fullTrans,
            gridCols: option.gridCols,
            gridRows: option.gridRows,
            reverseDiagonal: option.reverseDiagonal,
            topToBottom: option.topToBottom,
            pivotNx: option.pivotNx,
            pivotNy: option.pivotNy,
          );
          final kept = await pushFrame(blended);
          if (!kept) return null;
          await Future<void>.delayed(Duration.zero);
        }
      }
    }
    return frames;
  }

  void selectFrame(String? assetPath) {
    if (selectedFrameAsset == assetPath) return;
    selectedFrameAsset = assetPath;
    // Editor shows the frame as a live overlay. Drop any JPEG preview that
    // already baked an older frame so the two cannot stack.
    if (_previewMemoryFrames.isNotEmpty ||
        previewFrameListenable.value != null) {
      stopPreviewPlayback();
      _previewMemoryFrames.clear();
      _previewSegmentCounts.clear();
      _previewCacheKey = null;
      isPreviewReady = false;
      unawaited(refreshLivePreview());
    } else {
      notifyListeners();
    }
  }

  void setDuration(double seconds) {
    slideDurationSec = seconds;
    stopPreviewPlayback();
    _invalidatePreviewCache();
    notifyListeners();
    unawaited(preparePreviewFrames());
  }

  void setMusic(MusicTrack? track) {
    splitMusicClips.clear();
    music = track?.copyWith(
      timelineStartSec: 0,
      clearTimelineEnd: true,
      clipStartSec: 0,
      clearClipEnd: true,
    );
    _previewMusicPath = null;
    if (isPreviewPlaying) {
      unawaited(_startPreviewMusicAt(previewPositionSec));
    } else {
      unawaited(_stopPreviewMusic());
    }
    notifyListeners();
    if (music != null) unawaited(_probeMusicDuration(music!));
  }

  void addLocalMusicTrack(MusicTrack track) {
    if (!localMusicTracks.any((t) => t.path == track.path)) {
      localMusicTracks.add(track);
    }
    splitMusicClips.clear();
    music = track.copyWith(
      timelineStartSec: 0,
      clearTimelineEnd: true,
      clipStartSec: 0,
      clearClipEnd: true,
    );
    _previewMusicPath = null;
    if (isPreviewPlaying) {
      unawaited(_startPreviewMusicAt(previewPositionSec));
    } else {
      unawaited(_stopPreviewMusic());
    }
    notifyListeners();
    unawaited(_probeMusicDuration(music!));
  }

  /// Resolves real file length so Edit cut handles scale to any song duration.
  Future<void> _probeMusicDuration(MusicTrack track) async {
    final player = AudioPlayer();
    try {
      final d = track.isAsset
          ? await player.setAsset(track.path)
          : await player.setFilePath(track.path);
      final resolved = d ?? player.duration;
      if (resolved == null || resolved.inMilliseconds <= 0) return;
      if (music?.path != track.path) return;
      music = music!.copyWith(duration: resolved);
      notifyListeners();
    } catch (_) {
      // Keep unknown duration; Edit sheet will retry.
    } finally {
      await player.dispose();
    }
  }

  void setMusicVolume(int volume) {
    if (music == null) return;
    final v = volume.clamp(0, 100);
    music = music!.copyWith(volume: v);
    for (var i = 0; i < splitMusicClips.length; i++) {
      splitMusicClips[i] = splitMusicClips[i].copyWith(volume: v);
    }
    notifyListeners();
  }

  /// Divide the clip under [timelineSec] into two adjacent source-preserving
  /// pieces. Returns false when the playhead is too close to either edge.
  bool splitMusicAt(double timelineSec) {
    final clips = allMusicClips;
    final index = clips.indexWhere((clip) {
      final end = clip.timelineEndSec ?? estimatedDurationSec;
      return timelineSec >= clip.timelineStartSec + 0.5 &&
          timelineSec <= end - 0.5;
    });
    if (index < 0) return false;
    final clip = clips[index];
    final clipEnd = clip.timelineEndSec ?? estimatedDurationSec;
    final sourceDuration = clip.duration == null
        ? null
        : clip.duration!.inMilliseconds / 1000.0;
    final sourceEnd = clip.clipEndSec ?? sourceDuration;
    final sourceLength = sourceEnd == null
        ? null
        : math.max(0.1, sourceEnd - clip.clipStartSec);
    final sourceAtSplit = clip.clipStartSec +
        (sourceLength == null
            ? timelineSec - clip.timelineStartSec
            : (timelineSec - clip.timelineStartSec) % sourceLength);
    final left = clip.copyWith(
      timelineEndSec: timelineSec,
      clipEndSec: sourceAtSplit,
      fadeOut: false,
    );
    final right = clip.copyWith(
      timelineStartSec: timelineSec,
      timelineEndSec: clipEnd,
      clipStartSec: sourceAtSplit,
      clipEndSec: sourceEnd,
      clearClipEnd: sourceEnd == null,
      fadeIn: false,
    );
    if (index == 0) {
      music = left;
      splitMusicClips.insert(0, right);
    } else {
      splitMusicClips[index - 1] = left;
      splitMusicClips.insert(index, right);
    }
    if (isPreviewPlaying) unawaited(_startPreviewMusicAt(previewPositionSec));
    notifyListeners();
    return true;
  }

  /// Places music on the video timeline: plays from [startSec] to [endSec].
  /// Set [notify] false while dragging handles for smooth UI (commit with notify at end).
  void setMusicTimelineRange(
    double startSec,
    double endSec, {
    bool notify = true,
  }) {
    if (music == null) return;
    final maxDur = estimatedDurationSec;
    if (maxDur <= 0.5) return;
    final minLen = 0.5;
    var start = startSec.clamp(0.0, maxDur - minLen);
    var end = endSec.clamp(start + minLen, maxDur);
    if ((music!.timelineStartSec - start).abs() < 0.001 &&
        ((music!.timelineEndSec ?? maxDur) - end).abs() < 0.001) {
      return;
    }
    music = music!.copyWith(timelineStartSec: start, timelineEndSec: end);
    if (notify) notifyListeners();
  }

  /// Slides the music clip left/right on the video timeline (keeps duration).
  void shiftMusicTimeline(double deltaSec, {bool notify = true}) {
    if (music == null || deltaSec == 0) return;
    final maxDur = estimatedDurationSec;
    final start = music!.timelineStartSec;
    final end = music!.timelineEndSec ?? maxDur;
    final len = (end - start).clamp(0.5, maxDur);
    final newStart = (start + deltaSec).clamp(0.0, maxDur - len);
    setMusicTimelineRange(newStart, newStart + len, notify: notify);
  }

  /// Trims which portion of the source audio file is used.
  void setMusicClip({
    double? clipStartSec,
    double? clipEndSec,
    bool? fadeIn,
    bool? fadeOut,
    Duration? duration,
    bool clearClipEnd = false,
  }) {
    if (music == null) return;
    music = music!.copyWith(
      clipStartSec: clipStartSec,
      clipEndSec: clipEndSec,
      clearClipEnd: clearClipEnd,
      fadeIn: fadeIn,
      fadeOut: fadeOut,
      duration: duration,
    );
    notifyListeners();
  }

  void setAspect(AspectPreset preset) {
    if (aspectRatio == preset) return;
    aspectRatio = preset;
    generatedFrames = [];
    stopPreviewPlayback();
    _invalidatePreviewCache();
    notifyListeners();
  }

  void setExportQuality(ExportQuality q) {
    exportQuality = q;
    generatedFrames = [];
    notifyListeners();
  }

  void setBackground(int argb) {
    backgroundArgb = argb;
    notifyListeners();
  }

  /// One undo step. Used by the editor Ratio/BG sheet when no photo is selected.
  void setAllPhotoBackgrounds({
    int? color,
    int? blurLevel,
    bool clearBlur = false,
    bool bakePreview = true,
  }) {
    if (photos.isEmpty) {
      if (color != null) {
        backgroundArgb = color;
        notifyListeners();
      }
      return;
    }
    _recordHistory();
    if (color != null) backgroundArgb = color;
    for (var i = 0; i < photos.length; i++) {
      photos[i] = photos[i].copyWith(
        backgroundArgb: color,
        backgroundBlurLevel: blurLevel,
        clearBackgroundBlur: clearBlur,
      );
    }
    generatedFrames = [];
    stopPreviewPlayback();
    _invalidatePreviewCache();
    notifyListeners();
    if (bakePreview && photos.length >= AppConstants.minPhotos) {
      // Must rebake — showLoading false keeps UI calm, but cache was cleared
      // so Play waits for the blur/color frames instead of stale letterbox.
      unawaited(preparePreviewFrames(showLoading: false));
    }
  }

  void setGlobalFilter(PhotoFilterPreset filter) {
    globalFilter = filter;
    for (var i = 0; i < photos.length; i++) {
      photos[i] = photos[i].copyWith(filter: filter);
    }
    notifyListeners();
  }

  void setVideoGrade(VideoGrade grade) {
    videoGrade = grade;
    notifyListeners();
  }

  void replaceStickerImageOverlays(List<SlideOverlay> replacements) {
    overlays.removeWhere(
      (overlay) => overlay.stickerImagePath?.isNotEmpty ?? false,
    );
    overlays.addAll(replacements);
    notifyListeners();
  }

  void clearStickerImageOverlays() {
    overlays.removeWhere(
      (overlay) => overlay.stickerImagePath?.isNotEmpty ?? false,
    );
    notifyListeners();
  }

  static VideoGrade _videoGradeFromJson(Map<String, dynamic>? raw) {
    if (raw == null) return const VideoGrade();
    final look = VideoLook.values
        .where((value) => value.name == raw['look'])
        .firstOrNull;
    final adjustments = <VideoAdjustment, double>{};
    final saved = raw['adjustments'];
    if (saved is Map) {
      for (final entry in saved.entries) {
        final key = VideoAdjustment.values
            .where((value) => value.name == entry.key)
            .firstOrNull;
        if (key != null && entry.value is num) {
          adjustments[key] = (entry.value as num).toDouble();
        }
      }
    }
    return VideoGrade(
      look: look ?? VideoLook.normal,
      strength: (raw['strength'] as num?)?.toDouble() ?? 1,
      adjustments: adjustments,
      curve:
          (raw['curve'] as List?)
              ?.whereType<num>()
              .map((value) => value.toDouble())
              .toList() ??
          const [0, 0, 0],
      wheel: Offset(
        (raw['wheelX'] as num?)?.toDouble() ?? 0,
        (raw['wheelY'] as num?)?.toDouble() ?? 0,
      ),
    );
  }

  void setStartingCard(TitleCard? card) {
    startingCard = card;
    notifyListeners();
  }

  void setEndingCard(TitleCard? card) {
    endingCard = card;
    notifyListeners();
  }

  @override
  void addOverlay(SlideOverlay overlay) {
    overlays.add(overlay);
    // Text/FX overlays are live-composited — never wipe JPEG/strip caches
    // (doing so + Slide tap rebake was OOM / Lost connection to device).
    notifyListeners();
  }

  @override
  void updateOverlay(SlideOverlay overlay) {
    final i = overlays.indexWhere((e) => e.id == overlay.id);
    if (i < 0) return;
    overlays[i] = overlay;
    notifyListeners();
  }

  @override
  void removeOverlay(String id) {
    overlays.removeWhere((e) => e.id == id);
    notifyListeners();
  }

  void clearOverlays() {
    overlays.clear();
    notifyListeners();
  }

  Future<img.Image> _preparePhoto(SlideshowPhoto photo, int w, int h) async {
    return (await _preparePhotoLayers(photo, w, h)).composed;
  }

  Future<_PreparedPhotoLayers> _preparePhotoLayers(
    SlideshowPhoto photo,
    int w,
    int h, {
    bool applyVideoGrade = false,
  }) async {
    final bytes = await File(photo.path).readAsBytes();
    // Full-resolution JPEG decode, filtering and resize can take long enough
    // to trigger an Android ANR when run on the UI isolate (especially after
    // selecting several recent photos). Do that work in a worker isolate.
    final workerArgs = <String, Object>{
      'bytes': bytes,
      'filter': photo.filter.index,
      'width': w,
      'height': h,
      'photoBackground': photo.backgroundArgb ?? backgroundArgb,
      'cropAspectRatio': photo.cropAspectRatio ?? 0.0,
      'cropLeft': photo.cropLeft,
      'cropTop': photo.cropTop,
      'cropWidth': photo.cropWidth,
      'cropHeight': photo.cropHeight,
      'cropDegrees': photo.cropDegrees,
      'mirrored': photo.mirrored,
      'flipped': photo.flipped,
      'rotationQuarterTurns': photo.rotationQuarterTurns,
    };
    if (applyVideoGrade) {
      workerArgs['videoGradeMatrix'] = videoGrade.colorMatrix;
    }
    final blurLevel = photo.backgroundBlurLevel;
    if (blurLevel != null) {
      workerArgs['backgroundBlurLevel'] = blurLevel;
    }
    final prepared = await compute(_preparePhotoInWorker, workerArgs);
    final composed = TransitionEngine.decode(prepared['composed'] as Uint8List);
    final background = TransitionEngine.decode(
      prepared['background'] as Uint8List,
    );
    final subject = img.decodeImage(prepared['subject'] as Uint8List);
    if (composed == null || background == null || subject == null) {
      throw Exception('Could not decode ${photo.path}');
    }
    return _PreparedPhotoLayers(
      composed: composed,
      background: background,
      subject: subject,
      subjectDx: prepared['subjectDx'] as int,
      subjectDy: prepared['subjectDy'] as int,
    );
  }

  /// [includeDecorativeFrame] is true for export. Editor preview keeps the
  /// decorative frame as a live Image overlay so switching frames never stacks.
  ///
  /// [includeTextOverlays] must stay false for editor preview — text is drawn
  /// by [LiveTextOverlaysLayer]. Baking both causes a ghost duplicate when moving.
  Future<img.Image> _finalize(
    img.Image frame, {
    bool includeDecorativeFrame = true,
    bool includeTextOverlays = true,
  }) {
    return FrameCompositor.bakeOverlays(
      base: frame,
      frameAsset: includeDecorativeFrame ? selectedFrameAsset : null,
      overlays: includeTextOverlays ? List.of(overlays) : const [],
    );
  }

  /// Returns `false` if [cancelExport] aborted the bake.
  Future<bool> generatePreviewFrames({
    void Function(double)? onProgress,
  }) async {
    if (photos.length < AppConstants.minPhotos) return false;
    final gen = ++_exportGeneration;
    bool cancelled() => gen != _exportGeneration;
    isProcessing = true;
    processProgress = 0;
    notifyListeners();

    try {
      final dir = await getTemporaryDirectory();
      final outDir = Directory(p.join(dir.path, 'slideshow_frames'));
      if (await outDir.exists()) {
        await outDir.delete(recursive: true);
      }
      await outDir.create(recursive: true);
      if (cancelled()) return false;

      final (w, h) = outputSize;
      final photoLayers = <_PreparedPhotoLayers>[];
      for (final photo in photos) {
        if (cancelled()) return false;
        photoLayers.add(
          await _preparePhotoLayers(photo, w, h, applyVideoGrade: true),
        );
      }
      if (photoLayers.length < 2) {
        throw Exception('Could not decode enough photos');
      }
      final decoded = photoLayers
          .map((e) => e.composed)
          .toList(growable: false);

      // Bake FX with the same JPEG proxies + screenBlend as live preview so
      // export does not pick up FFmpeg full-res screen haze.
      final exportEffects =
          <
            ({
              OverlayEffect effect,
              List<File> files,
              double start,
              double end,
              bool edge,
            })
          >[];
      final exportEffectSpecs =
          <({OverlayEffect? effect, double start, double end, bool edge})>[];
      if (isEffectOverlayEnabled && selectedOverlayEffect != null) {
        exportEffectSpecs.add((
          effect: selectedOverlayEffect,
          start: overlayTimelineStartSec,
          end: overlayTimelineEndSec ?? estimatedDurationSec,
          edge: false,
        ));
      }
      if (startingRevealEffect != null) {
        exportEffectSpecs.add((
          effect: startingRevealEffect,
          start: 0,
          end: math.min(estimatedDurationSec, startingRevealDurationSec),
          edge: true,
        ));
      }
      if (endingRevealEffect != null) {
        exportEffectSpecs.add((
          effect: endingRevealEffect,
          start: math.max(0.0, estimatedDurationSec - endingRevealDurationSec),
          end: estimatedDurationSec,
          edge: true,
        ));
      }
      final (ew, eh) = EffectOverlayService.cappedSize(w, h, maxSide: 720);
      for (var spec in exportEffectSpecs) {
        var effect = spec.effect!;
        if (effect.isRemote &&
            (effect.assetPath.isEmpty ||
                !File(effect.assetPath).existsSync())) {
          effect = await EffectsCatalogApi.ensureLocalFiles(effect);
          if (!spec.edge) selectedOverlayEffect = effect;
        }
        final files = await EffectOverlayService.previewFrames(
          effect: effect,
          width: ew,
          height: eh,
        );
        if (!spec.edge &&
            overlaySourceDurationSec == null &&
            files.isNotEmpty) {
          overlaySourceDurationSec =
              files.length / EffectOverlayService.previewFps;
        }
        exportEffects.add((
          effect: effect,
          files: files,
          start: spec.start,
          end: spec.end,
          edge: spec.edge,
        ));
      }

      // ---- Export speed: bake static layers once (was redone every frame) ----
      img.Image? decorativeFrame;
      final frameAsset = selectedFrameAsset;
      if (frameAsset != null) {
        final data = await rootBundle.load(frameAsset);
        final decodedFrame = img.decodeImage(data.buffer.asUint8List());
        if (decodedFrame != null) {
          decorativeFrame = img.copyResize(
            decodedFrame,
            width: w,
            height: h,
            interpolation: img.Interpolation.linear,
          );
        }
      }

      img.Image? overlayPlate;
      if (overlays.isNotEmpty) {
        final blank = img.Image(width: w, height: h, numChannels: 4);
        overlayPlate = await FrameCompositor.bakeOverlays(
          base: blank,
          frameAsset: null,
          overlays: List.of(overlays),
        );
      }

      // Decode+resize each FX frame once; reuse across timeline frames.
      final fxCaches = exportEffects
          .map((effect) => List<img.Image?>.filled(effect.files.length, null))
          .toList(growable: false);

      final frames = <File>[];
      var frameIndex = 0;
      final pairs = decoded.length - 1;
      var lastProgressReport = -1;

      Future<img.Image> applyExportEffect(img.Image image) async {
        final t = frameIndex / exportFps;
        var result = image;
        for (var i = 0; i < exportEffects.length; i++) {
          final layer = exportEffects[i];
          if (layer.files.isEmpty ||
              t < layer.start ||
              t >= layer.end ||
              (!layer.edge && !isEffectVisibleAt(t))) {
            continue;
          }
          final local = layer.edge ? t - layer.start : effectLocalSecAt(t);
          final idx =
              (local * EffectOverlayService.previewFps).floor() %
              layer.files.length;
          var fx = fxCaches[i][idx];
          if (fx == null) {
            fx = TransitionEngine.decode(await layer.files[idx].readAsBytes());
            if (fx != null && (fx.width != w || fx.height != h)) {
              fx = img.copyResize(
                fx,
                width: w,
                height: h,
                interpolation: img.Interpolation.linear,
              );
            }
            fxCaches[i][idx] = fx;
          }
          if (fx != null) {
            result = EffectOverlayService.compose(
              result,
              fx,
              blend: layer.effect.blend,
            );
          }
        }
        return result;
      }

      Future<void> writeFrame(img.Image image) async {
        if (cancelled()) return;
        // Live stack: photo → decorative frame → FX → text.
        // Text/frame are prebaked — only composite (no Flutter canvas per frame).
        var out = img.Image.from(image);
        if (decorativeFrame != null) {
          img.compositeImage(out, decorativeFrame);
        }
        out = await applyExportEffect(out);
        if (overlayPlate != null) {
          img.compositeImage(out, overlayPlate);
        }
        if (cancelled()) return;
        final file = File(
          p.join(
            outDir.path,
            'img${frameIndex.toString().padLeft(5, '0')}.jpg',
          ),
        );
        await file.writeAsBytes(TransitionEngine.encodeJpeg(out, quality: 78));
        frames.add(file);
        frameIndex++;
      }

      // Starting title card
      var introFrames = 0;
      if (startingCard != null) {
        introFrames = exportFrameCountForDuration(startingCard!.durationSec);
      }

      final endingFrames = endingCard == null
          ? 0
          : exportFrameCountForDuration(endingCard!.durationSec);
      final totalFramesEstimate =
          introFrames +
          photos.fold<int>(
            0,
            (total, photo) =>
                total + exportFrameCountForDuration(photo.durationSec),
          ) +
          endingFrames;

      void reportProgress() {
        if (totalFramesEstimate <= 0) return;
        final pct = ((frameIndex / totalFramesEstimate) * 100).floor();
        if (pct == lastProgressReport) return;
        lastProgressReport = pct;
        processProgress = (frameIndex / totalFramesEstimate).clamp(0.0, 1.0);
        onProgress?.call(processProgress);
      }

      if (startingCard != null) {
        final cardImg = await FrameCompositor.makeTitleCard(
          card: startingCard!,
          w: w,
          h: h,
        );
        for (var i = 0; i < introFrames; i++) {
          await writeFrame(cardImg);
          reportProgress();
        }
      }

      for (var i = 0; i < decoded.length; i++) {
        final outOption = transitionForJunction(i);
        final inOption = i > 0 ? transitionForJunction(i - 1) : null;
        final photo = photos[i];
        final totalFrames = exportFrameCountForDuration(photo.durationSec);
        final fullTrans = AppConstants.framesPerTransition;
        final hasIncoming =
            inOption != null && inOption.type != SlideTransitionType.none;
        final hasOutgoing =
            i < pairs && outOption.type != SlideTransitionType.none;
        final (outTake, inTake) = _transitionTakes(
          totalFrames: totalFrames,
          hasOutgoing: hasOutgoing,
          hasIncoming: hasIncoming,
          fullTrans: fullTrans,
        );
        final background = photo.backgroundArgb ?? backgroundArgb;
        final (animInFrames, animOutFrames) = _splitAnimFrames(
          photo,
          totalFrames,
          forExport: true,
        );
        final soloFrames = totalFrames - outTake - inTake;

        // Incoming half at start of this photo.
        if (inTake > 0 && inOption != null) {
          final outH = AppConstants.transitionOutFrames(fullTrans);
          for (var t = 0; t < inTake; t++) {
            if (cancelled()) return false;
            final progress = ((outH + t + 1) / fullTrans).clamp(0.0, 1.0);
            final blended = TransitionEngine.apply(
              from: decoded[i - 1],
              to: decoded[i],
              type: inOption.type,
              progress: progress,
              gridCols: inOption.gridCols,
              gridRows: inOption.gridRows,
              reverseDiagonal: inOption.reverseDiagonal,
              topToBottom: inOption.topToBottom,
              pivotNx: inOption.pivotNx,
              pivotNy: inOption.pivotNy,
            );
            await writeFrame(blended);
            reportProgress();
          }
        }

        for (var hold = 0; hold < soloFrames; hold++) {
          if (cancelled()) return false;
          await writeFrame(
            _animatePhotoFrame(
              source: decoded[i],
              photo: photo,
              frameIndex: inTake + hold,
              totalFrames: totalFrames,
              inFrames: animInFrames,
              outFrames: animOutFrames,
              background: background,
              layers: photoLayers[i],
            ),
          );
          reportProgress();
        }

        // Outgoing half at end of this photo.
        if (outTake > 0) {
          for (var t = 0; t < outTake; t++) {
            if (cancelled()) return false;
            final progress = (t + 1) / fullTrans;
            final fromFrame = _animatePhotoFrame(
              source: decoded[i],
              photo: photo,
              frameIndex: inTake + soloFrames + t,
              totalFrames: totalFrames,
              inFrames: animInFrames,
              outFrames: animOutFrames,
              background: background,
              layers: photoLayers[i],
            );
            final blended = TransitionEngine.apply(
              from: fromFrame,
              to: decoded[i + 1],
              type: outOption.type,
              progress: progress,
              gridCols: outOption.gridCols,
              gridRows: outOption.gridRows,
              reverseDiagonal: outOption.reverseDiagonal,
              topToBottom: outOption.topToBottom,
              pivotNx: outOption.pivotNx,
              pivotNy: outOption.pivotNy,
            );
            await writeFrame(blended);
            reportProgress();
          }
        }
      }

      if (cancelled()) return false;

      if (endingCard != null) {
        final cardImg = await FrameCompositor.makeTitleCard(
          card: endingCard!,
          w: w,
          h: h,
        );
        final n = endingFrames;
        for (var i = 0; i < n; i++) {
          if (cancelled()) return false;
          await writeFrame(cardImg);
          reportProgress();
        }
      }

      if (cancelled()) return false;

      generatedFrames = frames;
      if (frames.isNotEmpty) {
        final selectedStart = selectedPhotoIndex == null
            ? 0
            : photoFrameStartIndex(selectedPhotoIndex!);
        previewFrameIndex = selectedStart.clamp(0, frames.length - 1).toInt();
        previewFrameBytes = await frames[previewFrameIndex].readAsBytes();
      }
      processProgress = 1;
      return true;
    } finally {
      if (gen == _exportGeneration) {
        isProcessing = false;
        notifyListeners();
      }
    }
  }

  int _sharpenToken = 0;

  /// Gallery Next only copies a small thumb so the editor opens immediately.
  /// This replaces each thumb with a sharp preview file after the screen is up.
  Future<void> sharpenPhotoSources() async {
    final token = ++_sharpenToken;
    for (var i = 0; i < photos.length; i++) {
      if (token != _sharpenToken) return;
      final photo = photos[i];
      try {
        final file = File(photo.path);
        if (!await file.exists()) continue;
        if (await file.length() > 350 * 1024) continue;
        final asset = await AssetEntity.fromId(photo.id);
        if (asset == null || token != _sharpenToken) continue;
        final bytes = await asset
            .thumbnailDataWithSize(const ThumbnailSize(1800, 1800), quality: 93)
            .timeout(const Duration(seconds: 8));
        if (bytes == null || bytes.length < await file.length()) continue;
        if (token != _sharpenToken || i >= photos.length) return;
        if (photos[i].id != photo.id) continue;
        final dest = File('${photo.path}.sharp.jpg');
        await dest.writeAsBytes(bytes, flush: true);
        photos[i] = photos[i].copyWith(path: dest.path);
        await FileImage(file).evict();
        // Path change invalidates pixel keys — refresh quietly (no Lottie).
        while (_decodedPreviewKeys.length <= i) {
          _decodedPreviewKeys.add('');
        }
        if (i < _decodedPreviewKeys.length) _decodedPreviewKeys[i] = '';
        notifyListeners();
      } catch (_) {}
    }
    if (token == _sharpenToken && photos.length >= AppConstants.minPhotos) {
      unawaited(warmPreviewCache());
    }
  }

  /// Quick single-frame preview for live UI without full render.
  Future<void> refreshLivePreview() async {
    if (photos.isEmpty) {
      _setPreviewFrame(null);
      notifyListeners();
      return;
    }
    try {
      final (w, h) = previewSize;
      final index = selectedPhotoIndex ?? 0;
      final prepared = await _preparePhoto(photos[index], w, h);
      final baked = await _finalize(
        prepared,
        includeDecorativeFrame: false,
        includeTextOverlays: false,
      );
      _setPreviewFrame(TransitionEngine.encodePreviewFrame(baked));
      notifyListeners();
    } catch (_) {
      // Keep previous preview on failure.
    }
  }

  /// Paused timeline scrub. Updates the clock and the visible preview.
  void seekPreviewSeconds(double sec) {
    if (isPreviewPlaying || photos.isEmpty) return;
    final duration = estimatedDurationSec;
    final clamped = duration <= 0 ? 0.0 : sec.clamp(0.0, duration).toDouble();
    _setPreviewPosition(clamped);
    if (isPreviewReady && _previewMemoryFrames.isNotEmpty) {
      if (scrubLive.value != null) scrubLive.value = null;
      final index = (clamped * previewFps)
          .round()
          .clamp(0, _previewMemoryFrames.length - 1)
          .toInt();
      if (index == previewFrameIndex && previewFrameListenable.value != null) {
        return;
      }
      previewFrameIndex = index;
      _setPreviewFrame(_previewMemoryFrames[index]);
      return;
    }
    var t = clamped - (startingCard?.durationSec ?? 0);
    if (t < 0) {
      scrubLive.value = (index: 0, fraction: 0);
      return;
    }
    for (var i = 0; i < photos.length; i++) {
      final span = photos[i].durationSec;
      if (t <= span || i == photos.length - 1) {
        final fraction = span <= 0 ? 0.0 : (t / span).clamp(0.0, 1.0);
        final current = scrubLive.value;
        if (current != null &&
            current.index == i &&
            (current.fraction - fraction).abs() < 0.008) {
          return;
        }
        scrubLive.value = (index: i, fraction: fraction);
        return;
      }
      t -= span;
    }
  }

  double get estimatedDurationSec {
    if (photos.length < 2) return 0;
    return photos.fold<double>(0, (total, photo) => total + photo.durationSec) +
        (startingCard?.durationSec ?? 0) +
        (endingCard?.durationSec ?? 0);
  }
}

class _EditorSnapshot {
  final List<SlideshowPhoto> photos;
  final String transitionId;
  final Map<String, String> junctionTransitionIds;
  final int? selectedPhotoIndex;

  _EditorSnapshot({
    required this.photos,
    required this.transitionId,
    required this.junctionTransitionIds,
    required this.selectedPhotoIndex,
  });
}
