import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../core/constants/app_constants.dart';
import '../core/responsive/app_responsive.dart';
import '../core/theme/app_theme.dart';
import '../models/models.dart';
import '../models/music_timeline.dart';
import '../models/sticker_timeline.dart';
import '../models/video_grade.dart';
import '../models/video_reveal_anim.dart';
import '../services/effect_overlay_service.dart';
import '../services/draft_service.dart';
import '../services/effects_catalog_api.dart';
import '../services/video_export_service.dart';
import '../services/transition_catalog_api.dart';
import '../services/fx_catalog_api.dart';
import '../services/text_overlay_host.dart';
import '../widgets/editTool_sheet.dart';
import '../widgets/editor_media_sheets.dart';
import '../widgets/frame_picker_panel.dart';
import '../widgets/media_thumb.dart';
import '../widgets/music_edit_sheet.dart';
import '../widgets/preparing_preview_overlay.dart';
import '../widgets/text_tools_sheet.dart';
import '../widgets/video_canvas.dart';
import '../widgets/video_filter_sheet.dart';
import '../widgets/video_grade_preview.dart';
import '../widgets/video_sticker_sheet.dart';
import '../widgets/video_transition.dart';
import 'video_resize_screen.dart';

enum VideoEditorTool {
  edit,
  text,
  music,
  effects,
  filters,
  sticker,
  frame,
  aspectRatio,
  background,
}

/// Tools shown when a timeline clip is selected (CapCut-style).
enum _ClipEditTool { split, volume, animation, delete, speed, crop, replace }

enum _VideoAnimPhase { inAnimation, outAnimation }

/// CapCut Background tools navbar: Color / Image / Blur.
enum _VideoBgTool { color, image, blur }

class _PlacedVideoSticker {
  _PlacedVideoSticker({
    required this.id,
    required this.image,
    this.nx = 0.72,
    this.ny = 0.22,
    this.scale = 1,
    this.startSec = 0,
    this.endSec = double.infinity,
    this.mirrored = false,
    this.quarterTurns = 0,
  });

  final String id;
  final ImageProvider image;
  double nx;
  double ny;
  double scale;
  double startSec;
  double endSec;
  bool mirrored;
  int quarterTurns;

  _PlacedVideoSticker copy() => _PlacedVideoSticker(
    id: id,
    image: image,
    nx: nx,
    ny: ny,
    scale: scale,
    startSec: startSec,
    endSec: endSec,
    mirrored: mirrored,
    quarterTurns: quarterTurns,
  );
}

/// CapCut-style video editor chrome with ClipCraft (slideshow) colors.
class VideoEditorScreen extends StatefulWidget {
  const VideoEditorScreen({
    super.key,
    required this.videoPaths,
    this.initialDraft,
  });

  final List<String> videoPaths;
  final Map<String, dynamic>? initialDraft;

  @override
  State<VideoEditorScreen> createState() => _VideoEditorScreenState();
}

class _VideoEditorScreenState extends State<VideoEditorScreen> {
  late List<String> _clips;
  static const CutTransition _noCut = (
    video: null,
    seconds: cutTransitionMaxSeconds,
  );
  final _cuts = <CutTransition>[];
  int? _editingCut;
  int _cutRequest = 0;
  bool _applyAllCuts = false;
  CutTransition _draftCut = _noCut;
  VideoPlayerController? _controller;
  String? _previewClipPath;
  (Size, String?)? _heldPreviewFrame;
  // Keep at most one extra decoder for a cut to an adjacent clip.
  (String, Future<VideoPlayerController?>)? _standbyPreview;
  bool _canPreloadPreview = true;
  Future<void> _previewLoadChain = Future.value();
  int _clipLoadGen = 0;
  int _activeIndex = 0;

  /// Null = deselected (initial). Selected → CapCut white handles + clip tools bar.
  int? _selectedClipIndex;
  bool _ready = false;
  bool _playing = false;
  VideoEditorTool? _tool;

  /// Trim window per clip index (CapCut cut/resize). Null = natural edge.
  final List<double?> _clipTrimIn = [];
  final List<double?> _clipTrimOut = [];
  double? _liveTrimIn;
  double? _liveTrimOut;
  bool _trimDragging = false;

  /// Original clip audio level per index (0.0–1.0).
  final List<double> _clipVolumes = [];

  /// Per-clip speed (duration-capped). Timeline length = source / speed.
  final List<double> _clipSpeeds = [];

  /// CapCut “Change audio pitch” per clip (UI + export hint).
  final List<bool> _clipChangePitch = [];

  /// CapCut Resize (crop/rotate) per clip — null = identity.
  final List<VideoClipCrop?> _clipCrops = [];

  /// Opening reveal animation id per clip (null = none). CapCut “In”.
  final List<String?> _clipRevealIds = [];

  /// User duration for In-anim (CapCut slider). Null = asset default.
  final List<double?> _clipRevealDurSec = [];

  /// Ending reveal animation id per clip (null = none). CapCut “Out”.
  final List<String?> _clipOutRevealIds = [];

  /// User duration for Out-anim. Null = asset default.
  final List<double?> _clipOutRevealDurSec = [];
  double? _revealDurDrag;
  bool _animSheetOpen = false;

  /// CapCut Speed sheet — same inline green-area pattern as Animation.
  bool _speedSheetOpen = false;
  double _speedDraft = 1.0;
  bool _pitchDraft = false;
  double _speedCommittedOnOpen = 1.0;
  bool _pitchCommittedOnOpen = false;
  bool _speedPreviewLoading = false;
  bool _speedPreviewReady = true;
  int _speedPrepareGen = 0;
  _VideoAnimPhase _animPhase = _VideoAnimPhase.inAnimation;

  bool get _clipEditorSheetOpen => _animSheetOpen || _speedSheetOpen;

  /// CapCut In-anim: disk frames + decoded ui.Images (smooth, no Image.file blink).
  final Map<String, String> _revealAssetFiles = {};
  final Map<String, List<String>> _revealFrameFiles = {};
  final Map<String, Future<List<String>>> _revealFrameJobs = {};
  final Map<String, List<ui.Image>> _revealImages = {};
  final Map<String, Future<List<ui.Image>>> _revealImageJobs = {};

  /// Asset size fingerprint for decoded images (invalidate after FX rebuild).
  final Map<String, String> _revealImageCacheKeys = {};
  bool _revealOverlayActive = false;
  String? _activeRevealId;
  int _revealFrameIndex = 0;

  /// Frame index only — avoids rebuilding the whole editor every FX tick.
  final ValueNotifier<int> _revealFrameTick = ValueNotifier(0);

  /// True after last clip finishes — stay on last frame (don't loop seek→In).
  bool _stoppedAtClipEnd = false;

  /// CapCut Animation sheet: prepare FX → loading → ready → play only FX window.
  bool _animPreviewLoading = false;
  bool _animPreviewReady = false;
  bool _animPreviewPlaying = false;
  int _animPreviewGen = 0;

  bool get _hasAnimSheetSelection {
    final sel = _selectedClipIndex;
    if (sel == null) return false;
    if (_animPhase == _VideoAnimPhase.outAnimation) {
      return sel < _clipOutRevealIds.length && _clipOutRevealIds[sel] != null;
    }
    return sel < _clipRevealIds.length && _clipRevealIds[sel] != null;
  }

  bool get _playButtonEnabled {
    if (_loadingClip) return _playing;
    if (!_ready || _animPreviewLoading || _speedPreviewLoading) return false;
    // After speed change, stay disabled until prepare finishes (even if sheet closed).
    if (!_speedPreviewReady) return false;
    // Music picker: audition only — top play stays off until ✓ commits.
    if (_tool == VideoEditorTool.music) return false;
    if (_animSheetOpen && _hasAnimSheetSelection) return _animPreviewReady;
    return true;
  }

  void _clearAnimPreviewState({bool stopOverlay = false}) {
    _animPreviewGen++;
    _animPreviewLoading = false;
    _animPreviewReady = false;
    _animPreviewPlaying = false;
    if (stopOverlay) _stopRevealOverlay();
  }

  void _ensureTrimSlots() {
    while (_cuts.length < _clips.length - 1) {
      _cuts.add(_noCut);
    }
    while (_clipTrimIn.length < _clips.length) {
      _clipTrimIn.add(null);
      _clipTrimOut.add(null);
    }
    while (_clipTrimIn.length > _clips.length) {
      _clipTrimIn.removeLast();
      _clipTrimOut.removeLast();
    }
    while (_clipVolumes.length < _clips.length) {
      _clipVolumes.add(1.0);
    }
    while (_clipVolumes.length > _clips.length) {
      _clipVolumes.removeLast();
    }
    while (_clipSpeeds.length < _clips.length) {
      _clipSpeeds.add(1.0);
    }
    while (_clipSpeeds.length > _clips.length) {
      _clipSpeeds.removeLast();
    }
    while (_clipChangePitch.length < _clips.length) {
      _clipChangePitch.add(false);
    }
    while (_clipChangePitch.length > _clips.length) {
      _clipChangePitch.removeLast();
    }
    while (_clipRevealIds.length < _clips.length) {
      _clipRevealIds.add(null);
      _clipRevealDurSec.add(null);
    }
    while (_clipRevealIds.length > _clips.length) {
      _clipRevealIds.removeLast();
      if (_clipRevealDurSec.isNotEmpty) _clipRevealDurSec.removeLast();
    }
    while (_clipRevealDurSec.length < _clips.length) {
      _clipRevealDurSec.add(null);
    }
    while (_clipRevealDurSec.length > _clips.length) {
      _clipRevealDurSec.removeLast();
    }
    while (_clipOutRevealIds.length < _clips.length) {
      _clipOutRevealIds.add(null);
      _clipOutRevealDurSec.add(null);
    }
    while (_clipOutRevealIds.length > _clips.length) {
      _clipOutRevealIds.removeLast();
      if (_clipOutRevealDurSec.isNotEmpty) _clipOutRevealDurSec.removeLast();
    }
    while (_clipOutRevealDurSec.length < _clips.length) {
      _clipOutRevealDurSec.add(null);
    }
    while (_clipOutRevealDurSec.length > _clips.length) {
      _clipOutRevealDurSec.removeLast();
    }
    while (_clipCrops.length < _clips.length) {
      _clipCrops.add(null);
      _canvases.add(VideoCanvasSettings());
    }
    while (_clipCrops.length > _clips.length) {
      _clipCrops.removeLast();
      _canvases.removeLast();
    }
  }

  VideoClipCrop? _cropFor(int index) {
    _ensureTrimSlots();
    if (index < 0 || index >= _clipCrops.length) return null;
    return _clipCrops[index];
  }

  double _volumeFor(int index) {
    _ensureTrimSlots();
    if (index < 0 || index >= _clipVolumes.length) return 1.0;
    return _clipVolumes[index].clamp(0.0, 1.0);
  }

  /// Duration-based max (20s → 1.5x). While Speed sheet open, live draft drives strip.
  double _speedFor(int index) {
    _ensureTrimSlots();
    if (_speedSheetOpen && _selectedClipIndex == index) {
      final maxS = _ClipSpeedLimits.selectMax(_sourceSpan(index));
      return _speedDraft.clamp(_ClipSpeedLimits.minSpeed, maxS);
    }
    if (index < 0 || index >= _clipSpeeds.length) return 1.0;
    // Splitting a fast clip must preserve the committed rate on both halves.
    return _clipSpeeds[index].clamp(_ClipSpeedLimits.minSpeed, 100.0);
  }

  /// Preview rate matches timeline speed (clamped to device-safe range).
  double _previewPlaybackRate(double speed) =>
      speed.clamp(_ClipSpeedLimits.minSpeed, 100.0);

  VideoRevealAnim? _revealFor(int index) {
    _ensureTrimSlots();
    if (index < 0 || index >= _clipRevealIds.length) return null;
    return FxCatalogApi.byId(_clipRevealIds[index]);
  }

  VideoRevealAnim? _outRevealFor(int index) {
    _ensureTrimSlots();
    if (index < 0 || index >= _clipOutRevealIds.length) return null;
    return FxCatalogApi.byId(_clipOutRevealIds[index]);
  }

  /// CapCut In duration: user slider, else asset length (clamped to clip).
  double _revealDurationFor(int index) {
    final anim = _revealFor(index);
    if (anim == null) return 0;
    final maxSec = math.max(0.5, _visibleDuration(index));
    final raw =
        (_revealDurDrag != null &&
            _selectedClipIndex == index &&
            _animPhase == _VideoAnimPhase.inAnimation)
        ? _revealDurDrag!
        : (_clipRevealDurSec[index] ?? anim.durationSec);
    return raw.clamp(0.5, math.min(maxSec, 5.0)).toDouble();
  }

  /// CapCut Out duration at clip end.
  double _outRevealDurationFor(int index) {
    final anim = _outRevealFor(index);
    if (anim == null) return 0;
    final maxSec = math.max(0.5, _visibleDuration(index));
    final raw =
        (_revealDurDrag != null &&
            _selectedClipIndex == index &&
            _animPhase == _VideoAnimPhase.outAnimation)
        ? _revealDurDrag!
        : (_clipOutRevealDurSec[index] ?? anim.durationSec);
    return raw.clamp(0.5, math.min(maxSec, 5.0)).toDouble();
  }

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  AspectPreset? _aspectPreset;
  // The first clip sets the project format, including across playback cuts.
  final Map<String, double> _sourceRatios = {};
  double get _originalRatio => _sourceRatios[_clips.first] ?? 9 / 16;
  bool _expandedFilters = false;
  VideoGrade _savedGrade = const VideoGrade();
  VideoGrade _draftGrade = const VideoGrade();
  String? _selectedFrameAsset;
  bool get _filterSheetOpen => _tool == VideoEditorTool.filters;

  /// Committed music on the timeline (after Music ✓).
  MusicTrack? _music;

  /// Other committed clips; [_music] is the clip selected for editing.
  final List<MusicTrack> _otherMusicTracks = [];
  bool _addingMusic = false;
  MusicTrack? _bgmTrack;
  bool _autoBgmSyncing = false;
  Future<void> _bgmSyncQueue = Future<void>.value();
  int _bgmSyncRequest = 0;

  List<MusicTrack> get _allMusicTracks =>
      [?_music, ..._otherMusicTracks]
        ..sort((a, b) => a.timelineStartSec.compareTo(b.timelineStartSec));

  /// Draft selection while the Music picker is open (audition only).
  MusicTrack? _musicDraft;
  final List<MusicTrack> _localMusicTracks = [];

  /// VideoPlayer uses `mixWithOthers`, so the music player can activate the
  /// audio session and still mix with the source video's soundtrack.
  final AudioPlayer _bgmPlayer = AudioPlayer(
    handleInterruptions: false,
    handleAudioSessionActivation: true,
  );
  String? _bgmPath;
  bool _musicToolsOpen = false;
  bool _musicTrackSelected = false;
  bool _musicVolumeOpen = false;
  bool _musicEditOpen = false;

  /// True while dragging music trim handles (locks filmstrip scroll).
  bool _musicTrimDragging = false;
  bool _effectTrimDragging = false;
  OverlayEffect? _overlayEffect;
  final List<_PlacedVideoSticker> _placedStickers = [];
  String? _selectedStickerId;
  bool _stickerTrimDragging = false;
  bool _expandedStickers = false;
  List<_PlacedVideoSticker> _stickersBeforeEdit = const [];

  /// Effect span on the project timeline (CapCut clip start/end).
  double _effectStartSec = 0;
  double? _effectEndSec;
  bool _effectsToolsOpen = false;
  bool _effectsTrackSelected = false;
  bool _effectPreviewLoading = false;
  final _canvases = <VideoCanvasSettings>[];
  VideoCanvasSettings get _canvas =>
      _canvases[_activeIndex.clamp(0, _canvases.length - 1)];
  final _diamondProgress = ValueNotifier<double>(0);

  /// CapCut Background tools (Back · Color · Image · Blur).
  bool _bgToolsOpen = false;
  _VideoBgTool? _bgToolSheet;

  static const _bgBlurSigmas = <double>[0, 1.2, 2.4, 4, 6.5];
  late final TextEditingController _textFieldController;
  late final FocusNode _textFocusNode;
  final TextOverlayStore _textOverlays = TextOverlayStore();
  bool _textToolsOpen = false;
  String? _selectedTextOverlayId;

  bool get _mediaToolSheetOpen =>
      _tool == VideoEditorTool.music || _tool == VideoEditorTool.effects;

  /// CapCut Ratio sheet — replaces filmstrip (green zone), Export stays visible.
  bool get _ratioSheetOpen => _tool == VideoEditorTool.aspectRatio;

  bool get _stickerSheetOpen => _tool == VideoEditorTool.sticker;

  bool get _bgSheetOpen => _bgToolsOpen && _bgToolSheet != null;

  /// Clip Edit / Music / Effects / Text / Frame tools open — hide Export.
  /// Ratio / Background keep Export (CapCut canvas tools).
  bool get _navbarToolActive =>
      _editingCut != null ||
      _selectedClipIndex != null ||
      _selectedStickerId != null ||
      _musicToolsOpen ||
      _effectsToolsOpen ||
      _textToolsOpen ||
      _clipEditorSheetOpen ||
      _musicEditOpen ||
      _musicVolumeOpen ||
      _mediaToolSheetOpen ||
      _filterSheetOpen ||
      _tool == VideoEditorTool.edit ||
      _tool == VideoEditorTool.text ||
      _tool == VideoEditorTool.music ||
      _tool == VideoEditorTool.effects ||
      _tool == VideoEditorTool.frame;
  bool _loadingClip = false;
  bool _savingVideoDraft = false;

  final _stripController = ScrollController();
  final _filmstripViewportKey = GlobalKey();
  Timer? _reorderAutoScrollTimer;
  double? _reorderDragGlobalX;
  final Map<int, Offset> _timelinePointers = {};
  double _timelineZoom = 1;
  double _pinchStartDistance = 0;
  double _pinchStartZoom = 1;
  double _pinchAnchorSec = 0;
  bool _timelinePinching = false;
  bool _syncingStrip = false;
  bool _userScrubbing = false;
  Timer? _scrubTimer;
  double _lastScrubSec = -1;
  double? _scrubPositionSec;
  DateTime? _lastUiTick;

  /// Bumps on each play/pause so a stale async play branch can't resume video
  /// after the user already paused (BGM load race).
  int _playToggleGen = 0;

  /// Max editable clip length (product limit). CapCut free is typically ~60 min;
  /// we keep a conservative 5 min for v1 preview/export.
  static const _maxClipSec = 5 * 60.0;

  /// Per-clip duration (seconds).
  final Map<String, double> _clipDurationSec = {};

  /// Original path → downscaled proxy used for on-device preview (CapCut-style).
  final Map<String, String> _previewProxyPath = {};

  /// Filmstrip frame image paths per clip (dense strip → short transitions visible).
  final Map<String, List<String>> _filmstripFrames = {};
  final Set<String> _filmstripLoading = {};

  /// In-flight filmstrip jobs so Speed ✓ can await full strip before play.
  final Map<String, Future<void>> _filmstripJobs = {};

  /// Serialize FFmpeg so filmstrip doesn't fight preview proxy (CapCut-like).
  Future<void> _ffmpegChain = Future.value();

  /// While the export screen is open, queued editor encodes wait.
  Completer<void>? _ffmpegHold;

  Future<T> _runFfmpegJob<T>(Future<T> Function() job) {
    final run = _ffmpegChain.then((_) async {
      final hold = _ffmpegHold?.future;
      if (hold != null) await hold;
      return job();
    });
    _ffmpegChain = run.then((_) {}, onError: (_) {});
    return run;
  }

  void _releaseEditorFfmpeg() {
    final hold = _ffmpegHold;
    _ffmpegHold = null;
    if (hold != null && !hold.isCompleted) hold.complete();
  }

  double get _pixelsPerSecond =>
      AppResponsive.of(context).w(44) * _timelineZoom;
  double get _thumbH => AppResponsive.of(context).h(60);
  double get _plusW => AppResponsive.of(context).w(52);
  double get _stripPadLeft => AppResponsive.of(context).w(16);
  double get _timelinePanelH =>
      AppResponsive.of(context).h(200 + math.min(_stickerLaneCount, 3) * 34);

  double get _timelineHeaderH => AppResponsive.of(context).h(48);

  @override
  void initState() {
    super.initState();
    _clips = List<String>.from(widget.videoPaths);
    _videoDraftId = widget.initialDraft?['id'] as String?;
    _ensureTrimSlots();
    _textFieldController = TextEditingController();
    _textFocusNode = FocusNode();
    if (_clips.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: AppText('No videos selected')));
        context.pop();
      });
      return;
    }
    _stripController.addListener(_onStripScroll);
    unawaited(_bootstrapClips());
    unawaited(_refreshRemoteCatalogs());
  }

  String? _videoDraftId;

  Future<void> _refreshRemoteCatalogs() async {
    await Future.wait([
      FxCatalogApi.refresh(),
      EffectsCatalogApi.refresh(),
      TransitionCatalogApi.refresh(),
    ]);
    if (mounted) {
      if (widget.initialDraft != null) {
        _restoreVideoDraft(widget.initialDraft!);
      }
      setState(() {});
    }
  }

  Future<void> _bootstrapClips() async {
    await _loadClip(0);
    if (!mounted) return;
    for (var i = 1; i < _clips.length; i++) {
      await _probeDurationOnly(_clips[i]);
      if (!mounted) return;
    }
    if (widget.initialDraft != null) {
      _restoreVideoDraft(widget.initialDraft!);
      await _loadClip(
        0,
        seekTo: Duration(milliseconds: (_trimIn(0) * 1000).round()),
      );
    }
    if (mounted) setState(() {});
  }

  void _restoreVideoDraft(Map<String, dynamic> draft) {
    final clips = draft['clips'];
    if (clips is List) {
      for (var i = 0; i < _clips.length && i < clips.length; i++) {
        final item = clips[i];
        if (item is! Map) continue;
        double? number(String key) => (item[key] as num?)?.toDouble();
        _clipTrimIn[i] = number('trimIn');
        _clipTrimOut[i] = number('trimOut');
        _clipVolumes[i] = number('volume') ?? 1;
        _clipSpeeds[i] = number('speed') ?? 1;
        _clipChangePitch[i] = item['changePitch'] == true;
        _clipRevealIds[i] = item['revealId'] as String?;
        _clipRevealDurSec[i] = number('revealDuration');
        _clipOutRevealIds[i] = item['outRevealId'] as String?;
        _clipOutRevealDurSec[i] = number('outRevealDuration');
        final crop = item['crop'];
        if (crop is Map) {
          _clipCrops[i] = VideoClipCrop(
            left: (crop['left'] as num?)?.toDouble() ?? 0,
            top: (crop['top'] as num?)?.toDouble() ?? 0,
            width: (crop['width'] as num?)?.toDouble() ?? 1,
            height: (crop['height'] as num?)?.toDouble() ?? 1,
            degrees: (crop['degrees'] as num?)?.toDouble() ?? 0,
            aspectRatio: (crop['aspectRatio'] as num?)?.toDouble(),
            presetId: crop['presetId'] as String? ?? 'custom',
          );
        }
        final canvas = item['canvas'];
        if (canvas is Map) {
          _canvases[i]
            ..color = Color((canvas['color'] as num?)?.toInt() ?? 0xFF000000)
            ..opacity = (canvas['opacity'] as num?)?.toDouble() ?? 1
            ..scale = (canvas['scale'] as num?)?.toDouble() ?? 1
            ..blurLevel = (canvas['blurLevel'] as num?)?.toInt()
            ..imagePath = canvas['imagePath'] as String?;
        }
      }
    }
    final aspect = draft['aspectPreset'] as String?;
    _aspectPreset = AspectPreset.values
        .where((v) => v.name == aspect)
        .firstOrNull;
    final savedFrame = draft['selectedFrameAsset'] as String?;
    _selectedFrameAsset = FrameAsset.all
        .where((frame) => frame.assetPath == savedFrame)
        .firstOrNull
        ?.assetPath;
    _cuts
      ..clear()
      ..addAll(
        List<CutTransition>.generate(math.max(0, _clips.length - 1), (i) {
          final saved = draft['cuts'];
          final entry = saved is List && i < saved.length ? saved[i] : null;
          if (entry is! Map) return _noCut;
          final id = entry['id'] as String?;
          final effect = [
            ...TransitionCatalogApi.remote,
            ...localTransitions,
          ].where((v) => v.id == id).firstOrNull;
          return (
            video: effect == null ? null : CutVideo(effect, const []),
            seconds: (entry['seconds'] as num?)?.toDouble() ?? _noCut.seconds,
          );
        }),
      );
    MusicTrack readMusic(Map music) => MusicTrack(
      path: music['path'] as String? ?? '',
      title: music['title'] as String? ?? '',
      isAsset: music['isAsset'] == true,
      volume: (music['volume'] as num?)?.toInt() ?? 100,
      timelineStartSec: (music['timelineStartSec'] as num?)?.toDouble() ?? 0,
      timelineEndSec: (music['timelineEndSec'] as num?)?.toDouble(),
      clipStartSec: (music['clipStartSec'] as num?)?.toDouble() ?? 0,
      clipEndSec: (music['clipEndSec'] as num?)?.toDouble(),
      fadeIn: music['fadeIn'] == true,
      fadeOut: music['fadeOut'] == true,
    );
    final savedMusicClips = draft['musicClips'];
    if (savedMusicClips is List) {
      final restored = savedMusicClips.whereType<Map>().map(readMusic).toList();
      if (restored.isNotEmpty) {
        _music = restored.first;
        _otherMusicTracks.addAll(restored.skip(1));
      }
    } else if (draft['music'] is Map) {
      _music = readMusic(draft['music'] as Map);
    }
    final effectId = draft['overlayEffectId'] as String?;
    _overlayEffect = EffectsCatalogApi.byId(effectId);
    _effectStartSec = (draft['effectStartSec'] as num?)?.toDouble() ?? 0;
    _effectEndSec = (draft['effectEndSec'] as num?)?.toDouble();
    _placedStickers
      ..clear()
      ..addAll(
        (draft['stickers'] as List? ?? const []).whereType<Map>().map((item) {
          final path = item['path'] as String? ?? '';
          final isAsset = item['isAsset'] == true;
          return _PlacedVideoSticker(
            id: item['id'] as String? ?? UniqueKey().toString(),
            image: isAsset ? AssetImage(path) : FileImage(File(path)),
            nx: (item['nx'] as num?)?.toDouble() ?? .72,
            ny: (item['ny'] as num?)?.toDouble() ?? .22,
            scale: (item['scale'] as num?)?.toDouble() ?? 1,
            startSec: (item['startSec'] as num?)?.toDouble() ?? 0,
            endSec: (item['endSec'] as num?)?.toDouble() ?? double.infinity,
            mirrored: item['mirrored'] == true,
            quarterTurns: (item['quarterTurns'] as num?)?.toInt() ?? 0,
          );
        }),
      );
    _textOverlays.clear();
    for (final raw in (draft['textOverlays'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final kind = OverlayKind.values
          .where((v) => v.name == raw['kind'])
          .firstOrNull;
      if (kind == null) continue;
      final align = TextAlignMode.values
          .where((v) => v.name == raw['align'])
          .firstOrNull;
      final textCase = TextCaseMode.values
          .where((v) => v.name == raw['textCase'])
          .firstOrNull;
      double d(String key, double fallback) =>
          (raw[key] as num?)?.toDouble() ?? fallback;
      int? n(String key) => (raw[key] as num?)?.toInt();
      _textOverlays.addOverlay(
        SlideOverlay(
          id: raw['id'] as String? ?? UniqueKey().toString(),
          kind: kind,
          nx: d('nx', .5),
          ny: d('ny', .5),
          scale: d('scale', 1),
          rotation: d('rotation', 0),
          text: raw['text'] as String?,
          colorArgb: n('colorArgb') ?? 0xFFFFFFFF,
          opacity: d('opacity', 1),
          fontFamily: raw['fontFamily'] as String? ?? '',
          fontWeight: n('fontWeight') ?? 700,
          fontSize: d('fontSize', 20),
          align: align ?? TextAlignMode.center,
          textCase: textCase ?? TextCaseMode.none,
          letterSpacing: d('letterSpacing', 0),
          lineHeight: d('lineHeight', 1.2),
          curve: d('curve', 0),
          strokeColorArgb: n('strokeColorArgb'),
          strokeWidth: d('strokeWidth', 0),
          strokeDoubleColorArgb: n('strokeDoubleColorArgb'),
          bgColorArgb: n('bgColorArgb'),
          bgOpacity: d('bgOpacity', .15),
          bgCorner: d('bgCorner', 10),
          shadowColorArgb: n('shadowColorArgb'),
          shadowDistance: d('shadowDistance', 4),
          shadowAngle: d('shadowAngle', 45),
          shadowOpacity: d('shadowOpacity', .6),
          shadowBlur: d('shadowBlur', 6),
          gradientEndArgb: n('gradientEndArgb'),
          templateId: raw['templateId'] as String?,
          stickerEmoji: raw['stickerEmoji'] as String?,
        ),
      );
    }
    _savedGrade = _gradeFromJson(draft['grade']);
  }

  VideoGrade _gradeFromJson(dynamic raw) {
    if (raw is! Map) return const VideoGrade();
    final lookName = raw['look'] as String?;
    final look = VideoLook.values.where((v) => v.name == lookName).firstOrNull;
    final adjustments = <VideoAdjustment, double>{};
    final savedAdjustments = raw['adjustments'];
    if (savedAdjustments is Map) {
      for (final entry in savedAdjustments.entries) {
        final key = VideoAdjustment.values
            .where((v) => v.name == entry.key)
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
              .map((v) => v.toDouble())
              .toList() ??
          const [0, 0, 0],
      wheel: Offset(
        (raw['wheelX'] as num?)?.toDouble() ?? 0,
        (raw['wheelY'] as num?)?.toDouble() ?? 0,
      ),
    );
  }

  Map<String, dynamic> _videoDraftState() => {
    'clips': [
      for (var i = 0; i < _clips.length; i++)
        {
          'trimIn': _trimIn(i),
          'trimOut': _trimOut(i),
          'speed': _speedFor(i),
          'volume': _volumeFor(i),
          'changePitch': i < _clipChangePitch.length && _clipChangePitch[i],
          'revealId': _clipRevealIds[i],
          'revealDuration': _clipRevealDurSec[i],
          'outRevealId': _clipOutRevealIds[i],
          'outRevealDuration': _clipOutRevealDurSec[i],
          'crop': _cropFor(i) == null
              ? null
              : {
                  'left': _cropFor(i)!.left,
                  'top': _cropFor(i)!.top,
                  'width': _cropFor(i)!.width,
                  'height': _cropFor(i)!.height,
                  'degrees': _cropFor(i)!.degrees,
                  'aspectRatio': _cropFor(i)!.aspectRatio,
                  'presetId': _cropFor(i)!.presetId,
                },
          'canvas': {
            'color': _canvases[i].color.toARGB32(),
            'opacity': _canvases[i].opacity,
            'scale': _canvases[i].scale,
            'blurLevel': _canvases[i].blurLevel,
            'imagePath': _canvases[i].imagePath,
          },
        },
    ],
    'cuts': [
      for (final cut in _cuts)
        {'id': cut.video?.effect.id, 'seconds': cut.seconds},
    ],
    'aspectPreset': _aspectPreset?.name,
    'selectedFrameAsset': _selectedFrameAsset,
    'overlayEffectId': _overlayEffect?.id,
    'effectStartSec': _effectStartSec,
    'effectEndSec': _effectEndSec,
    'stickers': [
      for (final sticker in _placedStickers)
        if (_exportSticker(sticker) case final exported?)
          {
            'id': sticker.id,
            'path': exported.path,
            'isAsset': exported.isAsset,
            'nx': sticker.nx,
            'ny': sticker.ny,
            'scale': sticker.scale,
            'startSec': sticker.startSec,
            'endSec': sticker.endSec.isFinite ? sticker.endSec : null,
            'mirrored': sticker.mirrored,
            'quarterTurns': sticker.quarterTurns,
          },
    ],
    'textOverlays': [
      for (final o in _textOverlays.overlays)
        {
          'id': o.id,
          'kind': o.kind.name,
          'nx': o.nx,
          'ny': o.ny,
          'scale': o.scale,
          'rotation': o.rotation,
          'text': o.text,
          'colorArgb': o.colorArgb,
          'opacity': o.opacity,
          'fontFamily': o.fontFamily,
          'fontWeight': o.fontWeight,
          'fontSize': o.fontSize,
          'align': o.align.name,
          'textCase': o.textCase.name,
          'letterSpacing': o.letterSpacing,
          'lineHeight': o.lineHeight,
          'curve': o.curve,
          'strokeColorArgb': o.strokeColorArgb,
          'strokeWidth': o.strokeWidth,
          'strokeDoubleColorArgb': o.strokeDoubleColorArgb,
          'bgColorArgb': o.bgColorArgb,
          'bgOpacity': o.bgOpacity,
          'bgCorner': o.bgCorner,
          'shadowColorArgb': o.shadowColorArgb,
          'shadowDistance': o.shadowDistance,
          'shadowAngle': o.shadowAngle,
          'shadowOpacity': o.shadowOpacity,
          'shadowBlur': o.shadowBlur,
          'gradientEndArgb': o.gradientEndArgb,
          'templateId': o.templateId,
          'stickerEmoji': o.stickerEmoji,
        },
    ],
    'grade': {
      'look': _savedGrade.look.name,
      'strength': _savedGrade.strength,
      'adjustments': {
        for (final entry in _savedGrade.adjustments.entries)
          entry.key.name: entry.value,
      },
      'curve': _savedGrade.curve,
      'wheelX': _savedGrade.wheel.dx,
      'wheelY': _savedGrade.wheel.dy,
    },
    'musicClips': [
      for (final track in _allMusicTracks)
        {
          'path': track.path,
          'title': track.title,
          'isAsset': track.isAsset,
          'volume': track.volume,
          'timelineStartSec': track.timelineStartSec,
          'timelineEndSec': track.timelineEndSec,
          'clipStartSec': track.clipStartSec,
          'clipEndSec': track.clipEndSec,
          'fadeIn': track.fadeIn,
          'fadeOut': track.fadeOut,
        },
    ],
  };

  Future<void> _saveVideoDraftAndLeave() async {
    if (_savingVideoDraft) return;
    await _pausePreview();
    if (!mounted) return;
    if (_clips.isEmpty) {
      context.go('/home');
      return;
    }
    setState(() => _savingVideoDraft = true);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(
        content: AppText('Draft saving...'),
        duration: Duration(seconds: 30),
      ),
    );
    try {
      final saved = await DraftService.saveVideoDraft(
        videoPaths: _clips,
        state: _videoDraftState(),
        durationSec: _totalDurationSec,
        thumbPath: _filmstripFrames[_clips.first]?.firstOrNull,
        draftId: _videoDraftId,
      );
      _videoDraftId = saved['id'] as String?;
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(const SnackBar(content: AppText('Draft saved')));
      context.go('/home');
    } catch (e) {
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: const AppText('Could not save draft. Please try again.'),
        ),
      );
      setState(() => _savingVideoDraft = false);
    }
  }

  @override
  void dispose() {
    _releaseEditorFfmpeg();
    _scrubTimer?.cancel();
    _stopReorderAutoScroll();
    _stripController.removeListener(_onStripScroll);
    _stripController.dispose();
    _textFieldController.dispose();
    _textFocusNode.dispose();
    _textOverlays.dispose();
    _controller?.removeListener(_onVideoTick);
    unawaited(_disposePreviewPlayer(_controller));
    unawaited(_discardStandbyPreview());
    unawaited(_bgmPlayer.dispose());
    _stopRevealOverlay();
    _revealFrameTick.dispose();
    _diamondProgress.dispose();
    for (final images in _revealImages.values) {
      for (final img in images) {
        img.dispose();
      }
    }
    _revealImages.clear();
    super.dispose();
  }

  Future<void> _probeDurationOnly(String path) async {
    if (_clipDurationSec.containsKey(path)) return;
    try {
      final session = await FFprobeKit.getMediaInformation(path);
      final info = session.getMediaInformation();
      final sec = double.tryParse(info?.getDuration() ?? '') ?? 1.0;
      _clipDurationSec.putIfAbsent(path, () => math.max(0.1, sec));
      // Filmstrip starts after preview opens — don't compete with player/proxy.
    } catch (_) {
      _clipDurationSec[path] = _clipDurationSec[path] ?? 1.0;
    }
  }

  /// Filmstrip sample rate (higher = short transitions more visible on strip).
  static const _filmstripFps = 4;

  /// CapCut-style filmstrip: [_filmstripFps] thumbnails per second of source.
  /// Awaitable — Speed confirm waits until strip is ready before enabling play.
  Future<void> _ensureFilmstrip(String path) {
    final already = _filmstripFrames[path];
    if (already != null && already.length > 1) return Future.value();
    return _filmstripJobs.putIfAbsent(path, () async {
      _filmstripLoading.add(path);
      try {
        final dur = _clipDurationSec[path] ?? 1.0;
        final count = math.min(360, math.max(1, (dur * _filmstripFps).ceil()));
        final tmp = await getTemporaryDirectory();
        final safe = path.hashCode.toRadixString(16);
        // vstrip4 = 4fps cache (invalidates older vstrip2/3).
        final dir = Directory(p.join(tmp.path, 'vstrip4_$safe'));

        if (await dir.exists()) {
          final cached = await _listFilmstripJpgs(dir);
          if (cached.length >= math.min(count, 2) ||
              (count == 1 && cached.isNotEmpty)) {
            _filmstripFrames[path] = cached;
            if (mounted) setState(() {});
            return;
          }
          try {
            await dir.delete(recursive: true);
          } catch (_) {}
        }
        await dir.create(recursive: true);

        // Quick poster (queued) so strip isn't empty.
        final poster = File(p.join(dir.path, 'f_0001.jpg'));
        await _runFfmpegJob(() async {
          final posterSession = await FFmpegKit.execute(
            '-y -ss 0.1 -i "$path" -frames:v 1 -vf scale=120:-2 -q:v 6 '
            '"${poster.path}"',
          );
          if (ReturnCode.isSuccess(await posterSession.getReturnCode()) &&
              await poster.exists()) {
            _filmstripFrames[path] = [poster.path];
            if (mounted) setState(() {});
          }
        });

        if (count <= 1) return;

        // Full strip after preview is up — lower priority than proxy.
        final pattern = p.join(dir.path, 'f_%04d.jpg');
        await _runFfmpegJob(() async {
          final session = await FFmpegKit.execute(
            '-y -i "$path" -t ${dur.clamp(0.5, _maxClipSec)} '
            '-vf "fps=$_filmstripFps,scale=120:-2" -q:v 6 -frames:v $count '
            '"$pattern"',
          );
          final code = await session.getReturnCode();
          if (!ReturnCode.isSuccess(code)) return;
          final files = await _listFilmstripJpgs(dir);
          if (files.isEmpty) return;
          _filmstripFrames[path] = files;
          if (mounted) setState(() {});
        });
      } catch (_) {
        // Keep placeholders / poster.
      } finally {
        _filmstripLoading.remove(path);
        _filmstripJobs.remove(path);
      }
    });
  }

  Future<List<String>> _listFilmstripJpgs(Directory dir) async {
    final files = <File>[];
    await for (final e in dir.list()) {
      if (e is File && e.path.toLowerCase().endsWith('.jpg')) {
        files.add(e);
      }
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    return [for (final f in files) f.path];
  }

  /// Light proxy only when hardware decode fails (CapCut opens original first).
  Future<String?> _ensurePreviewProxy(String original) async {
    final cached = _previewProxyPath[original];
    if (cached != null && File(cached).existsSync()) return cached;

    final tmp = await getTemporaryDirectory();
    final out = File(
      p.join(tmp.path, 'vproxy3_${original.hashCode.toRadixString(16)}.mp4'),
    );
    if (await out.exists() && await out.length() > 1024) {
      _previewProxyPath[original] = out.path;
      return out.path;
    }

    // Fast fallback: 540p @ 24fps, mono AAC — much quicker than full 720p re-encode.
    return _runFfmpegJob(() async {
      final session = await FFmpegKit.execute(
        '-y -i "$original" -t $_maxClipSec '
        '-vf "scale=\'min(540,iw)\':\'min(540,ih)\':force_original_aspect_ratio=decrease,fps=24" '
        '-c:v libx264 -preset ultrafast -tune zerolatency -crf 32 -pix_fmt yuv420p '
        '-c:a aac -ac 1 -ar 22050 -b:a 64k -movflags +faststart '
        '"${out.path}"',
      );
      final code = await session.getReturnCode();
      if (ReturnCode.isSuccess(code) && await out.exists()) {
        _previewProxyPath[original] = out.path;
        return out.path;
      }
      return null;
    });
  }

  Future<VideoPlayerController?> _openPreviewPlayer(
    String path, {
    Duration warmAt = Duration.zero,
  }) async {
    // The preview video and the editor's separate BGM player must share audio
    // output. Do not let VideoPlayer claim exclusive audio focus on Android.
    final player = VideoPlayerController.file(
      File(path),
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    try {
      await player.initialize().timeout(const Duration(seconds: 8));
      if (mounted && player.value.isInitialized) {
        if (warmAt > Duration.zero && warmAt < player.value.duration) {
          await player.seekTo(warmAt);
        }
        return player;
      }
    } catch (_) {
      // A spare decoder may be unavailable. The active load can retry.
    }
    await _disposePreviewPlayer(player);
    return null;
  }

  Future<void> _disposePreviewPlayer(VideoPlayerController? player) async {
    try {
      await player?.dispose();
    } catch (_) {
      // The platform may already have released a failed decoder.
    }
  }

  Future<void> _discardStandbyPreview() async {
    final standby = _standbyPreview;
    _standbyPreview = null;
    if (standby != null) await _disposePreviewPlayer(await standby.$2);
  }

  Future<T> _queuePreviewLoad<T>(Future<T> Function() load) {
    final job = _previewLoadChain.then((_) => load());
    _previewLoadChain = job.then((_) {}, onError: (_) {});
    return job;
  }

  Future<void> _warmAdjacentPreview() async {
    if (!mounted || !_ready || _loadingClip || !_canPreloadPreview) return;
    // Adjacent split segments reuse the same player. Warm the next file.
    var next = _activeIndex + 1;
    while (next < _clips.length && _clips[next] == _previewClipPath) {
      next++;
    }
    if (next == _clips.length) {
      next = _activeIndex - 1;
      while (next >= 0 && _clips[next] == _previewClipPath) {
        next--;
      }
    }
    final path = next >= 0 ? _clips[next] : null;
    if (path != null && path == _standbyPreview?.$1) return;

    await _discardStandbyPreview();
    if (!mounted || _loadingClip || path == null || path == _previewClipPath) {
      return;
    }
    _standbyPreview = (
      path,
      _openPreviewPlayer(
        _previewProxyPath[path] ?? path,
        warmAt: Duration(milliseconds: (_trimIn(next) * 1000).round()),
      ),
    );
  }

  Future<bool> _loadClip(
    int index, {
    Duration? seekTo,
    bool fromScrub = false,
  }) {
    if (index < 0 || index >= _clips.length || !mounted) {
      return Future.value(false);
    }
    final path = _clips[index];
    final gen = ++_clipLoadGen;
    _loadingClip = true;
    return _queuePreviewLoad(() async {
      bool current() =>
          mounted &&
          gen == _clipLoadGen &&
          index < _clips.length &&
          _clips[index] == path;

      try {
        if (!current()) return false;
        return await _switchPreviewClip(
          index,
          path,
          seekTo ?? Duration(milliseconds: (_trimIn(index) * 1000).round()),
          current,
          fromScrub: fromScrub,
        );
      } finally {
        if (mounted && gen == _clipLoadGen) {
          setState(() => _loadingClip = false);
          unawaited(_queuePreviewLoad(_warmAdjacentPreview));
        }
      }
    });
  }

  Future<bool> _switchPreviewClip(
    int index,
    String path,
    Duration seekTo,
    bool Function() current, {
    required bool fromScrub,
  }) async {
    final old = _controller;
    final oldPath = _previewClipPath;
    final probe = _probeDurationOnly(path);
    VideoPlayerController? incoming;
    try {
      if (old?.value.isPlaying ?? false) await old!.pause();
      if (!current()) return false;

      if (oldPath == path && (old?.value.isInitialized ?? false)) {
        // Repeated uses of the same source can share the current texture.
        incoming = old;
      } else if (_standbyPreview case (final standbyPath, final standby)
          when standbyPath == path) {
        _standbyPreview = null;
        incoming = await standby;
        if (incoming != null && !incoming.value.isInitialized) {
          await _disposePreviewPlayer(incoming);
          incoming = null;
        }
      } else if (_canPreloadPreview || old == null) {
        await _discardStandbyPreview();
        if (!current()) return false;
        incoming = await _openPreviewPlayer(_previewProxyPath[path] ?? path);
      }
      if (!current()) return false;

      if (incoming == null && old != null) {
        // Some devices can only open one decoder for these clips.
        if (_bgmPlayer.playing) unawaited(_pauseBgm());
        final frames = _filmstripFrames[oldPath];
        final frameIndex = (_position.inMilliseconds * _filmstripFps / 1000)
            .floor();
        final frame = frames == null || frames.isEmpty
            ? null
            : frames[frameIndex.clamp(0, frames.length - 1)];
        if (frame != null && mounted) {
          await precacheImage(
            FileImage(File(frame)),
            context,
            onError: (_, _) {},
          );
          if (!current()) return false;
        }
        old.removeListener(_onVideoTick);
        setState(() {
          _heldPreviewFrame = (old.value.size, frame);
          _controller = null;
          _ready = false;
        });
        await _disposePreviewPlayer(old);
        if (!current()) return false;
        incoming = await _openPreviewPlayer(_previewProxyPath[path] ?? path);
        if (!current()) return false;
        if (incoming != null) _canPreloadPreview = false;
      }

      if (incoming == null) await probe;
      if (!current()) return false;
      final durationSec = incoming == null
          ? _clipDurationSec[path] ?? 0
          : incoming.value.duration.inMilliseconds / 1000.0;
      if (durationSec > _maxClipSec + 0.5) {
        _showPreviewError('Please select a video of 5 minutes or less.');
        return false;
      }
      if (incoming == null) {
        final proxy = await _ensurePreviewProxy(path);
        if (!current()) return false;
        if (proxy != null) incoming = await _openPreviewPlayer(proxy);
        if (!current()) return false;
      }

      final next = incoming;
      if (next == null) {
        _showPreviewError('Could not prepare this video for preview.');
        return false;
      }

      final duration = next.value.duration;
      final size = next.value.size;
      if (!size.isEmpty && size.isFinite) {
        _sourceRatios[path] = size.aspectRatio;
      }
      _clipDurationSec[path] = math.max(0.1, duration.inMilliseconds / 1000.0);
      final target = _previewSeekPosition(seekTo, duration);
      if (target != next.value.position) await next.seekTo(target);
      final volume = _volumeFor(index);
      if (next.value.volume != volume) await next.setVolume(volume);
      final speed = _previewPlaybackRate(_speedFor(index));
      if (next.value.playbackSpeed != speed) await next.setPlaybackSpeed(speed);
      if (!current()) return false;

      if (!identical(next, _controller)) {
        final outgoing = _controller;
        outgoing?.removeListener(_onVideoTick);
        next.addListener(_onVideoTick);
        if (outgoing != null && oldPath != null) {
          _standbyPreview = (oldPath, Future.value(outgoing));
        }
      }
      _stopRevealOverlay();
      setState(() {
        _controller = next;
        _previewClipPath = path;
        _heldPreviewFrame = null;
        _activeIndex = index;
        _ready = true;
        _stoppedAtClipEnd = false;
        _duration = duration;
        _position = next.value.position;
      });
      _syncRevealOverlayFromMain();
      unawaited(_ensureFilmstrip(path));
      if (!fromScrub) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (current() && !_userScrubbing) _syncStripToPlayhead();
        });
      }
      return true;
    } catch (_) {
      if (current()) {
        _showPreviewError('Could not prepare this video for preview.');
      }
      return false;
    } finally {
      final unused = incoming;
      if (unused != null &&
          !identical(unused, _controller) &&
          !identical(unused, old)) {
        if (mounted &&
            !current() &&
            unused.value.isInitialized &&
            _standbyPreview == null) {
          // A newer scrub request can reuse this decoder at its new position.
          _standbyPreview = (path, Future.value(unused));
        } else {
          await _disposePreviewPlayer(unused);
        }
      }
    }
  }

  Duration _previewSeekPosition(Duration position, Duration duration) {
    if (position < duration) return position;
    // Stay on a valid frame when scrubbing to the end of a source.
    return Duration(milliseconds: math.max(0, duration.inMilliseconds - 1));
  }

  void _showPreviewError(String message) {
    setState(() => _playing = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: AppText(message)));
  }

  double _sourceDuration(int index) {
    final path = _clips[index];
    final known = _clipDurationSec[path];
    if (known != null && known > 0) return known;
    // Active player may still be Duration.zero while proxy/init runs.
    if (index == _activeIndex) {
      final sec = _duration.inMilliseconds / 1000.0;
      if (sec > 0) return sec;
    }
    return 1.0; // placeholder until duration is probed
  }

  double _trimIn(int index) {
    _ensureTrimSlots();
    if (_selectedClipIndex == index && _liveTrimIn != null) return _liveTrimIn!;
    return _clipTrimIn[index] ?? 0;
  }

  double _trimOut(int index) {
    _ensureTrimSlots();
    if (_selectedClipIndex == index && _liveTrimOut != null) {
      return _liveTrimOut!;
    }
    return _clipTrimOut[index] ?? _sourceDuration(index);
  }

  double _visibleDuration(int index) {
    // Dart clamp requires lower <= upper; full can be 0 while loading.
    final full = math.max(0.5, _sourceDuration(index));
    final span = (_trimOut(index) - _trimIn(index)).clamp(0.05, full);
    // CapCut: timeline length stretches/shrinks with speed.
    return (span / _speedFor(index)).clamp(0.1, 36000.0).toDouble();
  }

  double _sourceSpan(int index) {
    final full = math.max(0.5, _sourceDuration(index));
    return (_trimOut(index) - _trimIn(index)).clamp(0.05, full).toDouble();
  }

  double get _totalDurationSec {
    var sum = 0.0;
    for (var i = 0; i < _clips.length; i++) {
      sum += _visibleDuration(i);
    }
    return math.max(0.1, sum);
  }

  double get _globalPositionSec {
    var before = 0.0;
    for (var i = 0; i < _activeIndex && i < _clips.length; i++) {
      before += _visibleDuration(i);
    }
    final sourceLocal =
        (_position.inMilliseconds / 1000.0) - _trimIn(_activeIndex);
    final timelineLocal = sourceLocal / _speedFor(_activeIndex);
    return before + timelineLocal.clamp(0.0, _visibleDuration(_activeIndex));
  }

  void _clearClipSelection() {
    unawaited(_pausePreview());
    _clearAnimPreviewState(stopOverlay: true);
    setState(() {
      _selectedClipIndex = null;
      _animSheetOpen = false;
      _speedSheetOpen = false;
      _liveTrimIn = null;
      _liveTrimOut = null;
      _trimDragging = false;
    });
    _stopRevealOverlay();
  }

  void _selectClip(int index) {
    unawaited(_pausePreview());
    _scrubTimer?.cancel();
    _userScrubbing = false;
    _lastScrubSec = -1;
    setState(() {
      _scrubPositionSec = null;
      _selectedClipIndex = index;
      _selectedStickerId = null;
      _tool = null;
      _animSheetOpen = false;
      _speedSheetOpen = false;
      _effectsToolsOpen = false;
      _musicToolsOpen = false;
      _musicVolumeOpen = false;
      _musicEditOpen = false;
      _musicTrackSelected = false;
      _bgToolsOpen = false;
      _bgToolSheet = null;
      _textToolsOpen = false;
      _selectedTextOverlayId = null;
    });
    if (_activeIndex != index || _loadingClip || !_ready) {
      unawaited(_loadClip(index));
    }
  }

  String _fmtSec(double sec) {
    final s = sec.floor().clamp(0, 99999);
    final m = (s ~/ 60).toString().padLeft(2, '0');
    final r = (s % 60).toString().padLeft(2, '0');
    return '$m:$r';
  }

  void _onVideoTick() {
    final c = _controller;
    if (c == null || !mounted || _loadingClip) return;
    final v = c.value;
    final wasPlaying = _playing;
    _position = v.position;
    _duration = v.duration;
    _playing = v.isPlaying;

    // Slideshow-style: strip follows playhead while playing.
    if (_playing && !_userScrubbing) {
      _syncStripToPlayhead();
    }

    // Stop BGM once playhead leaves the music window / hits video end.
    if (_music != null && (_playing || _bgmPlayer.playing)) {
      final g = _globalPositionSec;
      final active = _musicAt(g);
      if (active == null || g >= _totalDurationSec - 0.04) {
        unawaited(_pauseBgm());
      } else if (_playing &&
          !_autoBgmSyncing &&
          (!identical(active, _bgmTrack) || !_bgmPlayer.playing)) {
        _autoBgmSyncing = true;
        unawaited(
          _syncBgmToPlayhead().whenComplete(() {
            _autoBgmSyncing = false;
          }),
        );
      }
    }

    // CapCut In/Out-anim: sync overlay to playhead.
    _syncRevealOverlayFromMain();

    final now = DateTime.now();
    final dueUi =
        _lastUiTick == null ||
        now.difference(_lastUiTick!) >= const Duration(milliseconds: 50) ||
        wasPlaying != _playing;
    if (dueUi) {
      _lastUiTick = now;
      setState(() {});
    }

    final out = _trimOut(_activeIndex);
    final posSec = v.position.inMilliseconds / 1000.0;
    final cut = _editingCut;
    if (cut != null && _activeIndex == cut + 1) {
      final end = _cutTime(cut) + math.min(.85, _visibleDuration(cut + 1));
      if (v.isCompleted ||
          (v.isPlaying && (_globalPositionSec >= end || posSec >= out - .04))) {
        if (v.isPlaying) unawaited(c.pause());
        unawaited(_pauseBgm());
        return;
      }
    }

    // Animation sheet: play only the selected FX window (e.g. ~2s), then pause.
    if (_animPreviewPlaying && v.isPlaying) {
      final endSec = _animPreviewEndSec();
      if (posSec >= endSec - 0.04) {
        unawaited(_finishAnimPreviewPlayback(endSec));
      }
      return;
    }

    if (_userScrubbing || !v.isInitialized || _stoppedAtClipEnd) return;
    if (v.isPlaying &&
        out < v.duration.inMilliseconds / 1000.0 &&
        posSec >= out - 0.04) {
      unawaited(_playNextOrStop());
      return;
    }
    if (v.isCompleted && !_animPreviewPlaying) {
      unawaited(_playNextOrStop());
    }
  }

  double _animPreviewEndSec() {
    final inn = _trimIn(_activeIndex);
    final out = _trimOut(_activeIndex);
    if (_animPhase == _VideoAnimPhase.outAnimation) {
      return out;
    }
    return inn + _revealDurationFor(_activeIndex);
  }

  double _animPreviewStartSec() {
    final inn = _trimIn(_activeIndex);
    final out = _trimOut(_activeIndex);
    if (_animPhase == _VideoAnimPhase.outAnimation) {
      final dur = _outRevealDurationFor(_activeIndex);
      return math.max(inn, out - dur);
    }
    return inn;
  }

  Future<void> _finishAnimPreviewPlayback(double endSec) async {
    final c = _controller;
    if (c == null) return;
    _animPreviewPlaying = false;
    final durMs = c.value.duration.inMilliseconds;
    final endMs = (endSec * 1000).round();
    final seekMs = durMs > 0
        ? math.min(endMs, math.max(0, durMs - 30))
        : math.max(0, endMs - 30);
    await c.pause();
    await c.seekTo(Duration(milliseconds: seekMs));
    if (!mounted) return;
    setState(() {
      _playing = false;
      _position = c.value.position;
      _animPreviewReady = true;
    });
    _syncRevealOverlayFromMain();
    _syncStripToPlayhead();
  }

  /// Download remote FX (if needed), then prepare preview frames.
  Future<void> _selectRevealAnim(
    VideoRevealAnim anim, {
    required bool isOut,
  }) async {
    var resolved = anim;
    if (anim.isRemote) {
      setState(() {
        _animPreviewLoading = true;
        _animPreviewReady = false;
      });
      try {
        resolved = await FxCatalogApi.ensureLocalFiles(anim);
      } catch (e, st) {
        debugPrint('FX download failed (${anim.id}): $e\n$st');
        if (!mounted) return;
        setState(() {
          _animPreviewLoading = false;
          _animPreviewReady = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: AppText(
              'Could not download {0}',
              arguments: [tr(anim.name)],
            ),
          ),
        );
        return;
      }
      if (!mounted) return;
      // Keep selection id; resolved paths live on the catalog instance after ensure.
      final sel = _selectedClipIndex;
      if (sel != null) {
        // Replace remote stub in catalog lists with resolved paths for later lookups.
        _cacheResolvedReveal(resolved);
      }
    }
    await _prepareAnimPreview(resolved, isOut: isOut);
  }

  void _cacheResolvedReveal(VideoRevealAnim resolved) {
    void replace(List<VideoRevealAnim> list) {
      final i = list.indexWhere((e) => e.id == resolved.id);
      if (i >= 0) list[i] = resolved;
    }

    replace(FxCatalogApi.remoteIn);
    replace(FxCatalogApi.remoteOut);
  }

  /// CapCut: tap FX thumb → loading on preview → park first frame → play enabled.
  Future<void> _prepareAnimPreview(
    VideoRevealAnim anim, {
    required bool isOut,
  }) async {
    final gen = ++_animPreviewGen;
    _animPreviewPlaying = false;
    _stoppedAtClipEnd = false;
    final c = _controller;
    if (c != null && c.value.isPlaying) {
      await c.pause();
    }
    if (!mounted || gen != _animPreviewGen) return;
    setState(() {
      _animPreviewLoading = true;
      _animPreviewReady = false;
      _playing = false;
    });
    try {
      await _ensureRevealImages(anim);
      if (!mounted || gen != _animPreviewGen) return;
      if (isOut) {
        final out = _trimOut(_activeIndex);
        final dur = anim.durationSec.clamp(
          0.5,
          math.max(0.5, _visibleDuration(_activeIndex)),
        );
        final start = math.max(_trimIn(_activeIndex), out - dur);
        await _startRevealOverlay(
          anim,
          seekMainToStart: false,
          seekToSec: start,
        );
      } else {
        await _startRevealOverlay(anim, seekMainToStart: true);
      }
      if (!mounted || gen != _animPreviewGen) return;
      setState(() {
        _animPreviewLoading = false;
        _animPreviewReady = true;
        _playing = false;
        _position = _controller?.value.position ?? _position;
      });
      _syncStripToPlayhead();
    } catch (e, st) {
      debugPrint('Anim preview prepare failed (${anim.id}): $e\n$st');
      if (!mounted || gen != _animPreviewGen) return;
      setState(() {
        _animPreviewLoading = false;
        _animPreviewReady = false;
      });
      _stopRevealOverlay();
    }
  }

  Future<void> _playAnimPreviewOnly() async {
    final c = _controller;
    if (c == null || !_ready || !_animPreviewReady) return;
    final isOut = _animPhase == _VideoAnimPhase.outAnimation;
    final anim = isOut ? _outRevealFor(_activeIndex) : _revealFor(_activeIndex);
    if (anim == null) return;

    _stoppedAtClipEnd = false;
    final start = _animPreviewStartSec();
    await _startRevealOverlay(anim, seekMainToStart: false, seekToSec: start);
    if (!mounted) return;
    _animPreviewPlaying = true;
    await c.play();
    if (mounted) {
      setState(() => _playing = true);
      _syncStripToPlayhead();
    }
  }

  /// Animation check (✓): close sheet and park playhead at project start.
  Future<void> _confirmAnimSheetAndSeekStart() async {
    final c = _controller;
    if (c != null && c.value.isPlaying) {
      await c.pause();
    }
    _clearAnimPreviewState(stopOverlay: true);
    _stoppedAtClipEnd = false;
    if (mounted) {
      setState(() {
        _animSheetOpen = false;
        _speedSheetOpen = false;
        _revealDurDrag = null;
        _playing = false;
      });
    }
    // Full timeline preview always resumes from the beginning after confirm.
    await _seekGlobal(0);
    if (!mounted) return;
    final reveal = _revealFor(_activeIndex);
    if (reveal != null) {
      await _ensureRevealImages(reveal);
      if (!mounted) return;
      await _startRevealOverlay(reveal, seekMainToStart: true);
    } else {
      _syncRevealOverlayFromMain();
    }
    _syncStripToPlayhead();
    if (mounted) setState(() {});
  }

  void _syncStripToPlayhead() {
    // Avoid assert when controller briefly has 0/N positions during rebuilds.
    if (_stripController.positions.length != 1) return;
    final target = _globalPositionSec * _pixelsPerSecond;
    final max = _stripController.position.maxScrollExtent;
    if (max <= 0) return;
    final next = target.clamp(0.0, max).toDouble();
    if ((_stripController.offset - next).abs() < 0.5) return;
    _syncingStrip = true;
    _stripController.jumpTo(next);
    // jumpTo may notify listeners after this returns — keep flag until next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncingStrip = false;
    });
  }

  void _onStripScroll() {
    // Ignore programmatic jumps while video is driving the strip.
    if (_syncingStrip || _stripController.positions.length != 1) return;
    _scheduleTimelineScrub(_stripController.offset);
  }

  void _startReorderAutoScroll() {
    _reorderAutoScrollTimer?.cancel();
    _reorderAutoScrollTimer = Timer.periodic(const Duration(milliseconds: 30), (
      _,
    ) {
      final globalX = _reorderDragGlobalX;
      if (!mounted ||
          globalX == null ||
          _stripController.positions.length != 1) {
        return;
      }
      final renderObject = _filmstripViewportKey.currentContext
          ?.findRenderObject();
      if (renderObject is! RenderBox) return;

      final left = renderObject.localToGlobal(Offset.zero).dx;
      final x = globalX - left;
      final width = renderObject.size.width;
      final edge = AppResponsive.of(context).w(56);
      var direction = 0.0;
      var proximity = 0.0;
      if (x < edge) {
        direction = -1;
        proximity = ((edge - x) / edge).clamp(0.0, 1.0);
      } else if (x > width - edge) {
        direction = 1;
        proximity = ((x - (width - edge)) / edge).clamp(0.0, 1.0);
      }
      if (direction == 0) return;

      final delta = direction * (2 + proximity * 10);
      final position = _stripController.position;
      final next = (position.pixels + delta)
          .clamp(0.0, position.maxScrollExtent)
          .toDouble();
      if ((next - position.pixels).abs() < 0.5) return;
      _syncingStrip = true;
      _stripController.jumpTo(next);
      _syncingStrip = false;
    });
  }

  void _stopReorderAutoScroll() {
    _reorderAutoScrollTimer?.cancel();
    _reorderAutoScrollTimer = null;
    _reorderDragGlobalX = null;
  }

  double _timelinePointerDistance() {
    if (_timelinePointers.length < 2) return 0;
    final points = _timelinePointers.values.take(2).toList();
    return (points[0] - points[1]).distance;
  }

  double _timelinePointerCenterX() {
    if (_timelinePointers.length < 2) return 0;
    final points = _timelinePointers.values.take(2).toList();
    return (points[0].dx + points[1].dx) / 2;
  }

  void _onTimelinePointerDown(PointerDownEvent event, double playheadX) {
    _timelinePointers[event.pointer] = event.localPosition;
    if (_timelinePointers.length != 2) return;
    if (_playing || (_controller?.value.isPlaying ?? false)) {
      unawaited(_controller?.pause());
      _playing = false;
    }
    _pinchStartDistance = _timelinePointerDistance();
    _pinchStartZoom = _timelineZoom;
    _pinchAnchorSec =
        ((_stripController.hasClients ? _stripController.offset : 0) +
            _timelinePointerCenterX() -
            playheadX) /
        _pixelsPerSecond;
    setState(() => _timelinePinching = true);
  }

  void _onTimelinePointerMove(PointerMoveEvent event, double playheadX) {
    if (!_timelinePointers.containsKey(event.pointer)) return;
    _timelinePointers[event.pointer] = event.localPosition;
    if (!_timelinePinching || _pinchStartDistance <= 0) return;
    final zoom =
        (_pinchStartZoom * _timelinePointerDistance() / _pinchStartDistance)
            .clamp(0.35, 4.0)
            .toDouble();
    setState(() => _timelineZoom = zoom);
    final focalX = _timelinePointerCenterX();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _stripController.positions.length != 1 ||
          !_timelinePinching) {
        return;
      }
      final target = (_pinchAnchorSec * _pixelsPerSecond - focalX + playheadX)
          .clamp(0.0, _stripController.position.maxScrollExtent)
          .toDouble();
      if ((_stripController.offset - target).abs() > 0.5) {
        _stripController.jumpTo(target);
      }
    });
  }

  void _onTimelinePointerUp(PointerEvent event) {
    _timelinePointers.remove(event.pointer);
    if (_timelinePinching && _timelinePointers.length < 2) {
      setState(() {
        _timelinePinching = false;
        _pinchStartDistance = 0;
      });
    }
  }

  void _scheduleTimelineScrub(double offset) {
    if (!_userScrubbing) _playToggleGen++;
    _userScrubbing = true;
    if (_playing ||
        (_controller?.value.isPlaying ?? false) ||
        _bgmPlayer.playing) {
      // User dragged while playing → pause then scrub (slideshow behavior).
      unawaited(_controller?.pause());
      unawaited(_pauseBgm());
      _playing = false;
    }
    final t = (offset / _pixelsPerSecond)
        .clamp(0.0, _totalDurationSec)
        .toDouble();
    if ((t - _lastScrubSec).abs() < 0.04) return;
    _lastScrubSec = t;
    setState(() => _scrubPositionSec = t);
    _scrubTimer?.cancel();
    _scrubTimer = Timer(const Duration(milliseconds: 50), () async {
      try {
        await _seekGlobal(t, fromScrub: true);
      } finally {
        if (mounted && _scrubPositionSec == t) {
          _lastScrubSec = -1;
          _userScrubbing = false;
          setState(() => _scrubPositionSec = null);
        }
      }
    });
  }

  Future<void> _seekGlobal(double globalSec, {bool fromScrub = false}) async {
    if (_clips.isEmpty) return;
    _stoppedAtClipEnd = false;
    _userScrubbing = fromScrub;
    var remaining = globalSec;
    var index = 0;
    for (; index < _clips.length; index++) {
      final d = _visibleDuration(index);
      if (remaining < d || index == _clips.length - 1) break;
      remaining -= d;
    }
    // Timeline seconds → source seconds (speed-scaled).
    final sourceLocal = _trimIn(index) + remaining * _speedFor(index);
    final local = Duration(
      milliseconds: (sourceLocal * 1000).round().clamp(0, 1 << 30),
    );
    if (index != _activeIndex || _loadingClip || !_ready) {
      final resume = _playing && !fromScrub;
      final gen = _playToggleGen;
      final loaded = await _loadClip(
        index,
        seekTo: local,
        fromScrub: fromScrub,
      );
      if (!loaded || !mounted || gen != _playToggleGen) return;
      if (resume) await _controller?.play();
    } else {
      final player = _controller!;
      await player.seekTo(_previewSeekPosition(local, player.value.duration));
      if (!mounted || !identical(player, _controller)) return;
      setState(() => _position = player.value.position);
    }
    if (!mounted) return;
    // CapCut: In/Out anim follows playhead while scrubbing.
    final reveal = _revealFor(_activeIndex);
    final outReveal = _outRevealFor(_activeIndex);
    if (reveal != null || outReveal != null) {
      unawaited(() async {
        if (reveal != null) await _ensureRevealImages(reveal);
        if (outReveal != null) await _ensureRevealImages(outReveal);
        if (mounted) _syncRevealOverlayFromMain();
      }());
    } else {
      _syncRevealOverlayFromMain();
    }
    if (!fromScrub && (_playing || (_controller?.value.isPlaying ?? false))) {
      await _syncBgmToPlayhead(forceSeek: true);
    }
  }

  Future<void> _togglePlay() async {
    if (_editingCut != null) {
      if (_playing) {
        _cutRequest++;
        await _pausePreview();
      } else {
        await _previewCut();
      }
      return;
    }
    if (_loadingClip) {
      await _pausePreview();
      return;
    }
    final active = _controller;
    if (active == null || !_ready || _animPreviewLoading) return;
    var c = active;
    final gen = ++_playToggleGen;

    // Animation sheet + FX selected: play/pause only that FX window (~2s).
    if (_animSheetOpen && _hasAnimSheetSelection) {
      if (!_animPreviewReady) return;
      if (c.value.isPlaying || _animPreviewPlaying) {
        _animPreviewPlaying = false;
        await c.pause();
        await _pauseBgm();
        _syncRevealOverlayFromMain();
        if (mounted && gen == _playToggleGen) {
          setState(() => _playing = false);
        }
        return;
      }
      await _playAnimPreviewOnly();
      return;
    }

    final atProjectEnd =
        _stoppedAtClipEnd || _globalPositionSec >= _totalDurationSec - 0.15;
    if (atProjectEnd && !c.value.isPlaying && !_playing) {
      await _pauseBgm();
      if (!mounted || gen != _playToggleGen) return;
      _scrubTimer?.cancel();
      _scrubPositionSec = null;
      await _seekGlobal(0);
      final first = _controller;
      if (!mounted ||
          gen != _playToggleGen ||
          first == null ||
          _activeIndex != 0) {
        return;
      }
      c = first;
    }

    // Pause if UI, video, or BGM is active (keeps them in lockstep).
    final wantPause = _playing || c.value.isPlaying || _bgmPlayer.playing;
    if (wantPause) {
      await c.pause();
      await _pauseBgm();
      // CapCut: keep In-anim visible at playhead while paused.
      _syncRevealOverlayFromMain();
      if (mounted && gen == _playToggleGen) {
        setState(() => _playing = false);
      }
      return;
    }

    _userScrubbing = false;
    _scrubTimer?.cancel();
    _scrubPositionSec = null;
    final inn = _trimIn(_activeIndex);
    final out = _trimOut(_activeIndex);
    final pos = c.value.position.inMilliseconds / 1000.0;
    final restartFromStart = pos < inn + 0.15 || pos >= out - 0.05 || pos < inn;
    _stoppedAtClipEnd = false;
    if (restartFromStart) {
      await c.seekTo(Duration(milliseconds: (inn * 1000).round()));
    }
    if (!mounted || gen != _playToggleGen) return;

    final reveal = _revealFor(_activeIndex);
    final revealDur = _revealDurationFor(_activeIndex);
    final outReveal = _outRevealFor(_activeIndex);
    final outDur = _outRevealDurationFor(_activeIndex);
    final outStart = out - outDur;
    if (reveal != null && restartFromStart) {
      await _startRevealOverlay(reveal);
    } else if (reveal != null) {
      final local = pos - inn;
      if (local >= 0 && local < revealDur) {
        await _startRevealOverlay(reveal, seekMainToStart: false);
      } else if (outReveal != null &&
          pos >= outStart - 0.05 &&
          pos <= out + 0.05) {
        await _startRevealOverlay(
          outReveal,
          seekMainToStart: false,
          seekToSec: pos.clamp(outStart, out),
        );
      } else {
        _stopRevealOverlay();
      }
    } else if (outReveal != null &&
        pos >= outStart - 0.05 &&
        pos <= out + 0.05) {
      await _startRevealOverlay(
        outReveal,
        seekMainToStart: false,
        seekToSec: pos.clamp(outStart, out),
      );
    } else {
      _stopRevealOverlay();
    }
    if (!mounted || gen != _playToggleGen) return;

    final rate = _speedSheetOpen
        ? _previewPlaybackRate(_speedDraft)
        : _previewPlaybackRate(_speedFor(_activeIndex));
    await c.setPlaybackSpeed(rate);
    if (!mounted || gen != _playToggleGen) return;
    await c.play();
    if (!mounted || gen != _playToggleGen) return;
    await _syncBgmToPlayhead(forceSeek: true);
    if (!mounted || gen != _playToggleGen) return;
    // BGM start can still drop VideoPlayer on some devices — resume if needed.
    if (!c.value.isPlaying) {
      await c.play();
    }
    if (!mounted || gen != _playToggleGen) return;
    setState(() => _playing = c.value.isPlaying);
    _syncStripToPlayhead();
  }

  Future<void> _playNextOrStop() async {
    // Animation-sheet FX preview owns its own end handling.
    if (_loadingClip ||
        _animPreviewPlaying ||
        _animSheetOpen && _hasAnimSheetSelection) {
      return;
    }
    if (_activeIndex + 1 < _clips.length) {
      final right = _activeIndex + 1;
      final player = _controller;
      // Contiguous split segments already share the decoder and source clock.
      if (player != null &&
          player.value.isPlaying &&
          _clips[right] == _previewClipPath &&
          _trimIn(right) == _trimOut(_activeIndex)) {
        if (_position.inMilliseconds < (_trimIn(right) * 1000).round()) return;
        setState(() => _activeIndex = right);
        _syncRevealOverlayFromMain();
        await player.setVolume(_volumeFor(right));
        if (mounted && player == _controller && _activeIndex == right) {
          await player.setPlaybackSpeed(_previewPlaybackRate(_speedFor(right)));
          unawaited(_queuePreviewLoad(_warmAdjacentPreview));
        }
        return;
      }
      final gen = ++_playToggleGen;
      setState(() => _playing = true);
      final loaded = await _loadClip(_activeIndex + 1);
      if (!mounted || gen != _playToggleGen) return;
      if (!loaded) {
        _stoppedAtClipEnd = true;
        await _pauseBgm();
        return;
      }
      // The cut already positioned the new clip at trim-in. Its reveal layer
      // can prepare independently while video and music continue playing.
      final next = _controller!;
      await next.play();
      if (!mounted || gen != _playToggleGen || next != _controller) return;
      unawaited(_syncBgmToPlayhead(forceSeek: false));
      _syncStripToPlayhead();
      return;
    }

    // Last clip finished: pause on last frame (Out final frame if set).
    // Do NOT seek back to trimIn — that wrongly shows the In effect.
    if (_stoppedAtClipEnd) return;
    _stoppedAtClipEnd = true;
    final gen = ++_playToggleGen; // cancel any in-flight play/BGM resume
    final c = _controller;
    if (c == null) return;
    final out = _trimOut(_activeIndex);
    final durMs = c.value.duration.inMilliseconds;
    final outMs = (out * 1000).round();
    // Stay just inside the clip so the decoder still has a valid last frame.
    final seekMs = durMs > 0
        ? math.min(outMs, math.max(0, durMs - 30))
        : math.max(0, outMs - 30);
    await c.pause();
    await _pauseBgm();
    if (!mounted || gen != _playToggleGen || c != _controller) return;
    await c.seekTo(Duration(milliseconds: seekMs));
    if (!mounted || gen != _playToggleGen || c != _controller) return;
    setState(() {
      _playing = false;
      _position = c.value.position;
    });
    _syncRevealOverlayFromMain();
    _syncStripToPlayhead();
  }

  Future<String> _revealFilePath(VideoRevealAnim anim) async {
    // Include asset basename so reused ids (e.g. fx_02) never keep a stale file.
    final base = p.basenameWithoutExtension(anim.assetPath);
    return _copyRevealAsset(anim.assetPath, 'vreveal_${anim.id}_${base}_color');
  }

  Future<String> _revealMatteFilePath(VideoRevealAnim anim) async {
    final path = anim.alphaMatteAssetPath;
    if (path == null) throw StateError('Reveal has no alpha matte');
    final base = p.basenameWithoutExtension(path);
    return _copyRevealAsset(path, 'vreveal_${anim.id}_$base');
  }

  Future<String> _copyRevealAsset(String assetPath, String cacheName) async {
    // Remote FX already resolved to absolute cache files — use as-is.
    if (!assetPath.startsWith('assets/')) {
      final f = File(assetPath);
      if (await f.exists() && await f.length() > 0) {
        _revealAssetFiles[assetPath] = f.path;
        return f.path;
      }
      throw StateError('Reveal media missing: $assetPath');
    }
    final cached = _revealAssetFiles[assetPath];
    if (cached != null && File(cached).existsSync()) return cached;
    final tmp = await getTemporaryDirectory();
    final out = File(p.join(tmp.path, '$cacheName.mp4'));
    final data = await rootBundle.load(assetPath);
    final bytes = data.buffer.asUint8List();
    // Rewrite when missing or size-mismatched (stale cache after asset swap).
    if (!await out.exists() || await out.length() != bytes.length) {
      await out.writeAsBytes(bytes, flush: true);
    }
    _revealAssetFiles[assetPath] = out.path;
    return out.path;
  }

  Future<List<String>> _listRevealFrames(
    Directory dir, {
    required Set<String> exts,
  }) async {
    final files = <File>[];
    await for (final e in dir.list()) {
      if (e is! File) continue;
      final lower = e.path.toLowerCase();
      if (exts.any(lower.endsWith)) files.add(e);
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    return [for (final f in files) f.path];
  }

  void _disposeRevealImages(String id) {
    final images = _revealImages.remove(id);
    if (images != null) {
      for (final img in images) {
        img.dispose();
      }
    }
    _revealImageJobs.remove(id);
    _revealFrameFiles.remove(id);
    _revealFrameJobs.remove(id);
    _revealImageCacheKeys.remove(id);
  }

  /// Decode In-anim frames once. Alpha-matte assets stay RGBA PNGs; legacy
  /// glow assets remain JPEGs for Screen blend.
  Future<List<String>> _ensureRevealFrames(VideoRevealAnim anim) {
    return _revealFrameJobs.putIfAbsent(anim.id, () async {
      try {
        final path = await _revealFilePath(anim);
        final mattePath = anim.alphaMatteAssetPath == null
            ? null
            : await _revealMatteFilePath(anim);
        final tmp = await getTemporaryDirectory();
        // Leaf Reveal pattern: color + alpha → RGBA PNG.
        // Cache key includes asset byte sizes so rebuilt FX mp4s invalidate
        // stale extracted frames (VS Code plays new file; app used old PNGs).
        final base = p.basenameWithoutExtension(anim.assetPath);
        final colorLen = await File(path).length();
        final matteLen = mattePath == null ? 0 : await File(mattePath).length();
        final dirName =
            'vreveal_frames_${anim.id}_${base}_v32_${colorLen}_$matteLen';
        final hit = _revealFrameFiles[anim.id];
        if (hit != null && hit.isNotEmpty && hit.first.contains(dirName)) {
          return hit;
        }
        final dir = Directory(p.join(tmp.path, dirName));
        if (await dir.exists()) {
          final existing = await _listRevealFrames(dir, exts: {'.png'});
          if (existing.length >= 4) {
            _revealFrameFiles[anim.id] = existing;
            return existing;
          }
          try {
            await dir.delete(recursive: true);
          } catch (_) {}
        }
        // Drop older versioned frame folders for this anim (ignore errors).
        try {
          await for (final e in Directory(tmp.path).list()) {
            if (e is! Directory) continue;
            final name = p.basename(e.path);
            if (name.startsWith('vreveal_frames_${anim.id}_') &&
                e.path != dir.path) {
              try {
                await e.delete(recursive: true);
              } catch (_) {}
            }
          }
        } catch (_) {}
        await dir.create(recursive: true);
        final pattern = p.join(dir.path, 'r_%04d.png');
        await _runFfmpegJob(() async {
          if (mattePath == null) {
            throw Exception('${anim.id} missing alpha matte asset');
          }
          // vsync cfr + genpts keeps frame pacing aligned with durationSec.
          final session = await FFmpegKit.execute(
            '-y -i "$path" -i "$mattePath" '
            '-filter_complex "'
            '[0:v]fps=24,scale=540:-2,setsar=1,format=rgb24,setpts=PTS-STARTPTS[fg];'
            '[1:v]fps=24,scale=540:-2,setsar=1,format=gray,setpts=PTS-STARTPTS[matte];'
            '[fg][matte]alphamerge,format=rgba[out]" '
            '-map "[out]" -vsync cfr "$pattern"',
          );
          final code = await session.getReturnCode();
          if (!ReturnCode.isSuccess(code)) {
            final logs = await session.getAllLogsAsString();
            throw Exception('Alpha reveal frame extraction failed: $logs');
          }
        });
        final files = await _listRevealFrames(dir, exts: {'.png'});
        if (files.isEmpty) throw Exception('In-anim frames empty');
        _revealFrameFiles[anim.id] = files;
        return files;
      } catch (e) {
        _revealFrameJobs.remove(anim.id);
        rethrow;
      }
    });
  }

  /// Decode FX frames into GPU-ready images once (fixes blink from Image.file).
  Future<List<ui.Image>> _ensureRevealImages(VideoRevealAnim anim) async {
    if (anim.id == VideoRevealAnim.diamondOutId) return const [];
    if (anim.assetPath.isEmpty && anim.isRemote) {
      anim = await FxCatalogApi.ensureLocalFiles(anim);
    }
    final path = await _revealFilePath(anim);
    final mattePath = anim.alphaMatteAssetPath == null
        ? null
        : await _revealMatteFilePath(anim);
    final colorLen = await File(path).length();
    final matteLen = mattePath == null ? 0 : await File(mattePath).length();
    final cacheKey = '${colorLen}_$matteLen';
    final hit = _revealImages[anim.id];
    if (hit != null &&
        hit.isNotEmpty &&
        _revealImageCacheKeys[anim.id] == cacheKey) {
      return hit;
    }
    if (hit != null) _disposeRevealImages(anim.id);

    return _revealImageJobs.putIfAbsent(anim.id, () async {
      try {
        final files = await _ensureRevealFrames(anim);
        final decoded = <ui.Image>[];
        for (final filePath in files) {
          final bytes = await File(filePath).readAsBytes();
          final codec = await ui.instantiateImageCodec(bytes);
          final frame = await codec.getNextFrame();
          decoded.add(frame.image);
        }
        if (decoded.isEmpty) throw Exception('In-anim decode empty');
        _revealImages[anim.id] = decoded;
        _revealImageCacheKeys[anim.id] = cacheKey;
        return decoded;
      } catch (e) {
        _revealImageJobs.remove(anim.id);
        rethrow;
      }
    });
  }

  /// CapCut In-anim: paint predecoded RGBA frame (Leaf Reveal srcOver pattern).
  Widget _buildRevealOverlayLayer() {
    final id = _activeRevealId;
    final images = id == null ? null : _revealImages[id];
    if (images == null || images.isEmpty) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: _revealFrameTick,
      builder: (context, _) {
        final fi = _revealFrameIndex.clamp(0, images.length - 1);
        return CustomPaint(
          painter: _RevealFxPainter(
            image: images[fi],
            blendMode: BlendMode.srcOver,
          ),
          child: const SizedBox.expand(),
        );
      },
    );
  }

  void _stopRevealOverlay() {
    if (!_revealOverlayActive && _activeRevealId == null) return;
    _revealOverlayActive = false;
    _activeRevealId = null;
    _revealFrameIndex = 0;
    _revealFrameTick.value = 0;
    if (mounted) setState(() {});
  }

  /// CapCut: show In at clip start, Out at clip end.
  void _syncRevealOverlayFromMain() {
    final pos = (_controller?.value.position.inMilliseconds ?? 0) / 1000.0;
    final inn = _trimIn(_activeIndex);
    final out = _trimOut(_activeIndex);

    final inAnim = _revealFor(_activeIndex);
    final inDur = _revealDurationFor(_activeIndex);
    final inLocal = pos - inn;
    final inActive = inAnim != null && inLocal >= -0.02 && inLocal < inDur;

    final outAnim = _outRevealFor(_activeIndex);
    final outDur = _outRevealDurationFor(_activeIndex);
    final outStart = out - outDur;
    final outLocal = pos - outStart;
    final outActive =
        outAnim != null &&
        outDur > 0 &&
        pos >= outStart - 0.02 &&
        pos <= out + 0.05;

    VideoRevealAnim? reveal;
    double local = 0;
    double dur = 0;
    if (inActive) {
      reveal = inAnim;
      local = inLocal;
      dur = inDur;
    } else if (outActive) {
      reveal = outAnim;
      local = outLocal.clamp(0.0, outDur);
      dur = outDur;
    }

    if (reveal == null) {
      if (_revealOverlayActive) _stopRevealOverlay();
      return;
    }
    if (reveal.id == VideoRevealAnim.diamondOutId) {
      final changed = !_revealOverlayActive || _activeRevealId != reveal.id;
      _activeRevealId = reveal.id;
      _revealOverlayActive = true;
      _diamondProgress.value = (local / dur).clamp(0.0, 1.0);
      if (changed && mounted) setState(() {});
      return;
    }
    final images = _revealImages[reveal.id];
    if (images == null || images.isEmpty) {
      // Prefetch when playhead enters In/Out window.
      unawaited(
        _ensureRevealImages(reveal).then((_) {
          if (mounted) _syncRevealOverlayFromMain();
        }),
      );
      return;
    }

    final t = (local / dur).clamp(0.0, 1.0);
    // Map onto last frame index so end lands on final clear frame.
    final idx = images.length <= 1
        ? 0
        : (t * (images.length - 1)).round().clamp(0, images.length - 1);
    final wasActive = _revealOverlayActive && _activeRevealId == reveal.id;
    _activeRevealId = reveal.id;
    _revealOverlayActive = true;
    if (idx != _revealFrameIndex) {
      _revealFrameIndex = idx;
      _revealFrameTick.value = idx;
    }
    if (!wasActive && mounted) setState(() {});
  }

  /// CapCut: arm reveal overlay (In at start, or Out at custom seek).
  Future<void> _startRevealOverlay(
    VideoRevealAnim anim, {
    bool seekMainToStart = true,
    double? seekToSec,
  }) async {
    final main = _controller;
    if (main == null || !_ready) return;
    try {
      final images = await _ensureRevealImages(anim);
      if (!mounted ||
          !identical(main, _controller) ||
          (images.isEmpty && anim.id != VideoRevealAnim.diamondOutId)) {
        return;
      }
      if (seekToSec != null) {
        await main.seekTo(Duration(milliseconds: (seekToSec * 1000).round()));
      } else if (seekMainToStart) {
        final inn = _trimIn(_activeIndex);
        await main.seekTo(Duration(milliseconds: (inn * 1000).round()));
      }
      if (!mounted || !identical(main, _controller)) return;
      _activeRevealId = anim.id;
      _revealOverlayActive = true;
      if (seekMainToStart && seekToSec == null) {
        // Keep frame 0 — don't sync yet; seek position can lag and jump the
        // curtain to a mid-open frame (looks like a slam after play starts).
        _revealFrameIndex = 0;
        _revealFrameTick.value = 0;
        if (mounted) {
          setState(() {
            _position = main.value.position;
          });
        }
      } else {
        _syncRevealOverlayFromMain();
        if (mounted) setState(() {});
      }
    } catch (e, st) {
      debugPrint('Reveal overlay failed (${anim.id}): $e\n$st');
      _stopRevealOverlay();
    }
  }

  void _selectTool(VideoEditorTool t) {
    unawaited(_pausePreview());
    // Edit → same as tapping a clip: select timeline + clip tools navbar.
    if (t == VideoEditorTool.edit) {
      if (_clips.isEmpty) return;
      final index = _activeIndex.clamp(0, _clips.length - 1);
      _selectClip(index);
      return;
    }
    if (t == VideoEditorTool.text) {
      if (_textToolsOpen) {
        _closeTextTools();
      } else {
        _openTextTools();
      }
      return;
    }
    // Existing music → CapCut music tools navbar (not picker).
    if (t == VideoEditorTool.music && _music != null) {
      if (_musicToolsOpen) {
        _closeMusicTools();
        return;
      }
      setState(() {
        _tool = null;
        _musicToolsOpen = true;
        _musicTrackSelected = false;
        _musicVolumeOpen = false;
        _musicEditOpen = false;
        _effectsToolsOpen = false;
        _bgToolsOpen = false;
        _bgToolSheet = null;
        _animSheetOpen = false;
        _speedSheetOpen = false;
        _textToolsOpen = false;
        _selectedClipIndex = null;
        _selectedStickerId = null;
      });
      return;
    }
    // Existing effect → CapCut effects tools navbar (not picker).
    if (t == VideoEditorTool.effects && _overlayEffect != null) {
      if (_effectsToolsOpen) {
        _closeEffectsTools();
        return;
      }
      setState(() {
        _tool = null;
        _effectsToolsOpen = true;
        _effectsTrackSelected = true;
        _musicToolsOpen = false;
        _bgToolsOpen = false;
        _bgToolSheet = null;
        _animSheetOpen = false;
        _speedSheetOpen = false;
        _textToolsOpen = false;
        _selectedClipIndex = null;
        _selectedStickerId = null;
      });
      return;
    }
    // Background → CapCut navbar: Color / Image / Blur.
    if (t == VideoEditorTool.background) {
      if (_bgToolsOpen) {
        _closeBgTools();
        return;
      }
      setState(() {
        _tool = null;
        _bgToolsOpen = true;
        _bgToolSheet = null;
        _musicToolsOpen = false;
        _musicVolumeOpen = false;
        _musicEditOpen = false;
        _effectsToolsOpen = false;
        _animSheetOpen = false;
        _speedSheetOpen = false;
        _textToolsOpen = false;
        _selectedClipIndex = null;
        _selectedStickerId = null;
      });
      return;
    }
    final closing = _tool == t;
    setState(() {
      if (t == VideoEditorTool.sticker && !closing) {
        _stickersBeforeEdit = [for (final item in _placedStickers) item.copy()];
        _expandedStickers = false;
      }
      if (t == VideoEditorTool.filters && !closing) {
        _draftGrade = _savedGrade;
      }
      _tool = closing ? null : t;
      _animSheetOpen = false;
      _speedSheetOpen = false;
      _textToolsOpen = false;
      _selectedTextOverlayId = null;
      _selectedClipIndex = null;
      _selectedStickerId = null;
      _bgToolsOpen = false;
      _bgToolSheet = null;
      // Ratio / Filters / … replace Music/Effects tool chrome.
      if (!closing &&
          t != VideoEditorTool.music &&
          t != VideoEditorTool.effects) {
        _musicToolsOpen = false;
        _musicVolumeOpen = false;
        _musicEditOpen = false;
        _effectsToolsOpen = false;
      }
      if (t == VideoEditorTool.effects && !closing) {
        _effectsToolsOpen = false;
      }
      if (t == VideoEditorTool.music && !closing) {
        _musicToolsOpen = false;
        _addingMusic = false;
        _musicDraft = null;
      }
      if (closing && t == VideoEditorTool.music) {
        _musicDraft = null;
      }
    });
  }

  void _closeBgTools() {
    setState(() {
      _bgToolsOpen = false;
      _bgToolSheet = null;
      _tool = null;
    });
  }

  void _handleBgToolTap(_VideoBgTool tool) {
    unawaited(_pausePreview());
    if (tool == _VideoBgTool.image) {
      // CapCut Image: pick photo → canvas fill; sheet shows current + Replace.
      unawaited(_pickBgImage());
      setState(() => _bgToolSheet = _VideoBgTool.image);
      return;
    }
    setState(() {
      _bgToolSheet = _bgToolSheet == tool ? null : tool;
    });
  }

  Future<void> _pickBgImage() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.image);
    if (!mounted || result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null || path.isEmpty) return;
    setState(() {
      _canvas.imagePath = path;
      _canvas.blurLevel = null;
      _bgToolSheet = _VideoBgTool.image;
    });
  }

  void _finishEffectsPicker() {
    final has = _overlayEffect != null;
    setState(() {
      _tool = null;
      _effectPreviewLoading = false;
      _effectsToolsOpen = true;
      _effectsTrackSelected = has;
      _musicToolsOpen = false;
      if (has) {
        _effectStartSec = 0;
        _effectEndSec = null; // full project
      }
    });
  }

  void _closeEffectsTools() {
    setState(() {
      _effectsToolsOpen = false;
      _effectsTrackSelected = false;
      _tool = null;
    });
  }

  void _handleEffectsToolTap(String id) {
    if (!_effectsTrackSelected && id != 'add') return;
    switch (id) {
      case 'add':
        setState(() {
          _tool = VideoEditorTool.effects;
          _effectsToolsOpen = false;
        });
        return;
      case 'delete':
        setState(() {
          _overlayEffect = null;
          _effectsTrackSelected = false;
          _effectStartSec = 0;
          _effectEndSec = null;
        });
        return;
      case 'clip_start':
        {
          const step = 0.5;
          final end = _effectEndSec ?? _totalDurationSec;
          if (_effectStartSec <= 0.001) return;
          setState(() {
            _effectStartSec = (_effectStartSec - step).clamp(0.0, end - 0.5);
          });
          return;
        }
      case 'clip_end':
        {
          const step = 0.5;
          final videoEnd = _totalDurationSec;
          final curEnd = _effectEndSec ?? videoEnd;
          if (curEnd >= videoEnd - 0.001) return;
          setState(() {
            _effectEndSec = (curEnd + step).clamp(
              _effectStartSec + 0.5,
              videoEnd,
            );
          });
          return;
        }
    }
  }

  void _openTextTools({String? editOverlayId}) {
    unawaited(_pausePreview());
    if (editOverlayId != null) {
      final o = _textOverlays.overlays
          .where((e) => e.id == editOverlayId)
          .firstOrNull;
      _textFieldController.text = o?.text ?? '';
      _selectedTextOverlayId = editOverlayId;
    } else {
      // Navbar Text always starts a *new* text (slideshow parity).
      _textFieldController.text = '';
      _selectedTextOverlayId = null;
    }
    setState(() {
      _tool = null;
      _animSheetOpen = false;
      _speedSheetOpen = false;
      _musicToolsOpen = false;
      _musicVolumeOpen = false;
      _effectsToolsOpen = false;
      _bgToolsOpen = false;
      _bgToolSheet = null;
      _textToolsOpen = true;
      _selectedClipIndex = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _textFocusNode.requestFocus();
    });
  }

  void _closeTextTools() {
    _textFocusNode.unfocus();
    setState(() {
      _textToolsOpen = false;
      _selectedTextOverlayId = null;
      _tool = null;
    });
  }

  /// Filmstrip body + bottom navbar — fixed so preview never jumps on sheet open/close.
  double get _bottomWorkspaceH =>
      (_timelinePanelH - _timelineHeaderH) + AppResponsive.of(context).h(72);

  double get _mediaToolSheetHeight => _bottomWorkspaceH;

  Future<void> _addMoreClips() async {
    final result = await context.push<List<String>>(
      '/gallery?type=video&insert=1',
    );
    if (!mounted || result == null || result.isEmpty) return;
    setState(() {
      _clips.addAll(result);
      _ensureTrimSlots();
    });
    unawaited(_queuePreviewLoad(_warmAdjacentPreview));
    await Future.wait(result.map(_probeDurationOnly));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final rs = AppResponsive.of(context);
    final grade = _filterSheetOpen ? _draftGrade : _savedGrade;
    final expandedCatalog =
        (_filterSheetOpen && _expandedFilters) ||
        (_stickerSheetOpen && _expandedStickers);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_savingVideoDraft) {
          unawaited(_saveVideoDraftAndLeave());
        }
      },
      child: Scaffold(
        // Keep preview fixed while keyboard lifts TextToolsSheet (slideshow parity).
        resizeToAvoidBottomInset: _filterSheetOpen || _stickerSheetOpen,
        backgroundColor: Colors.white,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          // Clip Edit / Music / Effects / Text: Done is in timeline header — hide back.
          leading: _navbarToolActive
              ? null
              : IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                  onPressed: _savingVideoDraft ? null : _saveVideoDraftAndLeave,
                ),
          title: const AppText('Editor'),
          actions: [
            // Hide Export while tool sheets are open; keep the editor back button.
            if (!_navbarToolActive && !_stickerSheetOpen && !_bgToolsOpen)
              Padding(
                padding: EdgeInsets.only(
                  right: rs.w(12),
                  top: rs.w(8),
                  bottom: rs.w(8),
                ),
                child: TealPillButton(
                  label: 'Export',
                  onPressed: () => unawaited(_openVideoExport()),
                ),
              ),
          ],
        ),
        body: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: ColoredBox(
                    color: Colors.black,
                    // Fit the project canvas first, then contain each clip within it.
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final videoSize =
                            _controller?.value.size ?? _heldPreviewFrame?.$1;
                        if (videoSize == null) {
                          return const PreparingPreviewOverlay();
                        }

                        final canvasAr = _aspectPreset?.ratio ?? _originalRatio;
                        final nativeAr =
                            (videoSize.width > 0 && videoSize.height > 0)
                            ? videoSize.width / videoSize.height
                            : canvasAr;
                        // After Resize, video rect follows crop window aspect.
                        final crop = _cropFor(_activeIndex);
                        final videoAr =
                            (crop != null &&
                                !crop.isIdentity &&
                                crop.height > 0 &&
                                videoSize.width > 0 &&
                                videoSize.height > 0)
                            ? (crop.width * videoSize.width) /
                                  (crop.height * videoSize.height)
                            : nativeAr;
                        final maxW = constraints.maxWidth;
                        final maxH = constraints.maxHeight;
                        late final double canvasW;
                        late final double canvasH;
                        if (maxW / maxH > canvasAr) {
                          canvasH = maxH;
                          canvasW = canvasH * canvasAr;
                        } else {
                          canvasW = maxW;
                          canvasH = canvasW / canvasAr;
                        }
                        late final double videoW;
                        late final double videoH;
                        if (canvasW / canvasH > videoAr) {
                          videoH = canvasH;
                          videoW = videoH * videoAr;
                        } else {
                          videoW = canvasW;
                          videoH = videoW / videoAr;
                        }
                        final effect = _overlayEffect;
                        final showClipReveal =
                            _revealOverlayActive &&
                            (_revealImages[_activeRevealId]?.isNotEmpty ??
                                false);

                        return Center(
                          child: SizedBox(
                            width: canvasW,
                            height: canvasH,
                            child: ClipRect(
                              child: Stack(
                                fit: StackFit.expand,
                                clipBehavior: Clip.hardEdge,
                                children: [
                                  VideoCanvas(
                                    settings: _canvas,
                                    editing: _bgToolsOpen,
                                    background: _buildCanvasFill(),
                                    timelineEffect: effect == null
                                        ? null
                                        : Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              _VideoLiveEffectOverlay(
                                                key: const ValueKey(
                                                  'timeline-effect-preview',
                                                ),
                                                effect: effect,
                                                positionSec: _globalPositionSec,
                                                startSec: _effectStartSec,
                                                endSec:
                                                    _effectEndSec ??
                                                    _totalDurationSec,
                                                onFramesReady: (_) {
                                                  if (_effectPreviewLoading &&
                                                      mounted) {
                                                    setState(() {
                                                      _effectPreviewLoading =
                                                          false;
                                                    });
                                                  }
                                                },
                                              ),
                                              if (_effectPreviewLoading)
                                                const PreparingPreviewOverlay(),
                                            ],
                                          ),
                                    clipReveal: showClipReveal
                                        ? SizedBox(
                                            width: videoW,
                                            height: videoH,
                                            child: _buildRevealOverlayLayer(),
                                          )
                                        : null,
                                    diamondProgress:
                                        _revealOverlayActive &&
                                            _activeRevealId ==
                                                VideoRevealAnim.diamondOutId
                                        ? _diamondProgress
                                        : null,
                                    child: SizedBox(
                                      width: videoW,
                                      height: videoH,
                                      child: VideoGradePreview(
                                        grade: grade,
                                        child: _buildPlayer(videoSize),
                                      ),
                                    ),
                                  ),
                                  if (_selectedFrameAsset != null)
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        child: Image.asset(
                                          _selectedFrameAsset!,
                                          key: ValueKey(_selectedFrameAsset),
                                          fit: BoxFit.fill,
                                          filterQuality: FilterQuality.medium,
                                        ),
                                      ),
                                    ),
                                  ?_cutOverlay(),
                                  // CapCut live text: move / rotate / scale handles.
                                  LiveTextOverlaysLayer(
                                    project: _textOverlays,
                                    selectedOverlayId: _selectedTextOverlayId,
                                    onSelectedOverlayId: (id) {
                                      setState(() {
                                        _selectedTextOverlayId = id;
                                        if (id != null) {
                                          final o = _textOverlays.overlays
                                              .where((e) => e.id == id)
                                              .firstOrNull;
                                          if (o?.text != null) {
                                            _textFieldController.text =
                                                o!.text!;
                                          }
                                        }
                                      });
                                    },
                                    onEditOverlay: (id) =>
                                        _openTextTools(editOverlayId: id),
                                    editing: _textToolsOpen,
                                  ),
                                  // CapCut tattoo stickers on preview canvas.
                                  ..._buildPlacedStickerLayers(
                                    canvasW,
                                    canvasH,
                                  ),
                                  // Selection outline (teal — avoid FX green-screen).
                                  if (_selectedClipIndex != null)
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            border: Border.all(
                                              color: AppColors.primary,
                                              width: 2,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  // CapCut: loading while decoding selected In/Out FX
                                  // or preparing a new playback speed.
                                  if (_animPreviewLoading ||
                                      _speedPreviewLoading)
                                    const Positioned.fill(
                                      child: PreparingPreviewOverlay(),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                // Fixed play / time / undo row (never jumps when Animation/Speed opens).
                _buildPlaybackBar(rs),
                // Fixed height: Animation / Transition close must not resize the preview.
                // Transition uses the same slot as the Effects tool sheet.
                SizedBox(
                  height:
                      _editingCut == null &&
                          expandedCatalog &&
                          MediaQuery.viewInsetsOf(context).bottom == 0
                      ? math.max(
                          _bottomWorkspaceH,
                          math.min(360.0, rs.height * .43),
                        )
                      : _bottomWorkspaceH,
                  width: double.infinity,
                  // No AnimatedSwitcher cross-fade: keeping the outgoing timeline
                  // mounted attaches `_stripController` to two ListViews → assert.
                  child: _editingCut != null
                      ? TransitionSheet(
                          value: _draftCut,
                          maxSeconds: _maxCutDuration(_editingCut!),
                          applyAll: _applyAllCuts,
                          onApplyAll: (all) =>
                              setState(() => _applyAllCuts = all),
                          onChange: (cut) => setState(() => _draftCut = cut),
                          onPreview: _previewCut,
                          onClose: () => _finishCut(false),
                          onConfirm: () => _finishCut(true),
                        )
                      : _filterSheetOpen
                      ? _buildFilterSheet()
                      : _stickerSheetOpen
                      ? _buildStickerToolSheet()
                      : _clipEditorSheetOpen || _mediaToolSheetOpen
                      ? KeyedSubtree(
                          key: ValueKey(
                            _animSheetOpen
                                ? 'anim_sheet'
                                : _speedSheetOpen
                                ? 'speed_sheet'
                                : _tool == VideoEditorTool.music
                                ? 'music_sheet'
                                : 'effects_sheet',
                          ),
                          child: _animSheetOpen
                              ? _buildClipAnimationSheet(rs)
                              : _speedSheetOpen
                              ? _buildClipSpeedSheet(rs)
                              : _tool == VideoEditorTool.music
                              ? _buildMusicToolSheet(rs)
                              : _buildEffectsToolSheet(rs),
                        )
                      : KeyedSubtree(
                          key: const ValueKey('timeline_workspace'),
                          child: Column(
                            children: [
                              // Ratio / BG / Volume replace filmstrip;
                              // navbar stays.
                              Expanded(
                                child: _tool == VideoEditorTool.frame
                                    ? _buildFrameSheet(rs)
                                    : _ratioSheetOpen
                                    ? _buildRatioToolSheet(rs)
                                    : _bgSheetOpen
                                    ? _buildBgToolSheet(rs)
                                    : _musicToolsOpen &&
                                          _musicEditOpen &&
                                          _music != null
                                    ? MusicEditSheet(
                                        music: _music!,
                                        onClose: () => setState(
                                          () => _musicEditOpen = false,
                                        ),
                                        onSave: _onMusicEditSaved,
                                      )
                                    : _musicToolsOpen && _musicVolumeOpen
                                    ? _buildMusicVolumeSheet(rs)
                                    : _buildTimelineFilmstripPanel(rs),
                              ),
                              if (_selectedClipIndex != null)
                                _buildClipToolsNavbar(rs)
                              else if (_selectedStickerId != null)
                                _buildStickerEditorToolbar(rs)
                              else if (_musicToolsOpen)
                                _buildMusicEditorToolbar(rs)
                              else if (_effectsToolsOpen)
                                _buildEffectsEditorToolbar(rs)
                              else if (_bgToolsOpen)
                                _buildBackgroundEditorToolbar(rs)
                              else
                                _buildBottomTools(rs),
                            ],
                          ),
                        ),
                ),
                // Keep the entire fixed-height workspace above system navigation.
                SizedBox(height: MediaQuery.paddingOf(context).bottom),
              ],
            ),
            // Slideshow-identical TextToolsSheet overlay (keyboard lifts sheet only).
            if (_textToolsOpen)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ListenableBuilder(
                  listenable: _textFocusNode,
                  builder: (context, _) {
                    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
                    final safeBottom = MediaQuery.paddingOf(context).bottom;
                    final keyboardOpen =
                        keyboard > 0 || _textFocusNode.hasFocus;
                    final hasOverlay = _selectedTextOverlayId != null;
                    final bodyH = (hasOverlay && !keyboardOpen)
                        ? TextToolsSheet.sheetBodyHeight
                        : 64.0;
                    return AnimatedPadding(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOut,
                      padding: EdgeInsets.only(
                        bottom: keyboard > 0 ? keyboard : safeBottom,
                      ),
                      child: Material(
                        elevation: 12,
                        color: Colors.white,
                        clipBehavior: Clip.hardEdge,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOut,
                          height: bodyH,
                          clipBehavior: Clip.hardEdge,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            border: Border(
                              top: BorderSide(color: AppColors.border),
                            ),
                          ),
                          child: TextToolsSheet(
                            project: _textOverlays,
                            controller: _textFieldController,
                            focusNode: _textFocusNode,
                            selectedOverlayId: _selectedTextOverlayId,
                            onSelectedOverlayId: (id) =>
                                setState(() => _selectedTextOverlayId = id),
                            onClose: _closeTextTools,
                            onConfirm: () => setState(() {}),
                            compactKeyboardPhase: !hasOverlay || keyboardOpen,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  VideoExportRequest _videoExportRequest() {
    final clips = <VideoExportClip>[];
    for (var i = 0; i < _clips.length; i++) {
      final canvas = i < _canvases.length
          ? _canvases[i]
          : VideoCanvasSettings();
      double? blur;
      String? background;
      final level = canvas.blurLevel;
      if (level != null && level > 0) {
        blur = _bgBlurSigmas[level.clamp(0, _bgBlurSigmas.length - 1)];
      } else if (canvas.imagePath != null && canvas.imagePath!.isNotEmpty) {
        background = canvas.imagePath;
      }
      final pitch =
          i >= 0 && i < _clipChangePitch.length && _clipChangePitch[i];
      clips.add(
        VideoExportClip(
          path: _clips[i],
          trimIn: _trimIn(i),
          trimOut: math.max(_trimIn(i) + 0.05, _trimOut(i)),
          speed: _speedFor(i),
          volume: _volumeFor(i),
          changePitch: pitch,
          crop: _cropFor(i),
          canvasColor: canvas.color,
          canvasOpacity: canvas.opacity,
          canvasScale: canvas.scale,
          blurSigma: blur,
          backgroundImage: background,
        ),
      );
    }
    return VideoExportRequest(
      clips: clips,
      aspectRatio: _aspectPreset?.ratio ?? _originalRatio,
      grade: _filterSheetOpen ? _draftGrade : _savedGrade,
      musicClips: _allMusicTracks,
      frameAsset: _selectedFrameAsset,
      stickers: [
        for (final sticker in _placedStickers) ?_exportSticker(sticker),
      ],
    );
  }

  VideoExportSticker? _exportSticker(_PlacedVideoSticker sticker) {
    final image = sticker.image;
    final (start, end) = _stickerRange(sticker);
    if (image is AssetImage) {
      return VideoExportSticker(
        path: image.assetName,
        isAsset: true,
        nx: sticker.nx,
        ny: sticker.ny,
        scale: sticker.scale,
        startSec: start,
        endSec: end,
        mirrored: sticker.mirrored,
        quarterTurns: sticker.quarterTurns,
      );
    }
    if (image is FileImage) {
      return VideoExportSticker(
        path: image.file.path,
        isAsset: false,
        nx: sticker.nx,
        ny: sticker.ny,
        scale: sticker.scale,
        startSec: start,
        endSec: end,
        mirrored: sticker.mirrored,
        quarterTurns: sticker.quarterTurns,
      );
    }
    return null;
  }

  /// Pause playback, then open the video export screen (resolution + encode).
  Future<void> _openVideoExport() async {
    await _pausePreview();
    if (!mounted || _clips.isEmpty) return;
    _ffmpegHold ??= Completer<void>();
    try {
      await FFmpegKit.cancel();
      if (!mounted) return;
      await context.push('/video-export', extra: _videoExportRequest());
    } finally {
      _releaseEditorFfmpeg();
    }
  }

  /// CapCut: pause preview when opening tools / Animation.
  Future<void> _pausePreview() async {
    _playToggleGen++; // invalidate in-flight play→BGM→resume
    final c = _controller;
    if (_playing && mounted) setState(() => _playing = false);
    if (c?.value.isPlaying ?? false) await c!.pause();
    await _pauseBgm();
    if (mounted && c != null && identical(c, _controller)) {
      _syncRevealOverlayFromMain();
    }
  }

  Future<void> _pauseBgm() async {
    _bgmSyncRequest++;
    try {
      await _bgmPlayer.pause();
    } catch (_) {}
  }

  Future<void> _stopBgm() async {
    _bgmSyncRequest++;
    try {
      await _bgmPlayer.stop();
    } catch (_) {}
    _bgmTrack = null;
  }

  /// Music window on the project timeline: [start, end).
  (double, double) _musicTimelineRange([MusicTrack? track]) {
    final m = track ?? _music;
    final total = _totalDurationSec;
    if (m == null) return (0.0, 0.0);
    return clampTimelineRange(
      start: m.timelineStartSec,
      end: m.timelineEndSec ?? total,
      duration: total,
      minimumLength: 0.1,
    );
  }

  MusicTrack? _musicAt(double second) =>
      musicClipAt(_allMusicTracks, second, _totalDurationSec);

  /// Probe file/asset length so the lane matches real music duration.
  Future<double?> _probeMusicDurationSec(MusicTrack track) async {
    if (track.duration != null && track.duration!.inMilliseconds > 0) {
      return track.duration!.inMilliseconds / 1000.0;
    }
    final player = AudioPlayer();
    try {
      final d = track.isAsset
          ? await player.setAsset(track.path)
          : await player.setFilePath(track.path);
      final resolved = d ?? player.duration;
      if (resolved == null || resolved.inMilliseconds <= 0) return null;
      return resolved.inMilliseconds / 1000.0;
    } catch (_) {
      return null;
    } finally {
      await player.dispose();
    }
  }

  void _scrollStripByDx(double dx) {
    if (_stripController.positions.length != 1) return;
    final next = (_stripController.offset - dx).clamp(
      0.0,
      _stripController.position.maxScrollExtent,
    );
    _syncingStrip = true;
    _stripController.jumpTo(next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncingStrip = false;
    });
  }

  void _commitMusicTimelineRange(double start, double end) {
    final m = _music;
    if (m == null) return;
    final total = _totalDurationSec;
    final (s, e) = clampTimelineRange(start: start, end: end, duration: total);
    try {
      final result = insertMusicClip(
        clips: _otherMusicTracks,
        incoming: m.copyWith(timelineStartSec: s, timelineEndSec: e),
        timelineDuration: total,
      );
      setState(() {
        _music = result.inserted;
        _otherMusicTracks
          ..clear()
          ..addAll(
            result.clips.where((track) => !identical(track, result.inserted)),
          );
        _bgmTrack = null;
      });
    } on StateError {
      // Keep the previous range when there is no room at the drop point.
    }
  }

  void _commitMusicTimelineMove(MusicTrack track, double start) {
    final result = moveMusicClip(
      clips: _allMusicTracks,
      moving: track,
      desiredStart: start,
      timelineDuration: _totalDurationSec,
    );
    setState(() {
      _music = result.moved;
      _otherMusicTracks
        ..clear()
        ..addAll(result.clips.where((clip) => !identical(clip, result.moved)));
      _musicToolsOpen = true;
      _musicTrackSelected = true;
      _bgmPath = null;
      _bgmTrack = null;
    });
    unawaited(_stopBgm());
  }

  /// Mix committed music with video. Timeline longer than clip → loop.
  Future<void> _syncBgmToPlayhead({bool forceSeek = true}) {
    final request = ++_bgmSyncRequest;
    final gen = _playToggleGen;
    final videoSec = _globalPositionSec;
    final task = _bgmSyncQueue.then((_) async {
      if (!mounted || request != _bgmSyncRequest || gen != _playToggleGen) {
        return;
      }
      await _syncBgmAt(videoSec, forceSeek, gen, request);
    });
    _bgmSyncQueue = task.catchError((Object error, StackTrace stackTrace) {
      debugPrint('Could not sync video editor music: $error');
      debugPrintStack(stackTrace: stackTrace);
    });
    return task;
  }

  Future<void> _syncBgmAt(
    double videoSec,
    bool forceSeek,
    int gen,
    int request,
  ) async {
    final m = _musicAt(videoSec);
    if (m == null || _stoppedAtClipEnd) {
      await _pauseBgm();
      return;
    }
    final total = _totalDurationSec;
    if (videoSec >= total - 0.04) {
      await _pauseBgm();
      return;
    }
    final (tStart, tEnd) = _musicTimelineRange(m);
    if (videoSec < tStart || videoSec >= tEnd) {
      await _pauseBgm();
      return;
    }
    try {
      if (_bgmPath != m.path) {
        if (m.isAsset) {
          await _bgmPlayer.setAsset(m.path);
        } else {
          await _bgmPlayer.setFilePath(m.path);
        }
        _bgmPath = m.path;
      }
      if (!mounted || gen != _playToggleGen || request != _bgmSyncRequest) {
        return;
      }
      final clipStart = m.clipStartSec;
      final sourceDur = m.duration?.inMilliseconds != null
          ? m.duration!.inMilliseconds / 1000.0
          : (_bgmPlayer.duration?.inMilliseconds ?? 60000) / 1000.0;
      final clipEnd = (m.clipEndSec ?? sourceDur).clamp(
        clipStart + 0.1,
        sourceDur,
      );
      final clipLen = math.max(0.1, clipEnd - clipStart);
      final into = videoSec - tStart;
      final target = (m.volume / 100.0).clamp(0.0, 1.0);
      final window = (tEnd - tStart).clamp(0.1, 36000.0);
      final fadeDur = math.min(1.5, window / 2);
      var vol = target;
      if (m.fadeIn && into < fadeDur) {
        vol = target * (into / fadeDur).clamp(0.0, 1.0);
      }
      final remain = tEnd - videoSec;
      if (m.fadeOut && remain < fadeDur) {
        vol = math.min(vol, target * (remain / fadeDur).clamp(0.0, 1.0));
      }
      await _bgmPlayer.setVolume(vol);
      if (!mounted || gen != _playToggleGen || request != _bgmSyncRequest) {
        return;
      }
      // Loop the source clip when the timeline window is longer (CapCut).
      final audioSec = clipStart + (into % clipLen);
      if (forceSeek || !_bgmPlayer.playing || !identical(_bgmTrack, m)) {
        await _bgmPlayer.seek(
          Duration(milliseconds: (audioSec * 1000).round()),
        );
      }
      _bgmTrack = m;
      if (mounted && gen == _playToggleGen && !_bgmPlayer.playing) {
        unawaited(
          _bgmPlayer.play().onError((error, stackTrace) {
            debugPrint('Could not play video editor music: $error');
            debugPrintStack(stackTrace: stackTrace);
          }),
        );
      }
    } catch (error, stackTrace) {
      debugPrint('Could not load video editor music: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  /// X on Music picker — discard draft, keep previously committed music.
  void _cancelMusicPicker() {
    setState(() {
      _musicDraft = null;
      _addingMusic = false;
      _tool = null;
    });
  }

  /// ✓ on Music picker — commit draft onto timeline, then music tools navbar.
  Future<void> _confirmMusicPicker() async {
    final draft = _musicDraft;
    final total = _totalDurationSec;
    final unchanged = !_addingMusic && identical(draft, _music);
    ({List<MusicTrack> clips, MusicTrack inserted})? result;
    if (draft != null && !unchanged) {
      final probed = await _probeMusicDurationSec(draft);
      if (!mounted) return;
      final musicDur =
          (probed ?? (draft.duration?.inMilliseconds ?? 0) / 1000.0).clamp(
            0.5,
            36000.0,
          );
      final start = _addingMusic
          ? _globalPositionSec
          : (_music?.timelineStartSec ?? 0);
      final end = math.min(total, start + musicDur).toDouble();
      final incoming = draft.copyWith(
        duration: probed != null
            ? Duration(milliseconds: (probed * 1000).round())
            : draft.duration,
        timelineStartSec: start,
        timelineEndSec: end,
        clipStartSec: 0,
        clearClipEnd: true,
      );
      try {
        result = insertMusicClip(
          clips: _addingMusic ? _allMusicTracks : _otherMusicTracks,
          incoming: incoming,
          timelineDuration: total,
        );
      } on StateError {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: AppText('Move the playhead to an empty music position.'),
          ),
        );
        return;
      }
    }
    setState(() {
      if (result != null) {
        final committed = result;
        _music = committed.inserted;
        _otherMusicTracks
          ..clear()
          ..addAll(
            committed.clips.where(
              (track) => !identical(track, committed.inserted),
            ),
          );
      } else if (!_addingMusic && !unchanged) {
        _music = _otherMusicTracks.isEmpty
            ? null
            : _otherMusicTracks.removeLast();
      }
      _musicDraft = null;
      _addingMusic = false;
      _bgmPath = null;
      _bgmTrack = null;
      _tool = null;
      _musicToolsOpen = true;
      _musicVolumeOpen = false;
      _musicEditOpen = false;
      _musicTrackSelected = false;
      _effectsToolsOpen = false;
      _selectedClipIndex = null;
    });
    unawaited(_stopBgm());
  }

  void _closeMusicTools() {
    setState(() {
      _musicToolsOpen = false;
      _musicVolumeOpen = false;
      _musicEditOpen = false;
      _musicTrackSelected = false;
      _tool = null;
    });
  }

  Future<void> _clearCommittedMusic() async {
    setState(() {
      _music = _otherMusicTracks.isEmpty
          ? null
          : _otherMusicTracks.removeLast();
      _musicDraft = null;
      _musicTrackSelected = _music != null;
      _musicVolumeOpen = false;
      _musicEditOpen = false;
      _bgmPath = null;
      _bgmTrack = null;
    });
    await _stopBgm();
  }

  void _onMusicEditSaved(MusicTrack updated) {
    final total = _totalDurationSec;
    final clipLen = math.max(
      0.5,
      (updated.clipEndSec ?? (updated.duration?.inMilliseconds ?? 0) / 1000.0) -
          updated.clipStartSec,
    );
    final start = updated.timelineStartSec.clamp(0.0, total);
    final end = math.min(total, start + clipLen).toDouble();
    try {
      final result = insertMusicClip(
        clips: _otherMusicTracks,
        incoming: updated.copyWith(
          timelineStartSec: start,
          timelineEndSec: end,
        ),
        timelineDuration: total,
      );
      setState(() {
        _music = result.inserted;
        _otherMusicTracks
          ..clear()
          ..addAll(
            result.clips.where((track) => !identical(track, result.inserted)),
          );
        _musicEditOpen = false;
        _bgmPath = null;
        _bgmTrack = null;
      });
    } on StateError {
      return;
    }
    unawaited(_stopBgm());
  }

  void _handleMusicToolTap(String id) {
    if (!_musicTrackSelected && id != 'add') return;
    switch (id) {
      case 'add':
        setState(() {
          _addingMusic = true;
          _musicVolumeOpen = false;
          _musicEditOpen = false;
          _musicToolsOpen = false;
          _musicDraft = null;
          _tool = VideoEditorTool.music;
        });
        unawaited(_pausePreview());
        return;
      case 'replace':
        setState(() {
          _addingMusic = false;
          _musicVolumeOpen = false;
          _musicEditOpen = false;
          _musicToolsOpen = false;
          _musicDraft = _music;
          _tool = VideoEditorTool.music;
        });
        unawaited(_pausePreview());
        return;
      case 'split':
        _splitMusicAtPlayhead();
        return;
      case 'volume':
        setState(() {
          _musicEditOpen = false;
          _musicVolumeOpen = true;
        });
        return;
      case 'edit':
        unawaited(_pausePreview());
        setState(() {
          _musicVolumeOpen = false;
          _musicEditOpen = true;
        });
        return;
      case 'delete':
        unawaited(_clearCommittedMusic());
        return;
    }
  }

  void _splitMusicAtPlayhead() {
    if (!_musicTrackSelected) return;
    final splitSec = _scrubPositionSec ?? _globalPositionSec;
    final selected = _music;
    if (selected == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: AppText('Select a music clip to split it.')),
      );
      return;
    }
    final (start, end) = _musicTimelineRange(selected);
    if (splitSec < start + 0.5 || splitSec > end - 0.5) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: AppText(
            'Move the playhead inside the selected music clip to split it.',
          ),
        ),
      );
      return;
    }

    final sourceEnd =
        selected.clipEndSec ??
        (selected.duration?.inMilliseconds.toDouble() ?? 0) / 1000.0;
    final sourceAtSplit = selected.clipStartSec + splitSec - start;
    if (sourceEnd > 0 && sourceAtSplit >= sourceEnd - 0.05) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: AppText('The music clip is too short to split here.'),
        ),
      );
      return;
    }

    final left = selected.copyWith(
      timelineEndSec: splitSec,
      clipEndSec: sourceAtSplit,
      fadeOut: false,
    );
    final right = selected.copyWith(
      timelineStartSec: splitSec,
      clipStartSec: sourceAtSplit,
      fadeIn: false,
    );
    final remaining = _allMusicTracks
        .where((track) => !identical(track, selected))
        .toList();
    unawaited(_pausePreview());
    unawaited(_pauseBgm());
    setState(() {
      _music = right;
      _otherMusicTracks
        ..clear()
        ..addAll(remaining)
        ..add(left);
      _musicToolsOpen = true;
      _musicTrackSelected = true;
      _musicVolumeOpen = false;
      _musicEditOpen = false;
      _bgmPath = null;
      _bgmTrack = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: AppText('Music split into two clips.')),
    );
  }

  /// Fills the already-sized video frame (native aspect, CapCut contain).
  /// Applies per-clip Resize (crop + rotate) when set.
  ///
  /// Parent [SizedBox] already uses the crop-window aspect ratio. Position the
  /// full video so the selected crop rect exactly fills that frame — no
  /// FittedBox.cover (over-zoom) and no Transform.scale (layout-size bug).
  Widget _buildPlayer(Size videoSize) {
    final controller = _controller;
    final frame = _heldPreviewFrame?.$2;
    final Widget player = controller != null
        ? VideoPlayer(controller)
        : frame == null
        ? const SizedBox.expand()
        : Image.file(
            File(frame),
            fit: BoxFit.fill,
            errorBuilder: (_, _, _) => const SizedBox.expand(),
          );
    final crop = _cropFor(_activeIndex);
    if (crop == null || crop.isIdentity) return player;

    final vw = videoSize.width <= 0 ? 1.0 : videoSize.width;
    final vh = videoSize.height <= 0 ? 1.0 : videoSize.height;
    final rad = crop.degrees * math.pi / 180;
    final cw = crop.width.clamp(0.05, 4.0);
    final ch = crop.height.clamp(0.05, 4.0);

    // Slight expand when rotated so corners aren't clipped early.
    final rotPad = () {
      if (crop.degrees.abs() < 0.5) return 1.0;
      final a = crop.degrees.abs() * math.pi / 180;
      final c = math.cos(a).abs();
      final s = math.sin(a).abs();
      return math.max((cw * c + ch * s) / cw, (cw * s + ch * c) / ch);
    }();

    return LayoutBuilder(
      builder: (context, constraints) {
        final frameW = constraints.maxWidth;
        // Crop window → frame: display full video at a size where crop fills.
        final scale = (frameW / (cw * vw)) * rotPad;
        final displayW = vw * scale;
        final displayH = vh * scale;
        final left = -crop.left * displayW;
        final top = -crop.top * displayH;

        Widget content = Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned(
              left: left,
              top: top,
              width: displayW,
              height: displayH,
              child: player,
            ),
          ],
        );
        if (crop.degrees.abs() >= 0.5) {
          content = Transform.rotate(angle: rad, child: content);
        }
        return ClipRect(child: content);
      },
    );
  }

  /// Fixed chrome under preview: time + play/pause + undo/redo.
  Widget _buildPlaybackBar(AppResponsive rs) {
    return Container(
      height: _timelineHeaderH,
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      padding: EdgeInsets.only(left: rs.w(14), right: rs.w(6)),
      child: _timelineHeaderRow(rs),
    );
  }

  /// Filmstrip + playhead only (playback bar is fixed above).
  /// Height comes from parent [Expanded] so sheet open/close keeps preview stable.
  Widget _buildTimelineFilmstripPanel(AppResponsive rs) {
    return ColoredBox(
      color: Colors.white,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final playheadX = constraints.maxWidth / 2;
          return Stack(
            children: [
              Positioned.fill(
                child: Directionality(
                  // Scrubbing and the playhead use left-to-right media coordinates.
                  textDirection: TextDirection.ltr,
                  child: _videoFilmstrip(rs, playheadX),
                ),
              ),
              Positioned(
                left: playheadX - 1,
                top: 0,
                bottom: rs.h(36),
                child: IgnorePointer(
                  child: Container(width: 2, color: AppColors.primary),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _timelineHeaderRow(AppResponsive rs) {
    return Row(
      children: [
        SizedBox(
          width: rs.w(96),
          child: Align(
            alignment: Alignment.centerLeft,
            child: AppText(
              '${_fmtSec(_scrubPositionSec ?? _globalPositionSec)} / ${_fmtSec(_totalDurationSec)}',
              style: TextStyle(
                fontSize: rs.sp(12),
                color: AppColors.textMuted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        Expanded(
          child: Center(
            child: IconButton(
              padding: EdgeInsets.zero,
              onPressed: _playButtonEnabled ? _togglePlay : null,
              icon: Icon(
                _playing || _animPreviewPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                size: rs.r(32),
                color: _playButtonEnabled ? Colors.black87 : Colors.black26,
              ),
            ),
          ),
        ),
        SizedBox(
          width: rs.w(96),
          child: Align(
            alignment: Alignment.centerRight,
            child: () {
              // Speed / Animation / Ratio / Sticker / BG / picker / Volume: sheet has ✓.
              if (_editingCut != null ||
                  _clipEditorSheetOpen ||
                  _mediaToolSheetOpen ||
                  _filterSheetOpen ||
                  _ratioSheetOpen ||
                  _stickerSheetOpen ||
                  _bgSheetOpen ||
                  _musicVolumeOpen ||
                  _musicEditOpen) {
                return const SizedBox.shrink();
              }
              // Music / Effects / Background tools → Done ✓
              if (_musicToolsOpen || _effectsToolsOpen || _bgToolsOpen) {
                return IconButton(
                  padding: EdgeInsets.zero,
                  onPressed: _musicToolsOpen
                      ? _closeMusicTools
                      : _effectsToolsOpen
                      ? _closeEffectsTools
                      : _closeBgTools,
                  icon: Icon(
                    Icons.check,
                    color: AppColors.primary,
                    size: rs.r(24),
                  ),
                );
              }
              if (_selectedClipIndex != null) {
                return IconButton(
                  padding: EdgeInsets.zero,
                  onPressed: _clearClipSelection,
                  icon: Icon(
                    Icons.check,
                    color: AppColors.primary,
                    size: rs.r(24),
                  ),
                );
              }
              if (_selectedStickerId != null) {
                return IconButton(
                  padding: EdgeInsets.zero,
                  onPressed: () => setState(() => _selectedStickerId = null),
                  icon: Icon(
                    Icons.check,
                    color: AppColors.primary,
                    size: rs.r(24),
                  ),
                );
              }
              return Row(
                mainAxisAlignment: MainAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.undo_rounded,
                    color: AppColors.textMuted,
                    size: rs.r(22),
                  ),
                  SizedBox(width: rs.w(12)),
                  Icon(
                    Icons.redo_rounded,
                    color: AppColors.textMuted,
                    size: rs.r(22),
                  ),
                ],
              );
            }(),
          ),
        ),
      ],
    );
  }

  bool get _hasMusicLane => _music != null;
  bool get _hasEffectLane => _overlayEffect != null;
  (double, double) _stickerRange(_PlacedVideoSticker sticker) {
    final total = _totalDurationSec;
    final minimum = math.min(0.5, total);
    final start = sticker.startSec.clamp(0.0, total - minimum).toDouble();
    final end = sticker.endSec.clamp(start + minimum, total).toDouble();
    return (start, end);
  }

  List<int> get _stickerLaneIndices {
    final spans = <({double start, double end})>[];
    for (final sticker in _placedStickers) {
      final (start, end) = _stickerRange(sticker);
      spans.add((start: start, end: end));
    }
    return stickerTimelineLanes(spans);
  }

  int get _stickerLaneCount {
    final lanes = _stickerLaneIndices;
    return lanes.isEmpty ? 0 : lanes.reduce(math.max) + 1;
  }

  int? get _selectedStickerLane {
    final index = _placedStickers.indexWhere((s) => s.id == _selectedStickerId);
    return index < 0 ? null : _stickerLaneIndices[index];
  }

  double _cutTime(int index) {
    var time = 0.0;
    for (var i = 0; i <= index; i++) {
      time += _visibleDuration(i);
    }
    return time;
  }

  double _maxCutDuration(int index) {
    final shorter = math.min(
      _visibleDuration(index),
      _visibleDuration(index + 1),
    );
    return (shorter * 10).floor().clamp(
          (cutTransitionMinSeconds * 10).round(),
          (cutTransitionMaxSeconds * 10).round(),
        ) /
        10;
  }

  Iterable<Widget> _cutMarkers(double pps, double height) sync* {
    var x = 0.0;
    for (var i = 0; i < _clips.length - 1; i++) {
      x += _visibleDuration(i) * pps;
      final width = math.min(
        36.0,
        math.min(_visibleDuration(i), _visibleDuration(i + 1)) * pps,
      );
      yield Positioned(
        left: x - width / 2,
        top: (height - 36) / 2,
        width: width,
        height: 36,
        child: Semantics(
          label: tr('Transition {0}', [i + 1]),
          button: true,
          child: CutMarker(
            selected: _cuts[i].video != null,
            onTap: () => _openCut(i),
          ),
        ),
      );
    }
  }

  Widget? _cutOverlay() {
    if (_animSheetOpen || _clips.length < 2) return null;
    final time = _globalPositionSec;
    for (final i in [_activeIndex - 1, _activeIndex]) {
      if (i < 0 || i >= _cuts.length) continue;
      if (_editingCut != null && _editingCut != i) continue;
      final effect = i == _editingCut ? _draftCut : _cuts[i];
      final video = effect.video;
      if (video == null) continue;
      final duration = math.min(effect.seconds, _maxCutDuration(i));
      final offset = time - _cutTime(i);
      if (offset.abs() > duration / 2) continue;
      FileImage? adjacent;
      final onIncoming = _activeIndex == i + 1;
      if (video.effect.id == 'remote_cut_paper_ball') {
        final other = onIncoming ? i : i + 1;
        final stills = _filmstripFrames[_clips[other]];
        if (stills != null && stills.isNotEmpty) {
          final seconds = onIncoming ? _trimOut(other) : _trimIn(other);
          adjacent = FileImage(
            File(
              stills[(seconds * _filmstripFps).floor().clamp(
                0,
                stills.length - 1,
              )],
            ),
          );
        }
      }
      return CutOverlay(
        key: ValueKey(i),
        video: video,
        adjacentFrame: adjacent,
        showOutside: onIncoming,
        progress: (offset / duration + .5).clamp(0.0, 1.0),
        playing: _playing && !_loadingClip,
        duration: Duration(milliseconds: (duration * 1000).round()),
      );
    }
    return null;
  }

  void _openCut(int index) {
    _scrubTimer?.cancel();
    _userScrubbing = false;
    _scrubPositionSec = null;
    _lastScrubSec = -1;
    _clearAnimPreviewState(stopOverlay: true);
    final saved = _cuts[index];
    setState(() {
      _editingCut = index;
      _applyAllCuts = false;
      _draftCut = (
        video: saved.video,
        seconds: math.max(
          cutTransitionMinSeconds,
          math.min(saved.seconds, _maxCutDuration(index)),
        ),
      );
    });
    unawaited(_previewCut());
  }

  Future<void> _previewCut() async {
    final index = _editingCut;
    if (index == null) return;
    final request = ++_cutRequest;
    await _pausePreview();
    if (!mounted || request != _cutRequest) return;
    final cut = _cutTime(index);
    final lead = math.min(.85, _visibleDuration(index) * .9);
    await _seekGlobal(cut - lead);
    if (!mounted || request != _cutRequest || _activeIndex != index) return;
    final player = _controller;
    if (player == null) return;
    await player.play();
    if (mounted && request == _cutRequest) {
      unawaited(_syncBgmToPlayhead());
    }
  }

  Future<void> _finishCut(bool save) async {
    final index = _editingCut;
    if (index == null) return;
    final request = ++_cutRequest;
    await _pausePreview();
    if (!mounted || request != _cutRequest) return;
    setState(() {
      if (save) {
        if (_applyAllCuts) {
          _cuts.fillRange(0, _cuts.length, _draftCut);
        } else {
          _cuts[index] = _draftCut;
        }
      }
      _editingCut = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncStripToPlayhead();
    });
  }

  void _splitClip(int index) {
    final cut = _position.inMilliseconds / 1000.0;
    final start = _trimIn(index);
    final end = _trimOut(index);
    final minimum = .5 * math.max(1.0, _speedFor(index));
    if (_loadingClip ||
        index != _activeIndex ||
        cut - start < minimum ||
        end - cut < minimum) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: AppText('Leave at least 0.5s on each side of the split.'),
        ),
      );
      return;
    }

    final right = index + 1;
    setState(() {
      _clips.insert(right, _clips[index]);
      _cuts.insert(index, _noCut);
      _clipTrimIn.insert(right, cut);
      _clipTrimOut.insert(right, _clipTrimOut[index]);
      _clipTrimOut[index] = cut;
      _clipVolumes.insert(right, _clipVolumes[index]);
      _clipSpeeds.insert(right, _clipSpeeds[index]);
      _clipChangePitch.insert(right, _clipChangePitch[index]);
      _clipCrops.insert(right, _clipCrops[index]);
      _canvases.insert(
        right,
        VideoCanvasSettings()
          ..copyFillFrom(_canvases[index])
          ..scale = _canvases[index].scale,
      );
      // Keep the original opening and ending animations at the outer edges.
      _clipRevealIds.insert(right, null);
      _clipRevealDurSec.insert(right, null);
      _clipOutRevealIds.insert(index, null);
      _clipOutRevealDurSec.insert(index, null);
      _selectedClipIndex = null;
      _activeIndex = right;
      _stoppedAtClipEnd = false;
    });
    _syncRevealOverlayFromMain();
    _syncStripToPlayhead();
  }

  Future<void> _reorderClip(int from, int to) async {
    if (from == to ||
        from < 0 ||
        to < 0 ||
        from >= _clips.length ||
        to >= _clips.length ||
        _loadingClip) {
      return;
    }

    final wasPlaying = _playing;
    final activeBefore = _activeIndex;
    final activeSourcePosition = _position;
    final incomingCuts = <CutTransition>[_noCut, for (final cut in _cuts) cut];
    void move<T>(List<T> values) {
      final item = values.removeAt(from);
      values.insert(to, item);
    }

    await _pausePreview();
    if (!mounted) return;
    setState(() {
      move(_clips);
      move(_clipTrimIn);
      move(_clipTrimOut);
      move(_clipVolumes);
      move(_clipSpeeds);
      move(_clipChangePitch);
      move(_clipCrops);
      move(_canvases);
      move(_clipRevealIds);
      move(_clipRevealDurSec);
      move(_clipOutRevealIds);
      move(_clipOutRevealDurSec);
      move(incomingCuts);
      _cuts
        ..clear()
        ..addAll(incomingCuts.skip(1));

      if (activeBefore == from) {
        _activeIndex = to;
      } else if (from < to && activeBefore > from && activeBefore <= to) {
        _activeIndex = activeBefore - 1;
      } else if (from > to && activeBefore >= to && activeBefore < from) {
        _activeIndex = activeBefore + 1;
      }
      _selectedClipIndex = null;
      _editingCut = null;
      _stoppedAtClipEnd = false;
    });

    final activeMoved = activeBefore == from;
    if (activeMoved) {
      unawaited(() async {
        final loaded = await _loadClip(
          _activeIndex,
          seekTo: activeSourcePosition,
        );
        if (loaded && wasPlaying && mounted) await _togglePlay();
      }());
    } else if (wasPlaying) {
      unawaited(_togglePlay());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncStripToPlayhead();
    });
  }

  Widget _videoFilmstrip(AppResponsive rs, double playheadX) {
    final leftPad = playheadX.clamp(0.0, 800.0).toDouble();
    final pps = _pixelsPerSecond;
    final thumbH = _thumbH;
    final totalW = _totalDurationSec * pps;
    final hasMusic = _hasMusicLane;
    final hasEffect = _hasEffectLane;
    final stickerLanes = _stickerLaneIndices;
    final stickerRows = stickerLanes.isEmpty
        ? 0
        : stickerLanes.reduce(math.max) + 1;
    final visibleStickerRows = math.min(stickerRows, 3);
    final selectedStickerLane = _selectedStickerLane;
    final stickerLaneHeights = [
      for (var row = 0; row < stickerRows; row++)
        rs.h(row == selectedStickerLane ? 34 : 12),
    ];
    final stickerLaneTops = <double>[];
    var stickerTotalH = 0.0;
    for (final laneHeight in stickerLaneHeights) {
      stickerLaneTops.add(stickerTotalH);
      stickerTotalH += laneHeight;
    }
    final visibleStickerH = stickerLaneHeights
        .take(visibleStickerRows)
        .fold<double>(0, (sum, height) => sum + height);
    final lineH = rs.h(6);
    // CapCut: full purple bar when tools open / track selected.
    final effectLaneH = (_effectsToolsOpen || _effectsTrackSelected)
        ? rs.h(34)
        : lineH;
    final musicLaneH = (_musicToolsOpen || _musicTrackSelected)
        ? rs.h(34)
        : lineH;
    final rulerH = rs.h(18);
    final gapH = rs.h(4);
    final underH =
        (hasEffect ? effectLaneH + rs.h(4) : 0.0) +
        (hasMusic ? musicLaneH + rs.h(4) : 0.0) +
        (hasEffect && hasMusic ? rs.h(2) : 0.0) +
        (stickerRows > 0 ? visibleStickerH + rs.h(4) : 0.0);
    const handleW = _SelectedVideoClip.handleW;

    return Listener(
      onPointerDown: (event) => _onTimelinePointerDown(event, playheadX),
      onPointerMove: (event) => _onTimelinePointerMove(event, playheadX),
      onPointerUp: _onTimelinePointerUp,
      onPointerCancel: _onTimelinePointerUp,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () {
          if (_musicToolsOpen && _musicTrackSelected) {
            setState(() => _musicTrackSelected = false);
          } else if (_selectedStickerId != null) {
            setState(() => _selectedStickerId = null);
          } else if (_selectedClipIndex != null) {
            _clearClipSelection();
          }
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: ListView(
                key: _filmstripViewportKey,
                controller: _stripController,
                scrollDirection: Axis.horizontal,
                physics:
                    (_trimDragging ||
                        _musicTrimDragging ||
                        _effectTrimDragging ||
                        _stickerTrimDragging ||
                        _timelinePinching)
                    ? const NeverScrollableScrollPhysics()
                    : const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(leftPad, 0, playheadX, 0),
                children: [
                  SizedBox(
                    width: totalW,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: rulerH,
                          width: totalW,
                          child: CustomPaint(
                            painter: _TimelineRulerPainter(
                              totalSec: _totalDurationSec,
                              pixelsPerSecond: pps,
                              labelStyle: TextStyle(
                                fontSize: rs.sp(10),
                                color: AppColors.textMuted,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(height: gapH),
                        SizedBox(
                          height: thumbH,
                          width: totalW,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Row(
                                children: [
                                  for (var i = 0; i < _clips.length; i++)
                                    _clipFilmstripTile(
                                      index: i,
                                      width: _visibleDuration(i) * pps,
                                      height: thumbH,
                                      pps: pps,
                                    ),
                                ],
                              ),
                              if (_selectedClipIndex == null)
                                ..._cutMarkers(pps, thumbH),
                            ],
                          ),
                        ),
                        if (underH > 0) ...[
                          SizedBox(height: rs.h(4)),
                          // Effect/music lanes overlaid outside ListView so
                          // trim/move handles beat strip scroll (slideshow).
                          if (hasEffect) SizedBox(height: effectLaneH),
                          if (hasEffect && hasMusic) SizedBox(height: rs.h(2)),
                          if (hasMusic) SizedBox(height: musicLaneH),
                          if (stickerRows > 0)
                            SizedBox(height: visibleStickerH),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Effect trim/move UI outside ListView (slideshow effect lane).
            if (hasEffect)
              ListenableBuilder(
                listenable: _stripController,
                builder: (context, _) {
                  final effectTop = rulerH + gapH + thumbH + rs.h(4);
                  return Positioned(
                    left: 0,
                    right: 0,
                    top: effectTop,
                    height: effectLaneH,
                    child: _effectTimelineLane(
                      rs: rs,
                      width: totalW,
                      height: effectLaneH,
                      pps: pps,
                      leftPad: leftPad,
                    ),
                  );
                },
              ),
            // Music trim UI outside ListView so `<`/`>` drag is smooth.
            if (hasMusic)
              ListenableBuilder(
                listenable: _stripController,
                builder: (context, _) {
                  final musicTop =
                      rulerH +
                      gapH +
                      thumbH +
                      rs.h(4) +
                      (hasEffect ? effectLaneH + rs.h(2) : 0.0);
                  return Positioned(
                    left: 0,
                    right: 0,
                    top: musicTop,
                    height: musicLaneH,
                    child: _musicTimelineLane(
                      rs: rs,
                      width: totalW,
                      height: musicLaneH,
                      pps: pps,
                      leftPad: leftPad,
                    ),
                  );
                },
              ),
            if (stickerRows > 0)
              Positioned(
                left: 0,
                right: 0,
                top:
                    rulerH +
                    gapH +
                    thumbH +
                    rs.h(4) +
                    (hasEffect ? effectLaneH + rs.h(2) : 0) +
                    (hasMusic ? musicLaneH + rs.h(2) : 0),
                height: visibleStickerH,
                child: SingleChildScrollView(
                  scrollDirection: Axis.vertical,
                  hitTestBehavior: HitTestBehavior.deferToChild,
                  child: SizedBox(
                    height: stickerTotalH,
                    child: ListenableBuilder(
                      listenable: _stripController,
                      builder: (context, _) => _buildStickerTimelineLanes(
                        pps: pps,
                        leftPad: leftPad,
                        laneHeights: stickerLaneHeights,
                        laneTops: stickerLaneTops,
                        laneIndices: stickerLanes,
                      ),
                    ),
                  ),
                ),
              ),
            // Selection chrome sits outside ListView (slideshow pattern) so
            // scroll is applied once via leftPad + startPx - scroll.
            if (_selectedClipIndex != null)
              ListenableBuilder(
                listenable: _stripController,
                builder: (context, _) {
                  final sel = _selectedClipIndex!;
                  if (sel < 0 || sel >= _clips.length) {
                    return const SizedBox.shrink();
                  }
                  var startPx = 0.0;
                  for (var i = 0; i < sel; i++) {
                    startPx += _visibleDuration(i) * pps;
                  }
                  final clipW = _visibleDuration(sel) * pps;
                  final scroll = _stripController.positions.length == 1
                      ? _stripController.offset
                      : 0.0;
                  final left = leftPad + startPx - scroll - handleW;
                  return Positioned(
                    left: left,
                    top: rulerH + gapH,
                    width: clipW + handleW * 2,
                    height: thumbH,
                    child: _SelectedVideoClip(
                      height: thumbH,
                      durationSec: _visibleDuration(sel),
                      pixelsPerSecond: pps,
                      thumbBuilder: (w, h) => _clipThumbContent(sel, w, h, pps),
                      // Trim handles: pan strip with finger, don't scrub-seek.
                      onScrollTimeline: (dx) {
                        if (_stripController.positions.length != 1) return;
                        final next = (_stripController.offset - dx).clamp(
                          0.0,
                          _stripController.position.maxScrollExtent,
                        );
                        _syncingStrip = true;
                        _stripController.jumpTo(next);
                        _syncingStrip = false;
                      },
                      // Body drag: CapCut scrub — move timeline + seek playhead.
                      onPanScrub: (dx) {
                        if (_stripController.positions.length != 1) return;
                        final next = (_stripController.offset - dx).clamp(
                          0.0,
                          _stripController.position.maxScrollExtent,
                        );
                        _syncingStrip = true;
                        _stripController.jumpTo(next);
                        _syncingStrip = false;
                        _scheduleTimelineScrub(next);
                      },
                      onDragStart: () {
                        setState(() => _trimDragging = true);
                      },
                      onLiveTrim: (inn, out) {
                        setState(() {
                          _liveTrimIn = inn;
                          _liveTrimOut = out;
                        });
                      },
                      onDragEnd: () {
                        setState(() {
                          _trimDragging = false;
                          _liveTrimIn = null;
                          _liveTrimOut = null;
                        });
                      },
                      onCommitTrim: (inn, out) {
                        _ensureTrimSlots();
                        setState(() {
                          _clipTrimIn[sel] = inn;
                          _clipTrimOut[sel] = out;
                        });
                        unawaited(
                          _controller?.seekTo(
                            Duration(milliseconds: (inn * 1000).round()),
                          ),
                        );
                      },
                      sourceIn: _trimIn(sel),
                      sourceOut: _trimOut(sel),
                      sourceDuration: _sourceDuration(sel),
                    ),
                  );
                },
              ),
            if (_selectedClipIndex == null)
              Positioned(
                left: _stripPadLeft,
                top: rulerH + gapH,
                height: thumbH,
                child: GestureDetector(
                  onTap: _addMoreClips,
                  child: Container(
                    width: _plusW,
                    height: thumbH,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: AppColors.primaryGradient,
                      borderRadius: BorderRadius.circular(4),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x22000000),
                          blurRadius: 6,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                    child: const Icon(Icons.add, color: Colors.white, size: 28),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildStickerTimelineLanes({
    required double pps,
    required double leftPad,
    required List<double> laneHeights,
    required List<double> laneTops,
    required List<int> laneIndices,
  }) {
    final scroll = _stripController.positions.length == 1
        ? _stripController.offset
        : 0.0;
    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        for (var i = 0; i < _placedStickers.length; i++)
          Builder(
            builder: (context) {
              final sticker = _placedStickers[i];
              final (start, end) = _stickerRange(sticker);
              return _stickerTimelineBar(
                sticker,
                index: i,
                left: leftPad + start * pps - scroll,
                top: laneTops[laneIndices[i]],
                width: (end - start) * pps,
                height: laneHeights[laneIndices[i]],
                pps: pps,
              );
            },
          ),
      ],
    );
  }

  Widget _stickerTimelineBar(
    _PlacedVideoSticker sticker, {
    required int index,
    required double left,
    required double top,
    required double width,
    required double height,
    required double pps,
  }) {
    final selected = _selectedStickerId == sticker.id;
    final minDuration = math.min(0.5, _totalDurationSec);
    void select() => _selectSticker(sticker.id);
    void dragStart() => setState(() {
      _selectedStickerId = sticker.id;
      _stickerTrimDragging = true;
    });
    void dragEnd() => setState(() => _stickerTrimDragging = false);
    void changeStart(double dx) => setState(() {
      final (start, end) = _stickerRange(sticker);
      sticker.startSec = (start + dx / pps)
          .clamp(0.0, end - minDuration)
          .toDouble();
      sticker.endSec = end;
    });
    void changeEnd(double dx) => setState(() {
      final (start, end) = _stickerRange(sticker);
      sticker.startSec = start;
      sticker.endSec = (end + dx / pps)
          .clamp(start + minDuration, _totalDurationSec)
          .toDouble();
    });
    void move(double dx) => setState(() {
      final (currentStart, end) = _stickerRange(sticker);
      final duration = end - currentStart;
      final start = (currentStart + dx / pps)
          .clamp(0.0, _totalDurationSec - duration)
          .toDouble();
      sticker.startSec = start;
      sticker.endSec = start + duration;
    });
    if (!selected) {
      return Positioned(
        key: ValueKey('sticker-bar-${sticker.id}'),
        left: left,
        top: top,
        width: math.max(20, width),
        height: height,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: select,
          child: Center(
            child: Container(
              key: ValueKey('sticker-line-${sticker.id}'),
              height: 5,
              decoration: BoxDecoration(
                color: const Color(0xFFFFC900),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ),
      );
    }
    return Positioned(
      key: ValueKey('sticker-bar-${sticker.id}'),
      left: left,
      top: top + 2,
      width: math.max(36, width),
      height: height - 4,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFFFFC900),
          border: Border.all(
            color: selected ? Colors.white : const Color(0xFFE7AF00),
            width: selected ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(4),
          boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 3)],
        ),
        child: Row(
          children: [
            _stickerTrimHandle(
              key: ValueKey('sticker-start-${sticker.id}'),
              icon: Icons.chevron_left,
              onStart: dragStart,
              onUpdate: changeStart,
              onEnd: dragEnd,
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: select,
                onHorizontalDragStart: (_) => dragStart(),
                onHorizontalDragUpdate: (details) => move(details.delta.dx),
                onHorizontalDragEnd: (_) => dragEnd(),
                onHorizontalDragCancel: dragEnd,
                child: width < 60
                    ? const SizedBox.shrink()
                    : Row(
                        children: [
                          SizedBox.square(
                            dimension: height - 10,
                            child: Image(
                              image: sticker.image,
                              fit: BoxFit.contain,
                            ),
                          ),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              'Sticker ${index + 1}',
                              overflow: TextOverflow.clip,
                              softWrap: false,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.black87,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
            _stickerTrimHandle(
              key: ValueKey('sticker-end-${sticker.id}'),
              icon: Icons.chevron_right,
              onStart: dragStart,
              onUpdate: changeEnd,
              onEnd: dragEnd,
            ),
          ],
        ),
      ),
    );
  }

  Widget _stickerTrimHandle({
    required Key key,
    required IconData icon,
    required VoidCallback onStart,
    required ValueChanged<double> onUpdate,
    required VoidCallback onEnd,
  }) => GestureDetector(
    key: key,
    behavior: HitTestBehavior.opaque,
    onHorizontalDragStart: (_) => onStart(),
    onHorizontalDragUpdate: (details) => onUpdate(details.delta.dx),
    onHorizontalDragEnd: (_) => onEnd(),
    onHorizontalDragCancel: onEnd,
    child: Container(
      width: 16,
      color: Colors.white,
      child: Icon(icon, size: 13, color: Colors.black87),
    ),
  );

  _PlacedVideoSticker? get _selectedSticker => _placedStickers
      .where((sticker) => sticker.id == _selectedStickerId)
      .firstOrNull;

  void _selectSticker(String id) {
    unawaited(_pausePreview());
    setState(() {
      _selectedStickerId = _selectedStickerId == id ? null : id;
      if (_selectedStickerId != null) {
        _selectedClipIndex = null;
        _musicToolsOpen = false;
        _musicTrackSelected = false;
        _effectsToolsOpen = false;
        _effectsTrackSelected = false;
        _bgToolsOpen = false;
        _tool = null;
      }
    });
  }

  bool get _canSplitSelectedSticker {
    final sticker = _selectedSticker;
    if (sticker == null) return false;
    final (start, end) = _stickerRange(sticker);
    final at = _scrubPositionSec ?? _globalPositionSec;
    return at >= start + 0.5 && at <= end - 0.5;
  }

  void _splitSelectedSticker() {
    final sticker = _selectedSticker;
    if (sticker == null || !_canSplitSelectedSticker) return;
    final at = _scrubPositionSec ?? _globalPositionSec;
    final (start, end) = _stickerRange(sticker);
    final newRight = _PlacedVideoSticker(
      id: 'sticker_${DateTime.now().microsecondsSinceEpoch}',
      image: sticker.image,
      nx: sticker.nx,
      ny: sticker.ny,
      scale: sticker.scale,
      startSec: at,
      endSec: end,
      mirrored: sticker.mirrored,
      quarterTurns: sticker.quarterTurns,
    );
    setState(() {
      sticker.startSec = start;
      sticker.endSec = at;
      _placedStickers.insert(_placedStickers.indexOf(sticker) + 1, newRight);
      _selectedStickerId = newRight.id;
    });
  }

  void _selectEffectTrack() {
    setState(() {
      _effectsToolsOpen = true;
      _effectsTrackSelected = true;
      _musicToolsOpen = false;
      _musicTrackSelected = false;
      _musicVolumeOpen = false;
      _musicEditOpen = false;
      _tool = null;
      _selectedClipIndex = null;
      _selectedStickerId = null;
    });
  }

  void _commitEffectTimelineRange(double start, double end) {
    final total = _totalDurationSec;
    final (s, e) = clampTimelineRange(start: start, end: end, duration: total);
    setState(() {
      _effectStartSec = s;
      _effectEndSec = (e - total).abs() < 0.05 ? null : e;
    });
  }

  /// CapCut purple effect bar — select + trim/move like slideshow.
  Widget _effectTimelineLane({
    required AppResponsive rs,
    required double width,
    required double height,
    required double pps,
    required double leftPad,
  }) {
    final effect = _overlayEffect;
    if (effect == null) return const SizedBox.shrink();
    return _VideoEffectTimelineLane(
      effect: effect,
      videoDur: _totalDurationSec,
      startSec: _effectStartSec,
      endSec: _effectEndSec,
      width: width,
      height: height,
      leftPad: leftPad,
      stripController: _stripController,
      pixelsPerSecond: pps,
      selected: _effectsTrackSelected || _effectsToolsOpen,
      labelSize: rs.sp(11),
      onSelect: _selectEffectTrack,
      onCommitRange: _commitEffectTimelineRange,
      onScrollTimeline: _scrollStripByDx,
      onDragStart: () => setState(() => _effectTrimDragging = true),
      onDragEnd: () => setState(() => _effectTrimDragging = false),
    );
  }

  void _selectMusicTrack([MusicTrack? track]) {
    setState(() {
      final deselect =
          track != null && identical(track, _music) && _musicTrackSelected;
      if (!deselect &&
          track != null &&
          _music != null &&
          !identical(track, _music)) {
        if (_otherMusicTracks.remove(track)) {
          _otherMusicTracks.add(_music!);
          _music = track;
        }
      }
      _musicToolsOpen = true;
      _musicTrackSelected = !deselect;
      _musicVolumeOpen = false;
      _musicEditOpen = false;
      _effectsToolsOpen = false;
      _effectsTrackSelected = false;
      _tool = null;
      _selectedClipIndex = null;
      _selectedStickerId = null;
    });
  }

  /// CapCut purple music bar — trim/move handles like slideshow.
  Widget _musicTimelineLane({
    required AppResponsive rs,
    required double width,
    required double height,
    required double pps,
    required double leftPad,
  }) {
    final music = _music;
    if (music == null) return const SizedBox.shrink();
    Widget lane(
      MusicTrack track, {
      required bool selected,
      required bool showBackground,
    }) => _VideoMusicTimelineLane(
      key: ValueKey(track),
      music: track,
      videoDur: _totalDurationSec,
      width: width,
      height: height,
      leftPad: leftPad,
      stripController: _stripController,
      pixelsPerSecond: pps,
      selected: selected,
      showBackground: showBackground,
      labelSize: rs.sp(11),
      onSelect: () => _selectMusicTrack(track),
      onCommitRange: (start, end) {
        if (!identical(track, _music)) _selectMusicTrack(track);
        _commitMusicTimelineRange(start, end);
      },
      onCommitMove: (start) => _commitMusicTimelineMove(track, start),
      onScrollTimeline: _scrollStripByDx,
      onDragStart: () => setState(() => _musicTrimDragging = true),
      onDragEnd: () => setState(() => _musicTrimDragging = false),
    );
    return Stack(
      children: [
        for (var i = 0; i < _otherMusicTracks.length; i++)
          lane(_otherMusicTracks[i], selected: false, showBackground: i == 0),
        lane(
          music,
          selected: _musicTrackSelected,
          showBackground: _otherMusicTracks.isEmpty,
        ),
      ],
    );
  }

  /// Music tools: Back · Add · Replace · Split · Edit · Volume.
  Widget _buildMusicEditorToolbar(AppResponsive rs) {
    final active = _musicTrackSelected;
    final actions =
        <({String id, String label, String? asset, IconData? icon})>[
          (id: 'add', label: 'Add', asset: 'add_music.png', icon: null),
          (id: 'replace', label: 'Replace', asset: 'replace.png', icon: null),
          (
            id: 'split',
            label: 'Split',
            asset: null,
            icon: Icons.content_cut_rounded,
          ),
          (id: 'edit', label: 'Edit', asset: 'edit.png', icon: null),
          (id: 'volume', label: 'Volume', asset: 'volume.png', icon: null),
          (id: 'delete', label: 'Delete', asset: 'delete.png', icon: null),
        ];
    return Container(
      height: rs.h(72),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 54, right: 6),
              children: [
                for (var i = 0; i < actions.length; i++) ...[
                  if (i == 1)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: VerticalDivider(
                        width: 12,
                        thickness: 1,
                        color: AppColors.border.withValues(
                          alpha: active ? 1 : 0.5,
                        ),
                      ),
                    ),
                  Builder(
                    builder: (_) {
                      final action = actions[i];
                      final enabled =
                          action.id == 'add' || (active && _music != null);
                      final color = enabled
                          ? AppColors.textDark
                          : AppColors.textMuted;
                      return SizedBox(
                        width: 72,
                        child: InkWell(
                          onTap: enabled
                              ? () => _handleMusicToolTap(action.id)
                              : null,
                          borderRadius: BorderRadius.circular(8),
                          child: Opacity(
                            opacity: enabled ? 1 : 0.45,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (action.asset != null)
                                  Image.asset(
                                    'assets/images/editor/music_tools/${action.asset}',
                                    width: 28,
                                    height: 28,
                                    color: color,
                                    colorBlendMode: BlendMode.srcIn,
                                  )
                                else
                                  Icon(action.icon, size: 26, color: color),
                                const SizedBox(height: 4),
                                AppText(
                                  action.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 10, color: color),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
          Positioned(
            left: 10,
            top: 10,
            bottom: 10,
            child: Material(
              color: Colors.white,
              elevation: 3,
              shadowColor: Colors.black26,
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 38,
                child: IconButton(
                  tooltip: tr('Back to editor tools'),
                  onPressed: _closeMusicTools,
                  icon: const Icon(
                    Icons.chevron_left_rounded,
                    color: AppColors.textDark,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Dual volume fills the timeline area; music tools navbar stays below.
  Widget _buildMusicVolumeSheet(AppResponsive rs) {
    final clipVol = (_volumeFor(_activeIndex) * 100).round().clamp(0, 100);
    final musicVol = (_music?.volume ?? 100).clamp(0, 100);
    Widget row({
      required String label,
      required IconData icon,
      required int value,
      required ValueChanged<double> onChanged,
    }) {
      return Row(
        children: [
          SizedBox(
            width: rs.w(72),
            child: Row(
              children: [
                Icon(icon, size: 18, color: AppColors.textMuted),
                SizedBox(width: rs.w(4)),
                Expanded(
                  child: AppText(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: rs.sp(12),
                      fontWeight: FontWeight.w600,
                      color: AppColors.textDark,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              ),
              child: Slider(
                value: value.toDouble(),
                min: 0,
                max: 100,
                divisions: 20,
                activeColor: AppColors.primary,
                onChanged: onChanged,
              ),
            ),
          ),
          SizedBox(
            width: 36,
            child: AppText(
              '$value',
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: AppColors.textDark,
              ),
            ),
          ),
        ],
      );
    }

    return ColoredBox(
      color: Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 44,
            child: Row(
              children: [
                IconButton(
                  onPressed: () => setState(() => _musicVolumeOpen = false),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                const Expanded(child: Center(child: SheetTitle('Volume'))),
                IconButton(
                  onPressed: () => setState(() => _musicVolumeOpen = false),
                  icon: const Icon(Icons.check, color: AppColors.primary),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(rs.w(12), 0, rs.w(12), rs.h(8)),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  row(
                    label: 'Original',
                    icon: Icons.videocam_outlined,
                    value: clipVol,
                    onChanged: (v) {
                      final next = (v / 100.0).clamp(0.0, 1.0);
                      _ensureTrimSlots();
                      setState(() => _clipVolumes[_activeIndex] = next);
                      unawaited(_controller?.setVolume(next));
                    },
                  ),
                  SizedBox(height: rs.h(8)),
                  row(
                    label: 'Music',
                    icon: Icons.music_note_outlined,
                    value: musicVol,
                    onChanged: (v) {
                      if (_music == null) return;
                      final next = v.round().clamp(0, 100);
                      setState(() {
                        _music = _music!.copyWith(volume: next);
                      });
                      unawaited(
                        _bgmPlayer.setVolume((next / 100.0).clamp(0.0, 1.0)),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Slideshow CapCut effects tools: Back · Add · Delete · Clip start/end.
  Widget _buildEffectsEditorToolbar(AppResponsive rs) {
    final active = _effectsTrackSelected;
    final videoEnd = _totalDurationSec;
    final effectEnd = _effectEndSec ?? videoEnd;
    final canClipStart = active && _effectStartSec > 0.001;
    final canClipEnd = active && effectEnd < videoEnd - 0.001;
    final actions = <({String id, String label, IconData icon})>[
      (id: 'add', label: 'Add', icon: Icons.auto_awesome),
      (id: 'delete', label: 'Delete', icon: Icons.delete_outline_rounded),
      (
        id: 'clip_start',
        label: 'Clip start',
        icon: Icons.keyboard_double_arrow_left_rounded,
      ),
      (
        id: 'clip_end',
        label: 'Clip end',
        icon: Icons.keyboard_double_arrow_right_rounded,
      ),
    ];
    return Container(
      height: rs.h(72),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 54, right: 6),
              children: [
                for (var i = 0; i < actions.length; i++) ...[
                  if (i == 1)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: VerticalDivider(
                        width: 12,
                        thickness: 1,
                        color: AppColors.border.withValues(
                          alpha: active ? 1 : 0.5,
                        ),
                      ),
                    ),
                  Builder(
                    builder: (context) {
                      final id = actions[i].id;
                      final enabled = switch (id) {
                        'add' => true,
                        'clip_start' => canClipStart,
                        'clip_end' => canClipEnd,
                        _ => active,
                      };
                      final color = enabled
                          ? AppColors.textDark
                          : AppColors.textMuted;
                      return SizedBox(
                        width: 76,
                        child: InkWell(
                          onTap: enabled
                              ? () => _handleEffectsToolTap(id)
                              : null,
                          borderRadius: BorderRadius.circular(8),
                          child: Opacity(
                            opacity: enabled ? 1 : 0.45,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(actions[i].icon, size: 26, color: color),
                                const SizedBox(height: 4),
                                AppText(
                                  actions[i].label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 10, color: color),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
          Positioned(
            left: 10,
            top: 10,
            bottom: 10,
            child: Material(
              color: Colors.white,
              elevation: 3,
              shadowColor: Colors.black26,
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 38,
                child: IconButton(
                  tooltip: tr('Back to editor tools'),
                  onPressed: _closeEffectsTools,
                  icon: const Icon(
                    Icons.chevron_left_rounded,
                    color: AppColors.textDark,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _clipThumbContent(int index, double width, double height, double pps) {
    final path = _clips[index];
    final frames = _filmstripFrames[path] ?? const <String>[];
    // Slot every ~0.5 timeline-sec so speed-scaled / short FX windows show
    // distinct frames (not two identical cells under the playhead).
    final visibleSec = math.max(0.1, width / pps);
    final slots = math.min(180, math.max(1, (visibleSec * 2).ceil()));
    final inn = _trimIn(index);
    final speed = _speedFor(index);
    final span = _sourceSpan(index);
    final reveal = _revealFor(index);
    final outReveal = _outRevealFor(index);
    // CapCut: white In block at start, Out block at end (timeline seconds).
    final animDur = reveal == null ? 0.0 : _revealDurationFor(index);
    final markerW = reveal == null
        ? 0.0
        : (animDur * pps).clamp(10.0, math.max(10.0, width)).toDouble();
    final outDur = outReveal == null ? 0.0 : _outRevealDurationFor(index);
    final outMarkerW = outReveal == null
        ? 0.0
        : (outDur * pps).clamp(10.0, math.max(10.0, width)).toDouble();
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Row(
              // Give BoxFit.cover the full height of each thumbnail cell.
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var s = 0; s < slots; s++)
                  Expanded(
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        border: Border(
                          right: BorderSide(color: Colors.white70, width: 1),
                        ),
                        color: Color(0xFF1C1C1E),
                      ),
                      child: Builder(
                        builder: (_) {
                          if (frames.isEmpty) {
                            return const Center(
                              child: Icon(
                                Icons.videocam_rounded,
                                color: Colors.white38,
                                size: 18,
                              ),
                            );
                          }
                          // Evenly sample timeline → source (speed) → strip frame.
                          final t = slots <= 1
                              ? 0.0
                              : (s + 0.5) / slots * visibleSec;
                          final srcTime = (inn + t * speed).clamp(
                            inn,
                            inn + span,
                          );
                          final fi = (srcTime * _filmstripFps).floor().clamp(
                            0,
                            frames.length - 1,
                          );
                          return Image.file(
                            File(frames[fi]),
                            fit: BoxFit.cover,
                            filterQuality: FilterQuality.low,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) =>
                                const ColoredBox(color: Color(0xFF1C1C1E)),
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
            // CapCut In-marker: white rounded block + duration (e.g. 1.0s).
            if (markerW > 0)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: markerW,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.88),
                    borderRadius: const BorderRadius.horizontal(
                      right: Radius.circular(6),
                    ),
                  ),
                  padding: const EdgeInsets.only(left: 4, top: 3, right: 4),
                  alignment: Alignment.topLeft,
                  child: AppText(
                    '{0}s',
                    arguments: [animDur.toStringAsFixed(1)],
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    style: const TextStyle(
                      color: Color(0xFF111111),
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
            // CapCut Out-marker at clip end.
            if (outMarkerW > 0)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: outMarkerW,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.88),
                    borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(6),
                    ),
                  ),
                  padding: const EdgeInsets.only(left: 4, top: 3, right: 4),
                  alignment: Alignment.topRight,
                  child: AppText(
                    '{0}s',
                    arguments: [outDur.toStringAsFixed(1)],
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    style: const TextStyle(
                      color: Color(0xFF111111),
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _clipFilmstripTile({
    required int index,
    required double width,
    required double height,
    required double pps,
  }) {
    // Deselected by default — no cyan/blur border. Selection chrome is overlay.
    // Key on speed/width so strip remounts after Speed ✓ (no stale cells).
    final speedKey = _speedFor(index).toStringAsFixed(3);
    return DragTarget<int>(
      onWillAcceptWithDetails: (details) =>
          details.data != index && !_loadingClip,
      onAcceptWithDetails: (details) =>
          unawaited(_reorderClip(details.data, index)),
      builder: (context, candidates, rejected) => DecoratedBox(
        decoration: candidates.isEmpty
            ? const BoxDecoration()
            : BoxDecoration(
                border: Border.all(color: AppColors.primary, width: 2),
                borderRadius: BorderRadius.circular(4),
              ),
        child: LongPressDraggable<int>(
          data: index,
          maxSimultaneousDrags: _clips.length > 1 ? 1 : 0,
          delay: const Duration(milliseconds: 250),
          onDragStarted: _startReorderAutoScroll,
          onDragUpdate: (details) {
            _reorderDragGlobalX = details.globalPosition.dx;
          },
          onDragEnd: (_) => _stopReorderAutoScroll(),
          feedback: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: width,
              height: height,
              child: _clipThumbContent(index, width, height, pps),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: .35,
            child: _tileBody(index, speedKey, width, height, pps),
          ),
          child: GestureDetector(
            onTap: () => _selectClip(index),
            child: _tileBody(index, speedKey, width, height, pps),
          ),
        ),
      ),
    );
  }

  Widget _tileBody(
    int index,
    String speedKey,
    double width,
    double height,
    double pps,
  ) => SizedBox(
    key: ValueKey('strip_${index}_${speedKey}_${width.toStringAsFixed(1)}'),
    width: width,
    height: height,
    child: _clipThumbContent(index, width, height, pps),
  );

  /// CapCut Animation page: In/Out + FX thumbs + duration slider.
  Widget _buildClipAnimationSheet(AppResponsive rs) {
    final sel = _selectedClipIndex;
    final isOut = _animPhase == _VideoAnimPhase.outAnimation;
    final selectedId = sel == null
        ? null
        : (isOut
              ? (sel < _clipOutRevealIds.length ? _clipOutRevealIds[sel] : null)
              : (sel < _clipRevealIds.length ? _clipRevealIds[sel] : null));
    final options = isOut ? FxCatalogApi.outCatalog : FxCatalogApi.inCatalog;
    // Fills green area (filmstrip + clip tools). Playback bar stays fixed above.
    final sheetH = (_timelinePanelH - _timelineHeaderH) + rs.h(72);
    return SectionSheet(
      title: 'Animation',
      height: sheetH,
      compactHeader: true,
      showTopDivider: false,
      onClose: () {
        _clearAnimPreviewState(stopOverlay: true);
        setState(() {
          _animSheetOpen = false;
          _revealDurDrag = null;
        });
      },
      onConfirm: () {
        // CapCut: check → close sheet & park at start so full preview plays from beginning.
        unawaited(_confirmAnimSheetAndSeekStart());
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
            child: Row(
              children: [
                for (final phase in _VideoAnimPhase.values)
                  InkWell(
                    onTap: () {
                      if (_animPhase == phase) return;
                      _clearAnimPreviewState(stopOverlay: true);
                      setState(() {
                        _animPhase = phase;
                        _revealDurDrag = null;
                      });
                      // In / Out catalogs are separate Firestore collections.
                      final isOut = phase == _VideoAnimPhase.outAnimation;
                      unawaited(
                        (isOut
                                ? FxCatalogApi.refreshOut()
                                : FxCatalogApi.refreshIn())
                            .then((_) {
                              if (mounted) setState(() {});
                            }),
                      );
                      // Re-prepare existing selection on the new tab (if any).
                      final sel = _selectedClipIndex;
                      if (sel == null) return;
                      final id = isOut
                          ? (sel < _clipOutRevealIds.length
                                ? _clipOutRevealIds[sel]
                                : null)
                          : (sel < _clipRevealIds.length
                                ? _clipRevealIds[sel]
                                : null);
                      final anim = FxCatalogApi.byId(id);
                      if (anim != null) {
                        unawaited(_selectRevealAnim(anim, isOut: isOut));
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Column(
                        children: [
                          AppText(
                            switch (phase) {
                              _VideoAnimPhase.inAnimation => 'In',
                              _VideoAnimPhase.outAnimation => 'Out',
                            },
                            style: TextStyle(
                              fontSize: 13,
                              color: _animPhase == phase
                                  ? AppColors.textDark
                                  : AppColors.textMuted,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Container(
                            width: 18,
                            height: 2,
                            color: _animPhase == phase
                                ? AppColors.textDark
                                : Colors.transparent,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: GridView.builder(
              scrollDirection: Axis.vertical,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisExtent:
                    56 + MediaQuery.textScalerOf(context).scale(11) + 9,
                crossAxisSpacing: 9,
                mainAxisSpacing: 8,
              ),
              itemCount: options.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  final isSelected = selectedId == null;
                  return _AnimationOptionCard(
                    selected: isSelected,
                    label: 'None',
                    onTap: () {
                      if (sel == null) return;
                      _ensureTrimSlots();
                      _clearAnimPreviewState(stopOverlay: true);
                      setState(() {
                        if (isOut) {
                          _clipOutRevealIds[sel] = null;
                          _clipOutRevealDurSec[sel] = null;
                        } else {
                          _clipRevealIds[sel] = null;
                          _clipRevealDurSec[sel] = null;
                        }
                      });
                    },
                    thumb: const Center(
                      child: Icon(Icons.block, color: Colors.white54, size: 28),
                    ),
                  );
                }
                final anim = options[i - 1];
                final isSelected = selectedId == anim.id;
                return _AnimationOptionCard(
                  selected: isSelected,
                  label: anim.name,
                  onTap: () {
                    if (sel == null) return;
                    _ensureTrimSlots();
                    setState(() {
                      if (isOut) {
                        _clipOutRevealIds[sel] = anim.id;
                        _clipOutRevealDurSec[sel] = anim.durationSec;
                      } else {
                        _clipRevealIds[sel] = anim.id;
                        _clipRevealDurSec[sel] = anim.durationSec;
                      }
                    });
                    Future<void> run() async {
                      if (_activeIndex != sel) await _loadClip(sel);
                      if (!mounted) return;
                      await _selectRevealAnim(anim, isOut: isOut);
                    }

                    unawaited(run());
                  },
                  thumb: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (anim.id == VideoRevealAnim.diamondOutId)
                        const Center(
                          child: Icon(
                            Icons.diamond_outlined,
                            color: Colors.white,
                          ),
                        )
                      else
                        MediaThumb(
                          path: anim.thumbPath.isNotEmpty
                              ? anim.thumbPath
                              : (anim.remoteThumbUrl ?? ''),
                        ),
                      if (anim.isRemote)
                        const Positioned(
                          right: 4,
                          bottom: 4,
                          child: Icon(
                            Icons.cloud_download_outlined,
                            size: 14,
                            color: Colors.white70,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildClipToolsNavbar(AppResponsive rs) {
    // Prefer editor assets. Speed: temporary Icon until photo_tools/speed.png.
    const actions = <(_ClipEditTool, String, IconData?, String?)>[
      (_ClipEditTool.split, 'Split', Icons.content_cut_rounded, null),
      (
        _ClipEditTool.volume,
        'Volume',
        null,
        'assets/images/editor/music_tools/volume.png',
      ),
      (
        _ClipEditTool.animation,
        'Animation',
        null,
        'assets/images/editor/photo_tools/animation.png',
      ),
      (
        _ClipEditTool.delete,
        'Delete',
        null,
        'assets/images/editor/photo_tools/delete.png',
      ),
      // TODO: replace Icon when asset provided → photo_tools/speed.png
      (_ClipEditTool.speed, 'Speed', Icons.speed_rounded, null),
      (
        _ClipEditTool.crop,
        'Crop',
        null,
        'assets/images/editor/photo_tools/crop.png',
      ),
      (
        _ClipEditTool.replace,
        'Replace',
        null,
        'assets/images/editor/photo_tools/replace.png',
      ),
    ];

    // Match slideshow `_photoEditorToolbar` icon size / spacing / chrome.
    return Container(
      height: rs.h(72),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 54, right: 6),
              children: [
                for (final a in actions)
                  SizedBox(
                    width: 72,
                    child: InkWell(
                      onTap: () => _handleClipTool(a.$1),
                      borderRadius: BorderRadius.circular(8),
                      child: Builder(
                        builder: (context) {
                          final asset = a.$4;
                          final isAnim =
                              asset != null && asset.endsWith('animation.png');
                          return Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(height: isAnim ? 4 : 0),
                              if (asset != null)
                                Image.asset(
                                  asset,
                                  width: 28,
                                  height: isAnim ? 23 : 28,
                                  color: AppColors.iconNormal,
                                  colorBlendMode: BlendMode.srcIn,
                                )
                              else
                                Icon(
                                  a.$3,
                                  size: 26,
                                  color: AppColors.iconNormal,
                                ),
                              SizedBox(height: isAnim ? 6 : 4),
                              AppText(
                                a.$2,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            left: 10,
            top: 10,
            bottom: 10,
            child: Material(
              color: AppColors.surfaceAlt,
              elevation: 3,
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 38,
                child: IconButton(
                  tooltip: tr('Back to editor tools'),
                  onPressed: _clearClipSelection,
                  icon: const Icon(Icons.arrow_back_ios_new_rounded),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Adjust original clip audio. Close = discard, check = apply (screenshot).
  Future<void> _openClipVolumeSheet(int index) async {
    _ensureTrimSlots();
    final committed = _volumeFor(index);
    var draft = committed;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModal) {
            void preview(double v) {
              draft = v.clamp(0.0, 1.0);
              setModal(() {});
              if (_activeIndex == index) {
                unawaited(_controller?.setVolume(draft));
              }
            }

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          icon: const Icon(
                            Icons.close,
                            color: AppColors.textDark,
                          ),
                        ),
                        const Expanded(
                          child: AppText(
                            'Volume',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textDark,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          icon: const Icon(
                            Icons.check,
                            color: AppColors.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.volume_up_outlined,
                            color: AppColors.textMuted,
                          ),
                          Expanded(
                            child: Slider(
                              value: draft * 100,
                              min: 0,
                              max: 100,
                              divisions: 100,
                              activeColor: AppColors.primary,
                              onChanged: (v) => preview(v / 100),
                            ),
                          ),
                          SizedBox(
                            width: 36,
                            child: AppText(
                              '${(draft * 100).round()}',
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                color: AppColors.textDark,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (!mounted) return;
    if (confirmed == true) {
      setState(() => _clipVolumes[index] = draft);
      if (_activeIndex == index) {
        unawaited(_controller?.setVolume(draft));
      }
    } else {
      // Close / dismiss → restore committed original-clip volume.
      if (_activeIndex == index) {
        unawaited(_controller?.setVolume(committed));
      }
    }
  }

  String _fmtSpeedDuration(double sec) {
    if (sec < 60) return '${sec.toStringAsFixed(1)}s';
    final total = sec.round().clamp(0, 999999);
    final m = total ~/ 60;
    final s = total % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  /// CapCut Resize page — full-screen crop / rotate / aspect for one clip.
  Future<void> _openClipResize(int index) async {
    if (index < 0 || index >= _clips.length) return;
    _ensureTrimSlots();
    await _pausePreview();
    await _queuePreviewLoad(_discardStandbyPreview);
    if (!mounted) return;
    final result = await Navigator.of(context).push<VideoClipCrop>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => VideoResizeScreen(
          videoPath: _clips[index],
          initial: _cropFor(index),
        ),
      ),
    );
    if (!mounted) return;
    unawaited(_queuePreviewLoad(_warmAdjacentPreview));
    if (result == null) return;
    setState(() {
      _clipCrops[index] = result.isIdentity ? null : result;
    });
  }

  void _openClipSpeedSheet(int index) {
    _ensureTrimSlots();
    _clearAnimPreviewState(stopOverlay: true);
    // Use committed list value (not draft) when opening.
    final maxS = _ClipSpeedLimits.selectMax(_sourceSpan(index));
    final committed = (index >= 0 && index < _clipSpeeds.length)
        ? _clipSpeeds[index].clamp(_ClipSpeedLimits.minSpeed, maxS)
        : 1.0;
    final pitch = index < _clipChangePitch.length
        ? _clipChangePitch[index]
        : false;
    setState(() {
      _speedSheetOpen = true;
      _animSheetOpen = false;
      _tool = null;
      _speedCommittedOnOpen = committed;
      _pitchCommittedOnOpen = pitch;
      _speedDraft = committed;
      _pitchDraft = pitch;
      _speedPreviewLoading = false;
      _speedPreviewReady = true;
    });
  }

  /// Timeline global sec for a source position at a given clip speed.
  double _globalForSourceAtSpeed(double sourcePosSec, double speed) {
    var before = 0.0;
    for (var i = 0; i < _activeIndex && i < _clips.length; i++) {
      before += _visibleDuration(i);
    }
    final inn = _trimIn(_activeIndex);
    final local = (sourcePosSec - inn).clamp(0.0, _sourceSpan(_activeIndex));
    return before + local / speed.clamp(_ClipSpeedLimits.minSpeed, 100.0);
  }

  /// Loading → set rate → remap playhead → rebuild strip → ready (play enabled).
  Future<void> _prepareSpeedPreview(
    double speed, {
    double? previousSpeed,
  }) async {
    final gen = ++_speedPrepareGen;
    final maxS = _ClipSpeedLimits.selectMax(_sourceSpan(_activeIndex));
    final next = speed.clamp(_ClipSpeedLimits.minSpeed, maxS);
    final c = _controller;
    final sourcePosSec =
        (c?.value.position.inMilliseconds ?? _position.inMilliseconds) / 1000.0;
    final fromSpeed = (previousSpeed ?? _speedDraft).clamp(
      _ClipSpeedLimits.minSpeed,
      maxS,
    );
    final keepGlobal = _globalForSourceAtSpeed(sourcePosSec, fromSpeed);

    if (mounted) {
      setState(() {
        _speedDraft = next;
        _speedPreviewLoading = true;
        _speedPreviewReady = false;
        _playing = false;
      });
    }
    if (c == null || !_ready) {
      if (mounted && gen == _speedPrepareGen) {
        setState(() {
          _speedPreviewLoading = false;
          _speedPreviewReady = true;
        });
      }
      return;
    }
    try {
      if (c.value.isPlaying) await c.pause();
      final rate = _previewPlaybackRate(next);
      try {
        await c.setPlaybackSpeed(rate);
      } catch (_) {
        // Some devices reject very high rates — fall back so preview still works.
        await c.setPlaybackSpeed(rate.clamp(0.1, 8.0));
      }
      // Keep playhead on same timeline mark; preview seeks to matching source.
      await _seekGlobal(keepGlobal);
      if (!mounted || gen != _speedPrepareGen) return;

      // Rebuild timeline at new visible width (stretch/shrink).
      if (mounted) setState(() {});
      await WidgetsBinding.instance.endOfFrame;
      await WidgetsBinding.instance.endOfFrame;

      // Await full filmstrip — never enable play on empty/poster-only strip.
      final path = _clips[_activeIndex];
      await _ensureFilmstrip(path);
      if (!mounted || gen != _speedPrepareGen) return;

      // Second seek warms decoder at new rate so first play isn't choppy.
      await _seekGlobal(keepGlobal);
      if (!mounted || gen != _speedPrepareGen) return;
      if (mounted) setState(() {});
      await WidgetsBinding.instance.endOfFrame;
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (!mounted || gen != _speedPrepareGen) return;

      setState(() {
        _speedPreviewLoading = false;
        _speedPreviewReady = true;
        _playing = false;
      });
      _syncStripToPlayhead();
    } catch (_) {
      if (!mounted || gen != _speedPrepareGen) return;
      setState(() {
        _speedPreviewLoading = false;
        _speedPreviewReady = true;
      });
    }
  }

  Future<void> _closeSpeedSheet({required bool commit}) async {
    final sel = _selectedClipIndex;
    if (sel == null) {
      setState(() {
        _speedSheetOpen = false;
        _speedPreviewLoading = false;
        _speedPreviewReady = true;
      });
      return;
    }
    // Speed currently driving timeline/preview (draft while sheet open).
    final previousSpeed = _speedFor(sel);
    final maxS = _ClipSpeedLimits.selectMax(_sourceSpan(sel));
    final targetSpeed = commit
        ? _speedDraft.clamp(_ClipSpeedLimits.minSpeed, maxS)
        : _speedCommittedOnOpen.clamp(_ClipSpeedLimits.minSpeed, maxS);
    // Close sheet + lock play immediately; await full ready before play enables.
    setState(() {
      if (commit) {
        _clipSpeeds[sel] = targetSpeed;
        _clipChangePitch[sel] = _pitchDraft;
      } else {
        _clipSpeeds[sel] = _speedCommittedOnOpen;
        _clipChangePitch[sel] = _pitchCommittedOnOpen;
        _speedDraft = _speedCommittedOnOpen;
        _pitchDraft = _pitchCommittedOnOpen;
      }
      _speedSheetOpen = false;
      _speedPreviewLoading = true;
      _speedPreviewReady = false;
      _playing = false;
    });
    await _prepareSpeedPreview(targetSpeed, previousSpeed: previousSpeed);
  }

  /// CapCut Speed sheet — same green-area SectionSheet as Animation.
  Widget _buildClipSpeedSheet(AppResponsive rs) {
    final sel = _selectedClipIndex;
    final sourceSec = sel == null ? 1.0 : _sourceSpan(sel);
    final sheetH = (_timelinePanelH - _timelineHeaderH) + rs.h(72);
    return SectionSheet(
      title: 'Speed',
      height: sheetH,
      compactHeader: true,
      showTopDivider: false,
      onClose: () => unawaited(_closeSpeedSheet(commit: false)),
      onConfirm: () => unawaited(_closeSpeedSheet(commit: true)),
      child: _SpeedSheetBody(
        sourceSec: sourceSec,
        initialSpeed: _speedDraft,
        initialPitch: _pitchDraft,
        fmtDuration: _fmtSpeedDuration,
        onDraftChanged: (speed, pitch) {
          _speedDraft = speed;
          _pitchDraft = pitch;
        },
        // Finger up: stretch timeline + loading until preview ready.
        onSpeedChangeEnd: (speed, previousSpeed) {
          unawaited(_prepareSpeedPreview(speed, previousSpeed: previousSpeed));
        },
      ),
    );
  }

  Future<void> _handleClipTool(_ClipEditTool tool) async {
    final sel = _selectedClipIndex;
    if (sel == null || sel >= _clips.length) return;
    await _pausePreview();

    if (!mounted || sel != _selectedClipIndex) return;
    switch (tool) {
      case _ClipEditTool.split:
        _splitClip(sel);
      case _ClipEditTool.volume:
        if (!mounted) return;
        await _openClipVolumeSheet(sel);
      case _ClipEditTool.animation:
        _clearAnimPreviewState(stopOverlay: true);
        setState(() {
          _animSheetOpen = true;
          _speedSheetOpen = false;
          _animPhase = _VideoAnimPhase.inAnimation;
          _tool = null;
        });
        unawaited(
          FxCatalogApi.refresh().then((_) {
            if (mounted) setState(() {});
          }),
        );
        // If clip already has an In FX, prepare it (loading → ready play).
        if (sel < _clipRevealIds.length) {
          final existing = FxCatalogApi.byId(_clipRevealIds[sel]);
          if (existing != null) {
            unawaited(_selectRevealAnim(existing, isOut: false));
          }
        }
      case _ClipEditTool.delete:
        if (!mounted) return;
        if (_clips.length <= 1) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: AppText('Keep at least one clip')),
          );
          return;
        }
        setState(() {
          _clips.removeAt(sel);
          _cuts.removeAt(math.min(sel, _cuts.length - 1));
          _activeIndex = _activeIndex.clamp(0, _clips.length - 1);
          if (sel < _clipTrimIn.length) {
            _clipTrimIn.removeAt(sel);
            _clipTrimOut.removeAt(sel);
          }
          if (sel < _clipVolumes.length) {
            _clipVolumes.removeAt(sel);
          }
          if (sel < _clipSpeeds.length) {
            _clipSpeeds.removeAt(sel);
          }
          if (sel < _clipChangePitch.length) {
            _clipChangePitch.removeAt(sel);
          }
          if (sel < _clipRevealIds.length) {
            _clipRevealIds.removeAt(sel);
          }
          if (sel < _clipRevealDurSec.length) {
            _clipRevealDurSec.removeAt(sel);
          }
          if (sel < _clipOutRevealIds.length) {
            _clipOutRevealIds.removeAt(sel);
          }
          if (sel < _clipOutRevealDurSec.length) {
            _clipOutRevealDurSec.removeAt(sel);
          }
          if (sel < _clipCrops.length) {
            _clipCrops.removeAt(sel);
            _canvases.removeAt(sel);
          }
          _ensureTrimSlots();
          _animSheetOpen = false;
          _speedSheetOpen = false;
          _selectedClipIndex = null;
        });
        await _loadClip(sel.clamp(0, _clips.length - 1));
      case _ClipEditTool.speed:
        if (!mounted) return;
        _openClipSpeedSheet(sel);
      case _ClipEditTool.crop:
        if (!mounted) return;
        await _openClipResize(sel);
      case _ClipEditTool.replace:
        if (!mounted) return;
        final result = await context.push<List<String>>(
          '/gallery?type=video&insert=1',
        );
        if (!mounted || result == null || result.isEmpty) return;
        setState(() {
          _clips[sel] = result.first;
          _ensureTrimSlots();
          _clipVolumes[sel] = 1.0;
          _clipSpeeds[sel] = 1.0;
          _clipChangePitch[sel] = false;
          _clipRevealIds[sel] = null;
          _clipRevealDurSec[sel] = null;
          _clipOutRevealIds[sel] = null;
          _clipOutRevealDurSec[sel] = null;
          _clipCrops[sel] = null;
          _canvases[sel].scale = 1;
          _clipTrimIn[sel] = null;
          _clipTrimOut[sel] = null;
        });
        unawaited(_probeDurationOnly(result.first));
        await _loadClip(sel);
    }
  }

  Widget _buildBottomTools(AppResponsive rs) {
    return Container(
      height: rs.h(72),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: rs.w(8)),
        children: [
          for (final t in VideoEditorTool.values)
            EditorToolIcon(
              assetPath: _toolAsset(t),
              icon: _toolIcon(t),
              label: _toolLabel(t),
              selected:
                  _tool == t ||
                  (t == VideoEditorTool.text && _textToolsOpen) ||
                  (t == VideoEditorTool.music && _musicToolsOpen) ||
                  (t == VideoEditorTool.effects && _effectsToolsOpen) ||
                  (t == VideoEditorTool.background && _bgToolsOpen),
              onTap: () => _selectTool(t),
            ),
        ],
      ),
    );
  }

  Widget _buildStickerEditorToolbar(AppResponsive rs) {
    Widget action({
      required String label,
      required IconData icon,
      required VoidCallback? onTap,
      String? asset,
    }) => SizedBox(
      width: rs.w(68),
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            asset == null
                ? Icon(
                    icon,
                    size: rs.r(26),
                    color: onTap == null ? Colors.black26 : Colors.black87,
                  )
                : Image.asset(
                    asset,
                    width: rs.r(26),
                    height: rs.r(26),
                    color: onTap == null ? Colors.black26 : Colors.black87,
                  ),
            SizedBox(height: rs.h(4)),
            AppText(
              label,
              style: TextStyle(
                fontSize: rs.sp(11),
                color: onTap == null ? Colors.black26 : Colors.black87,
              ),
            ),
          ],
        ),
      ),
    );
    return Container(
      height: rs.h(72),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: rs.w(48),
            child: IconButton(
              tooltip: 'Back to editor tools',
              onPressed: () => setState(() => _selectedStickerId = null),
              icon: const Icon(Icons.arrow_back_ios_new_rounded),
            ),
          ),
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                action(
                  label: 'Sticker',
                  icon: Icons.emoji_emotions_outlined,
                  asset: 'assets/images/editor/sticker.png',
                  onTap: () => _selectTool(VideoEditorTool.sticker),
                ),
                action(
                  label: 'Split',
                  icon: Icons.content_cut_rounded,
                  onTap: _canSplitSelectedSticker
                      ? _splitSelectedSticker
                      : null,
                ),
                action(
                  label: 'Delete',
                  icon: Icons.delete_outline_rounded,
                  onTap: () => setState(() {
                    _placedStickers.removeWhere(
                      (s) => s.id == _selectedStickerId,
                    );
                    _selectedStickerId = null;
                  }),
                ),
                action(
                  label: 'Mirror',
                  icon: Icons.flip_rounded,
                  onTap: () => setState(() {
                    final sticker = _selectedSticker;
                    if (sticker != null) sticker.mirrored = !sticker.mirrored;
                  }),
                ),
                action(
                  label: 'Rotate',
                  icon: Icons.rotate_right_rounded,
                  onTap: () => setState(() {
                    final sticker = _selectedSticker;
                    if (sticker != null) {
                      sticker.quarterTurns = (sticker.quarterTurns + 1) % 4;
                    }
                  }),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _toolLabel(VideoEditorTool t) => switch (t) {
    VideoEditorTool.edit => 'Edit',
    VideoEditorTool.text => 'Text',
    VideoEditorTool.music => 'Music',
    VideoEditorTool.effects => 'Effects',
    VideoEditorTool.filters => 'Filter',
    VideoEditorTool.sticker => 'Sticker',
    VideoEditorTool.frame => 'Frame',
    VideoEditorTool.aspectRatio => 'Ratio',
    VideoEditorTool.background => 'Background',
  };

  String? _toolAsset(VideoEditorTool t) => switch (t) {
    VideoEditorTool.edit => null,
    VideoEditorTool.text => 'assets/images/editor/text.png',
    VideoEditorTool.music => 'assets/images/editor/music.png',
    VideoEditorTool.effects => 'assets/images/editor/effects.png',
    VideoEditorTool.filters => 'assets/images/editor/filter.png',
    VideoEditorTool.sticker => 'assets/images/editor/sticker.png',
    VideoEditorTool.frame => 'assets/images/editor/frame.png',
    VideoEditorTool.aspectRatio => null,
    VideoEditorTool.background => 'assets/images/editor/bg.png',
  };

  IconData _toolIcon(VideoEditorTool t) => switch (t) {
    VideoEditorTool.edit => Icons.content_cut_rounded,
    VideoEditorTool.text => Icons.text_fields,
    VideoEditorTool.music => Icons.music_note_outlined,
    VideoEditorTool.effects => Icons.auto_awesome,
    VideoEditorTool.filters => Icons.filter_vintage_outlined,
    VideoEditorTool.sticker => Icons.emoji_emotions_outlined,
    VideoEditorTool.frame => Icons.crop_din_outlined,
    VideoEditorTool.aspectRatio => Icons.aspect_ratio,
    VideoEditorTool.background => Icons.format_color_fill_outlined,
  };

  Widget _buildFrameSheet(AppResponsive rs) {
    return SectionSheet(
      title: 'Frame',
      height: _bottomWorkspaceH - rs.h(72),
      compactHeader: true,
      onClose: () => setState(() => _tool = null),
      onConfirm: () => setState(() => _tool = null),
      child: FramePickerPanel(
        selectedAsset: _selectedFrameAsset,
        onSelect: (asset) => setState(() => _selectedFrameAsset = asset),
      ),
    );
  }

  Widget _buildFilterSheet() {
    final frames = _clips.isEmpty
        ? null
        : _filmstripFrames[_clips[_activeIndex]];
    final index = (_position.inMilliseconds * _filmstripFps / 1000).round();
    return VideoFilterSheet(
      grade: _draftGrade,
      expanded: _expandedFilters,
      onExpand: () => setState(() => _expandedFilters = !_expandedFilters),
      framePath: frames == null || frames.isEmpty
          ? null
          : frames[index.clamp(0, frames.length - 1)],
      onChanged: (grade) => setState(() => _draftGrade = grade),
      onCancel: () => setState(() => _tool = null),
      onConfirm: () => setState(() {
        _savedGrade = _draftGrade;
        _tool = null;
      }),
    );
  }

  void _finishStickers({required bool apply}) {
    setState(() {
      if (!apply) {
        _placedStickers
          ..clear()
          ..addAll(_stickersBeforeEdit);
      }
      _stickersBeforeEdit = const [];
      _tool = null;
      if (!apply) _selectedStickerId = null;
    });
  }

  Widget _buildStickerToolSheet() {
    return VideoStickerSheet(
      expanded: _expandedStickers,
      onExpand: () => setState(() => _expandedStickers = !_expandedStickers),
      onCancel: () => _finishStickers(apply: false),
      onConfirm: () => _finishStickers(apply: true),
      onSelected: (image) => unawaited(_addTattooSticker(image)),
      onClear: () => setState(() {
        _placedStickers.clear();
        _selectedStickerId = null;
      }),
    );
  }

  Future<void> _addTattooSticker(ImageProvider image) async {
    if (image is MemoryImage) {
      try {
        final root = await getApplicationSupportDirectory();
        final directory = Directory(p.join(root.path, 'video_stickers'));
        await directory.create(recursive: true);
        final file = File(
          p.join(
            directory.path,
            'sticker_${DateTime.now().microsecondsSinceEpoch}.png',
          ),
        );
        await file.writeAsBytes(image.bytes, flush: true);
        image = FileImage(file);
      } catch (error) {
        debugPrint('Could not save emoji sticker: $error');
        return;
      }
    }
    if (!mounted) return;
    final n = _placedStickers.length;
    final total = _totalDurationSec;
    final start = (_scrubPositionSec ?? _globalPositionSec)
        .clamp(0.0, math.max(0.0, total - math.min(0.5, total)))
        .toDouble();
    final placed = _PlacedVideoSticker(
      id: 'sticker_${DateTime.now().millisecondsSinceEpoch}_$n',
      image: image,
      nx: (0.55 + (n % 4) * 0.08).clamp(0.12, 0.88),
      ny: (0.22 + (n % 3) * 0.14).clamp(0.12, 0.88),
      scale: 1,
      startSec: start,
      endSec: math.min(total, start + 3),
    );
    setState(() {
      _placedStickers.add(placed);
      _selectedStickerId = placed.id;
    });
  }

  List<Widget> _buildPlacedStickerLayers(double canvasW, double canvasH) {
    if (_placedStickers.isEmpty) return const [];
    final base = math.min(canvasW, canvasH) * 0.28;
    final time = _scrubPositionSec ?? _globalPositionSec;
    return [
      for (final s in _placedStickers)
        if (time >= _stickerRange(s).$1 && time < _stickerRange(s).$2)
          Positioned(
            left: s.nx * canvasW - (base * s.scale) / 2,
            top: s.ny * canvasH - (base * s.scale) / 2,
            width: base * s.scale,
            height: base * s.scale,
            child: GestureDetector(
              onTap: () => _selectSticker(s.id),
              onPanStart: (_) {
                if (_selectedStickerId != s.id) _selectSticker(s.id);
              },
              onPanUpdate: (d) {
                setState(() {
                  _selectedStickerId = s.id;
                  s.nx = (s.nx + d.delta.dx / canvasW).clamp(0.05, 0.95);
                  s.ny = (s.ny + d.delta.dy / canvasH).clamp(0.05, 0.95);
                });
              },
              child: Transform.rotate(
                angle: s.quarterTurns * math.pi / 2,
                child: DecoratedBox(
                  decoration: _selectedStickerId == s.id
                      ? BoxDecoration(
                          border: Border.all(
                            color: AppColors.primary,
                            width: 1.5,
                          ),
                          borderRadius: BorderRadius.circular(6),
                        )
                      : const BoxDecoration(),
                  child: Transform.flip(
                    flipX: s.mirrored,
                    child: Image(
                      image: s.image,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                ),
              ),
            ),
          ),
    ];
  }

  /// CapCut canvas fill behind contained video (Color / Image / Blur).
  Widget _buildCanvasFill() {
    final blur = _canvas.blurLevel;
    if (blur != null && blur > 0) {
      final sigma = _bgBlurSigmas[blur.clamp(0, _bgBlurSigmas.length - 1)];
      final path = _clips.isEmpty
          ? null
          : (_filmstripFrames[_clips[_activeIndex.clamp(0, _clips.length - 1)]]
                ?.firstOrNull);
      if (path != null && File(path).existsSync()) {
        return ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: Image.file(
            File(path),
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            gaplessPlayback: true,
          ),
        );
      }
    }
    final imagePath = _canvas.imagePath;
    if (imagePath != null && File(imagePath).existsSync()) {
      return Image.file(
        File(imagePath),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
      );
    }
    return ColoredBox(
      color: _canvas.color.withValues(alpha: _canvas.opacity.clamp(0.0, 1.0)),
    );
  }

  /// CapCut Background navbar: Back · Color · Image · Blur.
  Widget _buildBackgroundEditorToolbar(AppResponsive rs) {
    final actions = <({_VideoBgTool id, String label, IconData icon})>[
      (id: _VideoBgTool.color, label: 'Color', icon: Icons.format_color_fill),
      (id: _VideoBgTool.image, label: 'Image', icon: Icons.image_outlined),
      (id: _VideoBgTool.blur, label: 'Blur', icon: Icons.water_drop_outlined),
    ];
    return Container(
      height: rs.h(72),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 54, right: 6),
              children: [
                for (final a in actions)
                  SizedBox(
                    width: 72,
                    child: InkWell(
                      onTap: () => _handleBgToolTap(a.id),
                      borderRadius: BorderRadius.circular(8),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            a.icon,
                            size: 26,
                            color: _bgToolSheet == a.id
                                ? AppColors.primary
                                : AppColors.textMuted,
                          ),
                          const SizedBox(height: 4),
                          AppText(
                            a.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              color: _bgToolSheet == a.id
                                  ? AppColors.primary
                                  : AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            left: 10,
            top: 10,
            bottom: 10,
            child: Material(
              color: AppColors.surfaceAlt,
              elevation: 3,
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 38,
                child: IconButton(
                  tooltip: tr('Back to editor tools'),
                  onPressed: _clearClipSelection,
                  icon: const Icon(Icons.arrow_back_ios_new_rounded),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Color / Image / Blur sheet over filmstrip (navbar stays below).
  Widget _buildBgToolSheet(AppResponsive rs) {
    final sheetH = _timelinePanelH - _timelineHeaderH;
    final title = switch (_bgToolSheet!) {
      _VideoBgTool.color => 'Color',
      _VideoBgTool.image => 'Image',
      _VideoBgTool.blur => 'Blur',
    };
    return SectionSheet(
      title: title,
      height: sheetH,
      compactHeader: true,
      showTopDivider: false,
      onClose: () => setState(() => _bgToolSheet = null),
      onConfirm: () => setState(() => _bgToolSheet = null),
      beforeConfirm: _clips.length > 1
          ? TextButton(
              onPressed: () => setState(() {
                for (final settings in _canvases) {
                  settings.copyFillFrom(_canvas);
                }
              }),
              child: const AppText('Apply to all'),
            )
          : null,
      child: switch (_bgToolSheet!) {
        _VideoBgTool.color => _bgColorBody(rs),
        _VideoBgTool.image => _bgImageBody(rs),
        _VideoBgTool.blur => _bgBlurBody(rs),
      },
    );
  }

  Widget _bgColorBody(AppResponsive rs) {
    final colors = [
      const Color(0xFF00B400),
      for (final o in BgOption.all) Color(o.argb),
    ];
    final opacityPct = (_canvas.opacity * 100).round().clamp(0, 100);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: rs.h(56),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(rs.w(14), rs.h(4), rs.w(14), 0),
            itemCount: colors.length,
            separatorBuilder: (_, _) => SizedBox(width: rs.w(10)),
            itemBuilder: (context, i) {
              final c = colors[i];
              final selected =
                  _canvas.blurLevel == null &&
                  _canvas.imagePath == null &&
                  _canvas.color.withValues(alpha: 1).toARGB32() ==
                      c.withValues(alpha: 1).toARGB32();
              return GestureDetector(
                onTap: () => setState(() {
                  _canvas.selectColor(c);
                }),
                child: SizedBox(
                  width: rs.w(44),
                  height: rs.w(44),
                  child: PrimarySelectedBorder(
                    selected: selected,
                    shape: BoxShape.circle,
                    width: 3,
                    backgroundColor: c,
                    child: const SizedBox.expand(),
                  ),
                ),
              );
            },
          ),
        ),
        // CapCut: opacity slider under color swatches.
        Padding(
          padding: EdgeInsets.fromLTRB(rs.w(14), rs.h(2), rs.w(8), 0),
          child: Row(
            children: [
              AppText(
                'Opacity',
                style: TextStyle(
                  fontSize: rs.sp(12),
                  fontWeight: FontWeight.w600,
                  color: AppColors.textDark,
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 8,
                    ),
                  ),
                  child: Slider(
                    value: opacityPct.toDouble(),
                    min: 0,
                    max: 100,
                    divisions: 100,
                    activeColor: AppColors.primary,
                    onChanged: (v) => setState(() {
                      _canvas.opacity = (v / 100).clamp(0.0, 1.0);
                      _canvas.blurLevel = null;
                      _canvas.imagePath = null;
                    }),
                  ),
                ),
              ),
              SizedBox(
                width: rs.w(36),
                child: AppText(
                  '$opacityPct',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: rs.sp(12),
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _bgImageBody(AppResponsive rs) {
    final path = _canvas.imagePath;
    return Padding(
      padding: EdgeInsets.fromLTRB(rs.w(14), rs.h(4), rs.w(14), rs.h(8)),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => unawaited(_pickBgImage()),
            child: Container(
              width: rs.w(72),
              height: rs.w(72),
              decoration: BoxDecoration(
                color: const Color(0xFFF3F3F3),
                borderRadius: BorderRadius.circular(rs.r(10)),
                border: Border.all(color: AppColors.border),
                image: path != null && File(path).existsSync()
                    ? DecorationImage(
                        image: FileImage(File(path)),
                        fit: BoxFit.cover,
                      )
                    : null,
              ),
              child: path == null
                  ? Icon(
                      Icons.add_photo_alternate_outlined,
                      color: AppColors.textMuted,
                      size: rs.r(28),
                    )
                  : null,
            ),
          ),
          SizedBox(width: rs.w(12)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AppText(
                  path == null ? 'Add background image' : 'Background image',
                  style: TextStyle(
                    fontSize: rs.sp(13),
                    fontWeight: FontWeight.w600,
                    color: AppColors.textDark,
                  ),
                ),
                SizedBox(height: rs.h(6)),
                Row(
                  children: [
                    TextButton(
                      onPressed: () => unawaited(_pickBgImage()),
                      child: AppText(path == null ? 'Choose' : 'Replace'),
                    ),
                    if (path != null)
                      TextButton(
                        onPressed: () =>
                            setState(() => _canvas.imagePath = null),
                        child: const AppText('Remove'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bgBlurBody(AppResponsive rs) {
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.fromLTRB(rs.w(14), rs.h(12), rs.w(14), rs.h(12)),
      itemCount: _bgBlurSigmas.length,
      separatorBuilder: (_, _) => SizedBox(width: rs.w(8)),
      itemBuilder: (context, level) {
        final sigma = _bgBlurSigmas[level];
        final selected = _canvas.blurLevel == level;
        final path = _clips.isEmpty
            ? null
            : (_filmstripFrames[_clips[_activeIndex.clamp(
                    0,
                    _clips.length - 1,
                  )]]
                  ?.firstOrNull);
        Widget thumb = path != null && File(path).existsSync()
            ? Image.file(File(path), fit: BoxFit.cover, gaplessPlayback: true)
            : Image.asset(
                'assets/images/editor/animation_thumb.png',
                fit: BoxFit.cover,
                gaplessPlayback: true,
              );
        if (sigma > 0.4) {
          thumb = ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: thumb,
          );
        }
        return GestureDetector(
          onTap: () => setState(() {
            if (level == 0) {
              _canvas.blurLevel = null;
            } else {
              _canvas.blurLevel = level;
              _canvas.imagePath = null;
            }
          }),
          child: SizedBox(
            width: rs.w(68),
            height: rs.w(56),
            child: PrimarySelectedBorder(
              selected: selected || (level == 0 && _canvas.blurLevel == null),
              borderRadius: 8,
              width: 2,
              unselectedColor: const Color(0xFFBDBDBD),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: thumb,
              ),
            ),
          ),
        );
      },
    );
  }

  /// CapCut Ratio sheet — replaces filmstrip only; bottom navbar stays below.
  Widget _buildRatioToolSheet(AppResponsive rs) {
    // Filmstrip slot only (`_bottomWorkspaceH` − navbar 72).
    final sheetH = _timelinePanelH - _timelineHeaderH;
    return SectionSheet(
      title: 'Ratio',
      height: sheetH,
      compactHeader: true,
      showTopDivider: false,
      onClose: () => setState(() => _tool = null),
      onConfirm: () => setState(() => _tool = null),
      child: _ratioChoiceRow(rs),
    );
  }

  Widget _ratioChoiceRow(AppResponsive rs) {
    const choices = <AspectPreset?>[null, ...AspectPreset.values];
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.fromLTRB(rs.w(12), rs.h(4), rs.w(12), rs.h(8)),
      itemCount: choices.length,
      separatorBuilder: (_, _) => SizedBox(width: rs.w(10)),
      itemBuilder: (context, i) {
        final preset = choices[i];
        final label = preset?.label ?? 'Original';
        final isSelected = _aspectPreset == preset;
        return GestureDetector(
          onTap: () => setState(() => _aspectPreset = preset),
          child: SizedBox(
            width: rs.w(64),
            child: Column(
              children: [
                SizedBox(
                  width: rs.w(58),
                  height: rs.w(58),
                  child: PrimarySelectedBorder(
                    selected: isSelected,
                    borderRadius: 10,
                    width: 2,
                    unselectedColor: const Color(0xFFE0E0E0),
                    backgroundColor: const Color(0xFFF3F3F3),
                    child: Center(
                      child: _ratioGlyph(preset?.ratio ?? _originalRatio),
                    ),
                  ),
                ),
                SizedBox(height: rs.h(4)),
                isSelected
                    ? PrimaryGradientMask(
                        child: AppText(
                          label,
                          style: TextStyle(
                            fontSize: rs.sp(11),
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      )
                    : AppText(
                        label,
                        style: TextStyle(
                          fontSize: rs.sp(11),
                          fontWeight: FontWeight.w500,
                          color: AppColors.textDark,
                        ),
                      ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _ratioGlyph(double ratio) {
    const box = 28.0;
    final width = ratio >= 1 ? box : box * ratio;
    final height = ratio >= 1 ? box / ratio : box;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: const Color(0xFF9E9E9E), width: 1.4),
      ),
    );
  }

  /// Music picker: audition only (sheet player). Top play stays disabled.
  Widget _buildMusicToolSheet(AppResponsive rs) {
    return EditorMusicPickerSheet(
      height: _mediaToolSheetHeight,
      selected: _musicDraft,
      localTracks: _localMusicTracks,
      onClose: _cancelMusicPicker,
      onConfirm: () => unawaited(_confirmMusicPicker()),
      onSelect: (track) {
        setState(() => _musicDraft = track);
        // Keep video paused while auditioning a track.
        unawaited(_pausePreview());
        unawaited(_stopBgm());
      },
      onOpenLibrary: () async {
        await context.push('/music');
      },
      onImportLocal: () => unawaited(_importLocalMusic()),
      onExtracted: (track) {
        setState(() {
          _localMusicTracks.insert(0, track);
          _musicDraft = track;
        });
        unawaited(_pausePreview());
        unawaited(_stopBgm());
      },
    );
  }

  Future<void> _importLocalMusic() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['mp3', 'm4a', 'wav', 'aac', 'ogg'],
    );
    if (!mounted || result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null || path.isEmpty) return;
    final title = p.basenameWithoutExtension(path);
    final track = MusicTrack(path: path, title: title, isAsset: false);
    setState(() {
      _localMusicTracks.removeWhere((t) => t.path == path);
      _localMusicTracks.insert(0, track);
      _musicDraft = track;
    });
    unawaited(_pausePreview());
    unawaited(_stopBgm());
  }

  /// Slideshow-style Effects picker sheet.
  Widget _buildEffectsToolSheet(AppResponsive rs) {
    return EditorEffectsPickerSheet(
      height: _mediaToolSheetHeight,
      selectedId: _overlayEffect?.id,
      onClose: _finishEffectsPicker,
      onConfirm: () {
        if (_overlayEffect != null) {
          setState(() => _effectPreviewLoading = true);
        }
        _finishEffectsPicker();
      },
      onSelect: (effect) {
        // Sheet already downloads remote effects before calling onSelect.
        setState(() {
          _overlayEffect = effect;
          if (effect != null) {
            _effectPreviewLoading = true;
            _effectStartSec = 0;
            _effectEndSec = null;
          } else {
            _effectPreviewLoading = false;
          }
        });
      },
    );
  }
}

/// Animation tile matching the transition effect card: dark thumb, label bar,
/// and a gradient ring when selected.
class _AnimationOptionCard extends StatelessWidget {
  const _AnimationOptionCard({
    required this.selected,
    required this.label,
    required this.onTap,
    required this.thumb,
  });

  final bool selected;
  final String label;
  final VoidCallback onTap;
  final Widget thumb;

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final labelHeight = MediaQuery.textScalerOf(context).scale(11) + 9;
    return GestureDetector(
      onTap: onTap,
      child: PrimarySelectedBorder(
        selected: selected,
        borderRadius: 9,
        width: 2,
        unselectedWidth: 2,
        unselectedColor: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ColoredBox(color: const Color(0xff2c2c2e), child: thumb),
            ),
            Container(
              height: labelHeight,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 3),
              color: selected ? AppColors.primarySoft : AppColors.surfaceAlt,
              child: AppText(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: selected
                      ? const Color(0xff007c92)
                      : AppColors.textDark,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// CapCut/slideshow-style selected clip: white shell + trim handles.
class _SelectedVideoClip extends StatefulWidget {
  const _SelectedVideoClip({
    required this.height,
    required this.durationSec,
    required this.pixelsPerSecond,
    required this.thumbBuilder,
    required this.onScrollTimeline,
    required this.onPanScrub,
    required this.onDragStart,
    required this.onLiveTrim,
    required this.onDragEnd,
    required this.onCommitTrim,
    required this.sourceIn,
    required this.sourceOut,
    required this.sourceDuration,
  });

  static const handleW = 22.0;

  final double height;
  final double durationSec;
  final double pixelsPerSecond;
  final Widget Function(double width, double height) thumbBuilder;
  final ValueChanged<double> onScrollTimeline;

  /// Body drag → scrub timeline under playhead (CapCut).
  final ValueChanged<double> onPanScrub;
  final VoidCallback onDragStart;
  final void Function(double inn, double out) onLiveTrim;
  final VoidCallback onDragEnd;
  final void Function(double inn, double out) onCommitTrim;
  final double sourceIn;
  final double sourceOut;
  final double sourceDuration;

  @override
  State<_SelectedVideoClip> createState() => _SelectedVideoClipState();
}

class _SelectedVideoClipState extends State<_SelectedVideoClip> {
  static const _minVisible = 0.5;
  static const _shellPadV = 3.0;

  double? _liveIn;
  double? _liveOut;
  bool _dragging = false;

  double get _inn => _liveIn ?? widget.sourceIn;
  double get _out => _liveOut ?? widget.sourceOut;

  /// Timeline seconds — includes CapCut speed stretch (parent passes this).
  double get _timelineVisible => widget.durationSec.clamp(_minVisible, 36000.0);

  void _begin() {
    if (_dragging) return;
    _dragging = true;
    _liveIn = widget.sourceIn;
    _liveOut = widget.sourceOut;
    widget.onDragStart();
    widget.onLiveTrim(_inn, _out);
  }

  void _end() {
    if (!_dragging) return;
    final inn = _inn;
    final out = _out;
    _dragging = false;
    _liveIn = null;
    _liveOut = null;
    widget.onCommitTrim(inn, out);
    widget.onDragEnd();
  }

  Widget _handle({required bool isStart}) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => widget.onDragStart(),
      onPointerUp: (_) {
        if (!_dragging) widget.onDragEnd();
      },
      onPointerCancel: (_) {
        if (!_dragging) widget.onDragEnd();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (_) {
          HapticFeedback.selectionClick();
          _begin();
        },
        onHorizontalDragUpdate: (d) {
          if (d.delta.dx == 0) return;
          final deltaSec = d.delta.dx / widget.pixelsPerSecond;
          setState(() {
            if (isStart) {
              // Drag right → trim more from start.
              final next = (_inn + deltaSec)
                  .clamp(0.0, _out - _minVisible)
                  .toDouble();
              _liveIn = next;
            } else {
              final next = (_out + deltaSec)
                  .clamp(_inn + _minVisible, widget.sourceDuration)
                  .toDouble();
              _liveOut = next;
            }
          });
          widget.onLiveTrim(_inn, _out);
          widget.onScrollTimeline(-d.delta.dx);
        },
        onHorizontalDragEnd: (_) => _end(),
        onHorizontalDragCancel: _end,
        child: SizedBox(
          width: _SelectedVideoClip.handleW,
          height: double.infinity,
          child: Icon(
            isStart ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
            size: 20,
            color: Colors.black87,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    // Must use timeline duration (speed-adjusted), not source trim span —
    // otherwise slow-mo leaves a white gap for the rest of the clip.
    final clipW = _timelineVisible * widget.pixelsPerSecond;
    final totalW = clipW + _SelectedVideoClip.handleW * 2;
    final thumbH = widget.height - _shellPadV * 2;

    return SizedBox(
      width: totalW,
      height: widget.height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 6,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: _shellPadV),
          child: Row(
            children: [
              _handle(isStart: true),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {}, // keep selection
                onHorizontalDragUpdate: (d) {
                  if (d.delta.dx == 0) return;
                  widget.onPanScrub(d.delta.dx);
                },
                child: SizedBox(
                  width: clipW,
                  height: thumbH,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      widget.thumbBuilder(clipW, thumbH),
                      if (clipW >= 48)
                        Positioned(
                          left: 4,
                          top: 2,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              gradient: AppColors.primaryGradient,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: AppText(
                              '{0}s',
                              arguments: [_timelineVisible.toStringAsFixed(1)],
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              _handle(isStart: false),
            ],
          ),
        ),
      ),
    );
  }
}

/// Slideshow-parity music lane: `<`/`>` trim handles + hold-drag move.
/// Positioned outside the filmstrip ListView (leftPad − scroll) so handle
/// drags win the gesture arena and feel smooth.
/// Effect timeline lane — select, trim handles, hold-move (slideshow parity).
class _VideoEffectTimelineLane extends StatefulWidget {
  const _VideoEffectTimelineLane({
    required this.effect,
    required this.videoDur,
    required this.startSec,
    required this.endSec,
    required this.width,
    required this.height,
    required this.leftPad,
    required this.stripController,
    required this.pixelsPerSecond,
    required this.selected,
    required this.labelSize,
    required this.onSelect,
    required this.onCommitRange,
    required this.onScrollTimeline,
    required this.onDragStart,
    required this.onDragEnd,
  });

  final OverlayEffect effect;
  final double videoDur;
  final double startSec;
  final double? endSec;
  final double width;
  final double height;
  final double leftPad;
  final ScrollController stripController;
  final double pixelsPerSecond;
  final bool selected;
  final double labelSize;
  final VoidCallback onSelect;
  final void Function(double start, double end) onCommitRange;
  final void Function(double dx) onScrollTimeline;
  final VoidCallback onDragStart;
  final VoidCallback onDragEnd;

  static const handleW = 28.0;

  @override
  State<_VideoEffectTimelineLane> createState() =>
      _VideoEffectTimelineLaneState();
}

class _VideoEffectTimelineLaneState extends State<_VideoEffectTimelineLane> {
  double? _liveStart;
  double? _liveEnd;
  bool _interacting = false;
  double _holdOriginDx = 0;

  @override
  void initState() {
    super.initState();
    widget.stripController.addListener(_onStrip);
  }

  @override
  void didUpdateWidget(covariant _VideoEffectTimelineLane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stripController != widget.stripController) {
      oldWidget.stripController.removeListener(_onStrip);
      widget.stripController.addListener(_onStrip);
    }
  }

  @override
  void dispose() {
    widget.stripController.removeListener(_onStrip);
    super.dispose();
  }

  void _onStrip() {
    if (mounted) setState(() {});
  }

  (double, double) _range() {
    final videoDur = widget.videoDur;
    return clampTimelineRange(
      start: _liveStart ?? widget.startSec,
      end: _liveEnd ?? widget.endSec ?? videoDur,
      duration: videoDur,
    );
  }

  void _beginInteract() {
    final (s, e) = _range();
    _interacting = true;
    _liveStart = s;
    _liveEnd = e;
    widget.onDragStart();
  }

  void _clampLive(double videoDur) {
    final (s, e) = clampTimelineRange(
      start: _liveStart ?? 0,
      end: _liveEnd ?? videoDur,
      duration: videoDur,
    );
    _liveStart = s;
    _liveEnd = e;
  }

  void _trimByDx({required bool isStart, required double dxPx}) {
    final videoDur = widget.videoDur;
    final dSec = dxPx / widget.pixelsPerSecond;
    if (!_interacting) _beginInteract();
    setState(() {
      final minLen = math.min(0.5, math.max(0.0, videoDur));
      if (isStart) {
        final upper = math.max(0.0, _liveEnd! - minLen);
        _liveStart = (_liveStart! + dSec).clamp(0.0, upper).toDouble();
      } else {
        final lower = math.min(videoDur, _liveStart! + minLen);
        _liveEnd = (_liveEnd! + dSec).clamp(lower, videoDur).toDouble();
      }
      _clampLive(videoDur);
    });
  }

  void _moveByDx(double dxPx) {
    final videoDur = widget.videoDur;
    final dSec = dxPx / widget.pixelsPerSecond;
    if (!_interacting) _beginInteract();
    setState(() {
      _clampLive(videoDur);
      final len = _liveEnd! - _liveStart!;
      final ns = (_liveStart! + dSec)
          .clamp(0.0, math.max(0.0, videoDur - len))
          .toDouble();
      _liveStart = ns;
      _liveEnd = ns + len;
    });
  }

  void _commitInteract() {
    if (!_interacting || _liveStart == null || _liveEnd == null) {
      widget.onDragEnd();
      return;
    }
    widget.onCommitRange(_liveStart!, _liveEnd!);
    _interacting = false;
    _liveStart = null;
    _liveEnd = null;
    widget.onDragEnd();
    if (mounted) setState(() {});
  }

  Widget _bar(OverlayEffect effect) {
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [Color(0xFF7B2FFF), Color(0xFF3A0CA3)],
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      clipBehavior: Clip.antiAlias,
      child: widget.height >= 24
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: MediaThumb(
                      path: effect.thumbPath.isNotEmpty
                          ? effect.thumbPath
                          : (effect.remoteThumbUrl ?? ''),
                      width: 22,
                      height: 22,
                      error: const ColoredBox(
                        color: Colors.black26,
                        child: SizedBox(width: 22, height: 22),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: AppText(
                      effect.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: widget.labelSize,
                      ),
                    ),
                  ),
                ],
              ),
            )
          : const SizedBox.expand(),
    );
  }

  Widget _handle({required bool isStart, required IconData icon}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: (_) {
        if (!widget.selected) widget.onSelect();
        _beginInteract();
      },
      onHorizontalDragUpdate: (d) {
        if (d.delta.dx == 0) return;
        _trimByDx(isStart: isStart, dxPx: d.delta.dx);
        widget.onScrollTimeline(-d.delta.dx);
      },
      onHorizontalDragEnd: (_) => _commitInteract(),
      onHorizontalDragCancel: _commitInteract,
      child: SizedBox(
        width: _VideoEffectTimelineLane.handleW,
        height: double.infinity,
        child: Icon(icon, size: 18, color: Colors.black87),
      ),
    );
  }

  Widget _body(OverlayEffect effect) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onTap: widget.onSelect,
      onLongPressStart: (_) {
        if (!widget.selected) widget.onSelect();
        _beginInteract();
        _holdOriginDx = 0;
        HapticFeedback.selectionClick();
      },
      onLongPressMoveUpdate: (d) {
        final dx = d.localOffsetFromOrigin.dx;
        final delta = dx - _holdOriginDx;
        _holdOriginDx = dx;
        if (delta.abs() <= 0.01) return;
        _moveByDx(delta);
        widget.onScrollTimeline(-delta);
      },
      onLongPressEnd: (_) => _commitInteract(),
      onLongPressCancel: _commitInteract,
      onHorizontalDragUpdate: (d) {
        if (_interacting && _liveStart != null) return;
        widget.onScrollTimeline(d.delta.dx);
      },
      child: _bar(effect),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final effect = widget.effect;
    final offset = widget.stripController.positions.length == 1
        ? widget.stripController.offset
        : 0.0;
    final (startSec, endSec) = _range();
    final trackLeft = widget.leftPad - offset;
    final trackWidth = math.max(widget.width, 120.0);
    final barLeft = trackLeft + startSec * widget.pixelsPerSecond;
    final barWidth = math.max(
      48.0,
      (endSec - startSec) * widget.pixelsPerSecond,
    );
    final selected = widget.selected;
    final handleW = _VideoEffectTimelineLane.handleW;
    final posLeft = barLeft - (selected ? handleW : 0);
    final posWidth = barWidth + (selected ? handleW * 2 : 0);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (d) {
        if (_interacting) return;
        widget.onScrollTimeline(d.delta.dx);
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: trackLeft,
            width: trackWidth,
            top: 2,
            bottom: 2,
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0x337B2FFF),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Positioned(
            left: posLeft,
            width: posWidth,
            top: 0,
            bottom: 0,
            child: selected
                ? Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Colors.white, width: 2),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x29000000),
                          blurRadius: 3,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        _handle(isStart: true, icon: Icons.chevron_left),
                        Expanded(child: _body(effect)),
                        _handle(isStart: false, icon: Icons.chevron_right),
                      ],
                    ),
                  )
                : _body(effect),
          ),
        ],
      ),
    );
  }
}

class _VideoMusicTimelineLane extends StatefulWidget {
  const _VideoMusicTimelineLane({
    super.key,
    required this.music,
    required this.videoDur,
    required this.width,
    required this.height,
    required this.leftPad,
    required this.stripController,
    required this.pixelsPerSecond,
    required this.selected,
    required this.showBackground,
    required this.labelSize,
    required this.onSelect,
    required this.onCommitRange,
    required this.onCommitMove,
    required this.onScrollTimeline,
    required this.onDragStart,
    required this.onDragEnd,
  });

  final MusicTrack music;
  final double videoDur;
  final double width;
  final double height;
  final double leftPad;
  final ScrollController stripController;
  final double pixelsPerSecond;
  final bool selected;
  final bool showBackground;
  final double labelSize;
  final VoidCallback onSelect;
  final void Function(double start, double end) onCommitRange;
  final void Function(double start) onCommitMove;
  final void Function(double dx) onScrollTimeline;
  final VoidCallback onDragStart;
  final VoidCallback onDragEnd;

  static const handleW = 28.0;

  @override
  State<_VideoMusicTimelineLane> createState() =>
      _VideoMusicTimelineLaneState();
}

class _VideoMusicTimelineLaneState extends State<_VideoMusicTimelineLane> {
  double? _liveStart;
  double? _liveEnd;
  bool _interacting = false;
  bool _moving = false;
  double _holdOriginDx = 0;
  double? _holdGlobalX;
  Timer? _moveAutoScrollTimer;

  @override
  void initState() {
    super.initState();
    widget.stripController.addListener(_onStrip);
  }

  @override
  void didUpdateWidget(covariant _VideoMusicTimelineLane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stripController != widget.stripController) {
      oldWidget.stripController.removeListener(_onStrip);
      widget.stripController.addListener(_onStrip);
    }
  }

  @override
  void dispose() {
    _moveAutoScrollTimer?.cancel();
    widget.stripController.removeListener(_onStrip);
    super.dispose();
  }

  void _onStrip() {
    if (mounted) setState(() {});
  }

  (double, double) _range() {
    final videoDur = widget.videoDur;
    final music = widget.music;
    return clampTimelineRange(
      start: _liveStart ?? music.timelineStartSec,
      end: _liveEnd ?? music.timelineEndSec ?? videoDur,
      duration: videoDur,
    );
  }

  void _beginInteract({bool moving = false}) {
    final (s, e) = _range();
    _interacting = true;
    _moving = moving;
    _liveStart = s;
    _liveEnd = e;
    widget.onDragStart();
  }

  void _clampLive(double videoDur) {
    final (s, e) = clampTimelineRange(
      start: _liveStart ?? 0,
      end: _liveEnd ?? videoDur,
      duration: videoDur,
    );
    _liveStart = s;
    _liveEnd = e;
  }

  void _trimByDx({required bool isStart, required double dxPx}) {
    final videoDur = widget.videoDur;
    final dSec = dxPx / widget.pixelsPerSecond;
    if (!_interacting) _beginInteract();
    setState(() {
      final minLen = math.min(0.5, math.max(0.0, videoDur));
      if (isStart) {
        final upper = math.max(0.0, _liveEnd! - minLen);
        _liveStart = (_liveStart! + dSec).clamp(0.0, upper).toDouble();
      } else {
        final lower = math.min(videoDur, _liveStart! + minLen);
        _liveEnd = (_liveEnd! + dSec).clamp(lower, videoDur).toDouble();
      }
      _clampLive(videoDur);
    });
  }

  void _moveByDx(double dxPx) {
    final videoDur = widget.videoDur;
    final dSec = dxPx / widget.pixelsPerSecond;
    if (!_interacting) _beginInteract(moving: true);
    setState(() {
      _clampLive(videoDur);
      final len = _liveEnd! - _liveStart!;
      final ns = (_liveStart! + dSec)
          .clamp(0.0, math.max(0.0, videoDur - len))
          .toDouble();
      _liveStart = ns;
      _liveEnd = ns + len;
    });
  }

  void _startMoveAutoScroll() {
    _moveAutoScrollTimer ??= Timer.periodic(const Duration(milliseconds: 30), (
      _,
    ) {
      if (!mounted || !_interacting || !_moving || _holdGlobalX == null) {
        return;
      }
      final box = context.findRenderObject();
      if (box is! RenderBox) return;
      final left = box.localToGlobal(Offset.zero).dx;
      final right = left + box.size.width;
      const edge = 42.0;
      final x = _holdGlobalX!;
      final direction = x < left + edge
          ? -1.0
          : x > right - edge
          ? 1.0
          : 0.0;
      if (direction == 0) return;
      final step = direction * 7.0;
      _moveByDx(step);
      widget.onScrollTimeline(-step);
    });
  }

  void _commitInteract() {
    _moveAutoScrollTimer?.cancel();
    _moveAutoScrollTimer = null;
    _holdGlobalX = null;
    if (!_interacting || _liveStart == null || _liveEnd == null) {
      widget.onDragEnd();
      return;
    }
    if (_moving) {
      widget.onCommitMove(_liveStart!);
    } else {
      widget.onCommitRange(_liveStart!, _liveEnd!);
    }
    _interacting = false;
    _moving = false;
    _liveStart = null;
    _liveEnd = null;
    widget.onDragEnd();
    if (mounted) setState(() {});
  }

  Widget _gradientTrack(MusicTrack track) {
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [Color(0xFF650CFF), Color(0xFF120799)],
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      clipBehavior: Clip.antiAlias,
      child: widget.height >= 24
          ? Stack(
              fit: StackFit.expand,
              children: [
                const CustomPaint(painter: _VideoMusicWavePainter()),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.music_note,
                        color: Colors.white,
                        size: 14,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: widget.labelSize,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : const SizedBox.expand(),
    );
  }

  Widget _handle({required bool isStart, required IconData icon}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: (_) {
        if (!widget.selected) widget.onSelect();
        _beginInteract();
      },
      onHorizontalDragUpdate: (d) {
        if (d.delta.dx == 0) return;
        // Edge follows finger; strip pans the opposite way (slideshow).
        _trimByDx(isStart: isStart, dxPx: d.delta.dx);
        widget.onScrollTimeline(-d.delta.dx);
      },
      onHorizontalDragEnd: (_) => _commitInteract(),
      onHorizontalDragCancel: _commitInteract,
      child: SizedBox(
        width: _VideoMusicTimelineLane.handleW,
        height: double.infinity,
        child: Icon(icon, size: 18, color: Colors.black87),
      ),
    );
  }

  Widget _body(MusicTrack track) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onTap: widget.onSelect,
      onLongPressStart: (d) {
        if (!widget.selected) widget.onSelect();
        _beginInteract(moving: true);
        _holdOriginDx = d.globalPosition.dx;
        HapticFeedback.selectionClick();
      },
      onLongPressMoveUpdate: (d) {
        final dx = d.globalPosition.dx;
        final delta = dx - _holdOriginDx;
        _holdOriginDx = dx;
        if (delta.abs() <= 0.01) return;
        _holdGlobalX = dx;
        _startMoveAutoScroll();
        _moveByDx(delta);
      },
      onLongPressEnd: (_) => _commitInteract(),
      onLongPressCancel: _commitInteract,
      onHorizontalDragUpdate: (d) {
        if (_interacting && _liveStart != null) return;
        widget.onScrollTimeline(d.delta.dx);
      },
      child: _gradientTrack(track),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final music = widget.music;
    final offset = widget.stripController.positions.length == 1
        ? widget.stripController.offset
        : 0.0;
    final (startSec, endSec) = _range();
    final trackLeft = widget.leftPad - offset;
    final trackWidth = math.max(widget.width, 120.0);
    final barLeft = trackLeft + startSec * widget.pixelsPerSecond;
    final barWidth = math.max(
      48.0,
      (endSec - startSec) * widget.pixelsPerSecond,
    );
    final selected = widget.selected;
    final handleW = _VideoMusicTimelineLane.handleW;
    final posLeft = barLeft - (selected ? handleW : 0);
    final posWidth = barWidth + (selected ? handleW * 2 : 0);

    return GestureDetector(
      behavior: HitTestBehavior.deferToChild,
      onHorizontalDragUpdate: (d) {
        if (_interacting) return;
        widget.onScrollTimeline(d.delta.dx);
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (widget.showBackground)
            Positioned(
              left: trackLeft,
              width: trackWidth,
              top: 2,
              bottom: 2,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0x33F8BBD0),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          Positioned(
            left: posLeft,
            width: posWidth,
            top: 0,
            bottom: 0,
            child: selected
                ? Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Colors.white, width: 2),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x29000000),
                          blurRadius: 3,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        _handle(isStart: true, icon: Icons.chevron_left),
                        Expanded(child: _body(music)),
                        _handle(isStart: false, icon: Icons.chevron_right),
                      ],
                    ),
                  )
                : _body(music),
          ),
        ],
      ),
    );
  }
}

/// Decorative waveform for the music timeline lane (slideshow parity).
class _VideoMusicWavePainter extends CustomPainter {
  const _VideoMusicWavePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.42)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final bars = math.max(16, (size.width / 3.5).floor());
    for (var i = 0; i < bars; i++) {
      final t = bars == 1 ? 0.0 : i / (bars - 1);
      final wave =
          math.sin(t * math.pi * 6.5) * 0.4 +
          math.sin(t * math.pi * 2.4 + 1.1) * 0.35 +
          0.5;
      final h = (3.0 + wave.clamp(0.12, 1.0) * (size.height - 6)).clamp(
        3.0,
        size.height - 2,
      );
      final x = t * size.width;
      canvas.drawLine(
        Offset(x, (size.height - h) / 2),
        Offset(x, (size.height + h) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Time ruler: labels every 2s (00:00, 00:02, 00:04 …), minor tick each 1s.
class _TimelineRulerPainter extends CustomPainter {
  _TimelineRulerPainter({
    required this.totalSec,
    required this.pixelsPerSecond,
    required this.labelStyle,
  });

  final double totalSec;
  final double pixelsPerSecond;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );
    final tickPaint = Paint()
      ..color = AppColors.textMuted.withValues(alpha: 0.55)
      ..strokeWidth = 1;

    final labelEvery = pixelsPerSecond >= 80
        ? 1
        : pixelsPerSecond >= 30
        ? 2
        : pixelsPerSecond >= 15
        ? 5
        : 10;
    final end = totalSec.ceil();
    for (var t = 0; t <= end; t++) {
      final x = t * pixelsPerSecond;
      if (x > size.width + 1) break;
      final isMajor = t % labelEvery == 0;
      final h = isMajor ? size.height * 0.55 : size.height * 0.28;
      canvas.drawLine(
        Offset(x, size.height - h),
        Offset(x, size.height),
        tickPaint,
      );
      if (isMajor) {
        final m = t ~/ 60;
        final s = t % 60;
        final label =
            '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
        textPainter.text = TextSpan(text: label, style: labelStyle);
        textPainter.layout();
        textPainter.paint(
          canvas,
          Offset(x + 2, (size.height - textPainter.height) / 2 - 1),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TimelineRulerPainter oldDelegate) {
    return oldDelegate.totalSec != totalSec ||
        oldDelegate.pixelsPerSecond != pixelsPerSecond;
  }
}

/// CapCut In-anim: paints one predecoded FX frame (smooth, no Image.file blink).
class _RevealFxPainter extends CustomPainter {
  _RevealFxPainter({required this.image, required this.blendMode});

  final ui.Image image;
  final BlendMode blendMode;

  @override
  void paint(Canvas canvas, Size size) {
    paintImage(
      canvas: canvas,
      rect: Offset.zero & size,
      image: image,
      fit: BoxFit.cover,
      blendMode: blendMode,
      filterQuality: FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(covariant _RevealFxPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.blendMode != blendMode;
}

/// Duration-based Normal speed limits.
/// Anchor: 20s source → selectable ≤1.5x, ruler shows ≤3x.
/// Longer clips unlock proportionally higher max (floored for short clips).
class _ClipSpeedLimits {
  static const minSpeed = 0.1;
  static const _refSec = 20.0;
  static const _refSelectMax = 1.5;
  static const _refRulerMax = 3.0;

  static double selectMax(double sourceSec) {
    final s = sourceSec.clamp(0.5, 36000.0);
    return (_refSelectMax * (s / _refSec)).clamp(_refSelectMax, 100.0);
  }

  static double rulerMax(double sourceSec) {
    final s = sourceSec.clamp(0.5, 36000.0);
    return (_refRulerMax * (s / _refSec)).clamp(_refRulerMax, 100.0);
  }

  static double _niceRulerMax(double raw) {
    const nice = <double>[3, 5, 10, 20, 50, 100];
    for (final n in nice) {
      if (raw <= n + 1e-6) return n;
    }
    return 100;
  }

  /// Major labels only (CapCut-like). 20s → 0.1 · 1 · 2 · 3.
  static List<double> marksFor(double rulerMax) {
    final end = _niceRulerMax(rulerMax);
    if (end <= 3) return const [0.1, 1, 2, 3];
    if (end <= 5) return const [0.1, 1, 2, 5];
    if (end <= 10) return const [0.1, 1, 2, 5, 10];
    if (end <= 20) return const [0.1, 1, 2, 5, 10, 20];
    if (end <= 50) return const [0.1, 1, 2, 5, 10, 50];
    return const [0.1, 1, 2, 5, 10, 100];
  }
}

/// Speed sheet body — local state so dragging doesn't rebuild VideoPlayer.
class _SpeedSheetBody extends StatefulWidget {
  const _SpeedSheetBody({
    required this.sourceSec,
    required this.initialSpeed,
    required this.initialPitch,
    required this.fmtDuration,
    required this.onDraftChanged,
    required this.onSpeedChangeEnd,
  });

  final double sourceSec;
  final double initialSpeed;
  final bool initialPitch;
  final String Function(double sec) fmtDuration;
  final void Function(double speed, bool pitch) onDraftChanged;
  final void Function(double speed, double previousSpeed) onSpeedChangeEnd;

  @override
  State<_SpeedSheetBody> createState() => _SpeedSheetBodyState();
}

class _SpeedSheetBodyState extends State<_SpeedSheetBody> {
  late double _speed;
  late bool _pitch;

  double get _selectMax => _ClipSpeedLimits.selectMax(widget.sourceSec);
  double get _rulerMax => _ClipSpeedLimits.rulerMax(widget.sourceSec);
  List<double> get _marks => _ClipSpeedLimits.marksFor(_rulerMax);

  @override
  void initState() {
    super.initState();
    _speed = widget.initialSpeed.clamp(_ClipSpeedLimits.minSpeed, _selectMax);
    _pitch = widget.initialPitch;
  }

  void _setSpeed(double speed, {required bool ended}) {
    final previous = _speed;
    final next = speed.clamp(_ClipSpeedLimits.minSpeed, _selectMax);
    setState(() => _speed = next);
    widget.onDraftChanged(next, _pitch);
    if (ended) widget.onSpeedChangeEnd(next, previous);
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final newDur = widget.sourceSec / _speed;
    final srcLabel = widget.sourceSec < 60
        ? '${widget.sourceSec.toStringAsFixed(1)}s'
        : widget.fmtDuration(widget.sourceSec);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RichText(
            text: TextSpan(
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textMuted,
                fontWeight: FontWeight.w500,
              ),
              children: [
                TextSpan(text: tr('Duration: ')),
                TextSpan(text: '$srcLabel → '),
                TextSpan(
                  text: widget.fmtDuration(newDur),
                  style: const TextStyle(
                    color: Color(0xFFFFC107),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _CapCutSpeedRuler(
            speed: _speed,
            marks: _marks,
            selectMax: _selectMax,
            onChanged: (s) => _setSpeed(s, ended: false),
            onChangeEnd: (s) => _setSpeed(s, ended: true),
          ),
          const Spacer(),
          InkWell(
            onTap: () {
              setState(() => _pitch = !_pitch);
              widget.onDraftChanged(_speed, _pitch);
            },
            borderRadius: BorderRadius.circular(20),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _pitch ? Icons.radio_button_checked : Icons.radio_button_off,
                  size: 20,
                  color: _pitch ? AppColors.primary : AppColors.textMuted,
                ),
                const SizedBox(width: 6),
                const AppText(
                  'Change audio pitch',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.textDark,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Duration-aware speed ruler: marks scale with clip length (e.g. 20s → …3x).
class _CapCutSpeedRuler extends StatefulWidget {
  const _CapCutSpeedRuler({
    required this.speed,
    required this.marks,
    required this.selectMax,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final double speed;
  final List<double> marks;
  final double selectMax;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  static double speedToT(double speed, List<double> marks) {
    if (marks.length < 2) return 0.0;
    final s = speed.clamp(marks.first, marks.last);
    for (var i = 0; i < marks.length - 1; i++) {
      final a = marks[i];
      final b = marks[i + 1];
      if (s <= b || i == marks.length - 2) {
        final local = ((s - a) / (b - a)).clamp(0.0, 1.0);
        return (i + local) / (marks.length - 1);
      }
    }
    return 1.0;
  }

  static double tToSpeed(double t, List<double> marks) {
    if (marks.length < 2) return marks.isEmpty ? 1.0 : marks.first;
    final x = t.clamp(0.0, 1.0) * (marks.length - 1);
    final i = x.floor().clamp(0, marks.length - 2);
    final local = x - i;
    final a = marks[i];
    final b = marks[i + 1];
    final la = math.log(a);
    final lb = math.log(b);
    return math.exp(la + (lb - la) * local);
  }

  @override
  State<_CapCutSpeedRuler> createState() => _CapCutSpeedRulerState();
}

class _CapCutSpeedRulerState extends State<_CapCutSpeedRuler> {
  late double _t;
  bool _dragging = false;

  double get _tMax =>
      _CapCutSpeedRuler.speedToT(widget.selectMax, widget.marks);

  @override
  void initState() {
    super.initState();
    _t = _CapCutSpeedRuler.speedToT(
      widget.speed,
      widget.marks,
    ).clamp(0.0, _tMax);
  }

  @override
  void didUpdateWidget(covariant _CapCutSpeedRuler oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dragging &&
        (oldWidget.speed != widget.speed ||
            oldWidget.selectMax != widget.selectMax ||
            oldWidget.marks.length != widget.marks.length)) {
      _t = _CapCutSpeedRuler.speedToT(
        widget.speed,
        widget.marks,
      ).clamp(0.0, _tMax);
    }
  }

  void _updateFromDx(double dx, double width, {required bool ended}) {
    // Thumb cannot pass selectable max (ruler may still paint beyond).
    final nx = (dx / width).clamp(0.0, _tMax);
    setState(() {
      _t = nx;
      _dragging = !ended;
    });
    final speed = _CapCutSpeedRuler.tToSpeed(
      nx,
      widget.marks,
    ).clamp(_ClipSpeedLimits.minSpeed, widget.selectMax);
    widget.onChanged(speed);
    if (ended) widget.onChangeEnd(speed);
  }

  String _label(double m) {
    if (m >= 10) return '${m.round()}x';
    if (m == m.roundToDouble()) return '${m.round()}x';
    return '${m}x';
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final marks = widget.marks;
    return Column(
      children: [
        SizedBox(
          height: 64,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              return Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) =>
                    _updateFromDx(e.localPosition.dx, w, ended: false),
                onPointerMove: (e) =>
                    _updateFromDx(e.localPosition.dx, w, ended: false),
                onPointerUp: (e) =>
                    _updateFromDx(e.localPosition.dx, w, ended: true),
                onPointerCancel: (_) {
                  final speed = _CapCutSpeedRuler.tToSpeed(
                    _t,
                    marks,
                  ).clamp(_ClipSpeedLimits.minSpeed, widget.selectMax);
                  setState(() => _dragging = false);
                  widget.onChangeEnd(speed);
                },
                child: CustomPaint(
                  size: Size(w, 64),
                  painter: _CapCutSpeedRulerPainter(
                    t: _t,
                    markCount: marks.length,
                    selectT: _tMax,
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            for (var i = 0; i < marks.length; i++)
              Expanded(
                child: Align(
                  alignment: i == 0
                      ? Alignment.centerLeft
                      : (i == marks.length - 1
                            ? Alignment.centerRight
                            : Alignment.center),
                  child: AppText(
                    _label(marks[i]),
                    style: TextStyle(
                      fontSize: 11,
                      color: marks[i] <= widget.selectMax + 1e-6
                          ? AppColors.textMuted
                          : AppColors.textMuted.withValues(alpha: 0.45),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _CapCutSpeedRulerPainter extends CustomPainter {
  _CapCutSpeedRulerPainter({
    required this.t,
    required this.markCount,
    required this.selectT,
  });

  final double t;
  final int markCount;
  final double selectT;

  @override
  void paint(Canvas canvas, Size size) {
    final tickPaint = Paint()
      ..color = const Color(0xFFB0B0B5)
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    final dimPaint = Paint()
      ..color = const Color(0xFFD0D0D5)
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;

    final majorCount = math.max(2, markCount);
    const subdivisions = 10;
    final totalTicks = (majorCount - 1) * subdivisions;

    for (var i = 0; i <= totalTicks; i++) {
      final xFrac = i / totalTicks;
      final x = size.width * xFrac;
      final isMajor = i % subdivisions == 0;
      final isMid = !isMajor && i % (subdivisions ~/ 2) == 0;
      final h = isMajor
          ? size.height * 0.78
          : (isMid ? size.height * 0.52 : size.height * 0.32);
      canvas.drawLine(
        Offset(x, (size.height - h) / 2),
        Offset(x, (size.height + h) / 2),
        xFrac <= selectT + 0.001 ? tickPaint : dimPaint,
      );
    }

    final thumbX = size.width * t.clamp(0.0, selectT);
    final cy = size.height / 2;
    canvas.drawCircle(
      Offset(thumbX, cy + 1),
      11,
      Paint()..color = Colors.black.withValues(alpha: 0.12),
    );
    canvas.drawCircle(
      Offset(thumbX, cy),
      10,
      Paint()..color = AppColors.primary,
    );
    canvas.drawCircle(
      Offset(thumbX, cy),
      10,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(covariant _CapCutSpeedRulerPainter oldDelegate) =>
      oldDelegate.t != t ||
      oldDelegate.markCount != markCount ||
      oldDelegate.selectT != selectT;
}

/// CapCut live FX overlay for video preview (screen-blend raster frames).
class _VideoLiveEffectOverlay extends StatefulWidget {
  const _VideoLiveEffectOverlay({
    super.key,
    required this.effect,
    required this.positionSec,
    required this.startSec,
    required this.endSec,
    this.onFramesReady,
  });

  final OverlayEffect effect;
  final double positionSec;
  final double startSec;
  final double endSec;
  final ValueChanged<String>? onFramesReady;

  @override
  State<_VideoLiveEffectOverlay> createState() =>
      _VideoLiveEffectOverlayState();
}

class _VideoLiveEffectOverlayState extends State<_VideoLiveEffectOverlay> {
  final List<ui.Image> _frames = [];
  int _loadGen = 0;
  int _frameIndex = 0;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadFrames(widget.effect));
  }

  @override
  void didUpdateWidget(covariant _VideoLiveEffectOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.effect.id != widget.effect.id) {
      unawaited(_loadFrames(widget.effect));
    } else {
      _syncFrame();
    }
  }

  @override
  void dispose() {
    _disposeFrames();
    super.dispose();
  }

  void _disposeFrames() {
    for (final f in _frames) {
      f.dispose();
    }
    _frames.clear();
    _ready = false;
  }

  Future<void> _loadFrames(OverlayEffect effect) async {
    final gen = ++_loadGen;
    _disposeFrames();
    if (mounted) setState(() {});
    final decoded = <ui.Image>[];
    try {
      // 900p cover extract — clear particles without heavy PNG-1080 wait.
      final (w, h) = EffectOverlayService.cappedSize(900, 1600, maxSide: 900);
      final files = await EffectOverlayService.previewFrames(
        effect: effect,
        width: w,
        height: h,
      );
      if (!mounted || gen != _loadGen) return;
      for (final file in files) {
        final bytes = await file.readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        try {
          final frame = await codec.getNextFrame();
          decoded.add(frame.image);
        } finally {
          codec.dispose();
        }
        if (!mounted || gen != _loadGen) return;
      }
      _frames.addAll(decoded);
      decoded.clear();
      setState(() => _ready = true);
      _syncFrame();
      widget.onFramesReady?.call(effect.id);
    } catch (_) {
      if (mounted && gen == _loadGen) setState(() => _ready = false);
    } finally {
      for (final frame in decoded) {
        frame.dispose();
      }
    }
  }

  void _syncFrame() {
    if (!_ready || _frames.isEmpty || !mounted) return;
    final t = widget.positionSec;
    final visible = t >= widget.startSec - 0.001 && t <= widget.endSec + 0.001;
    if (!visible) {
      if (_frameIndex != -1) setState(() => _frameIndex = -1);
      return;
    }
    final local = (t - widget.startSec).clamp(0.0, 36000.0);
    final idx =
        (local * EffectOverlayService.previewFps).floor() % _frames.length;
    if (idx != _frameIndex) setState(() => _frameIndex = idx);
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    if (!_ready || _frames.isEmpty || _frameIndex < 0) {
      return const SizedBox.shrink();
    }
    final image = _frames[_frameIndex.clamp(0, _frames.length - 1)];
    return IgnorePointer(
      child: CustomPaint(
        painter: _VideoScreenEffectPainter(
          image: image,
          blend: widget.effect.blend,
          useScreenBlend: widget.effect.usesGlowScreenBlend,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _VideoScreenEffectPainter extends CustomPainter {
  _VideoScreenEffectPainter({
    required this.image,
    required this.blend,
    this.useScreenBlend = false,
  });

  final ui.Image image;
  final OverlayBlendMode blend;
  final bool useScreenBlend;

  @override
  void paint(Canvas canvas, Size size) {
    paintImage(
      canvas: canvas,
      rect: Offset.zero & size,
      image: image,
      fit: BoxFit.cover,
      blendMode: useScreenBlend ? BlendMode.screen : BlendMode.srcOver,
      filterQuality: FilterQuality.high,
    );
  }

  @override
  bool shouldRepaint(covariant _VideoScreenEffectPainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.blend != blend ||
      oldDelegate.useScreenBlend != useScreenBlend;
}
