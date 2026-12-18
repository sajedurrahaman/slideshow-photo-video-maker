import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../models/models.dart';
import '../services/effect_overlay_service.dart';
import '../services/effects_catalog_api.dart';
import '../services/transition_catalog_api.dart';
import 'editTool_sheet.dart';
import 'effects_grid.dart';

final localTransitions = [
  for (final (key, name) in const [
    ('hearts', 'Heart Confetti'),
    ('flare', 'Star Tunnel'),
    ('flash', 'Laser Split'),
    ('gold', 'Gold Spiral'),
    ('iris', 'Violet Iris'),
  ])
    OverlayEffect(
      id: 'cut_$key',
      name: name,
      assetPath: 'assets/video_transitions/$key.webm',
      thumbPath: 'assets/video_transitions/$key.jpg',
    ),
];

class CutVideo {
  const CutVideo(this.effect, this.frames);
  final OverlayEffect effect;
  final List<FileImage> frames;

  /// The extracted preview keeps the source effect's frame cadence. This is
  /// the default duration shown when the effect is first selected.
  static const framesPerSecond = 30;
  double get nativeSeconds => frames.length / framesPerSecond;

  static Future<CutVideo> prepare(OverlayEffect effect) async {
    effect = await EffectsCatalogApi.ensureLocalFiles(effect);
    final size = effect.isRemote || effect.transitionMatteAsset != null
        ? 512
        : 360;
    final files = await EffectOverlayService.previewFrames(
      effect: effect,
      width: size,
      height: size,
      fps: framesPerSecond,
    );
    if (files.isEmpty) throw StateError('Empty transition');
    return CutVideo(effect, files.map(FileImage.new).toList());
  }
}

typedef CutTransition = ({CutVideo? video, double seconds});

/// Transition timing is intentionally kept in the same range as the mobile
/// editor control: long enough to read, but short enough to avoid a sluggish
/// cut. Keep these bounds shared by the picker and the editor state.
const cutTransitionMinSeconds = 0.5;
const cutTransitionMaxSeconds = 1.4;

class CutMarker extends StatelessWidget {
  const CutMarker({super.key, required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: Material(
          elevation: 2,
          color: selected ? AppColors.primary : Colors.white,
          borderRadius: BorderRadius.circular(5),
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: CustomPaint(
              size: const Size(14, 14),
              painter: _JoinPainter(
                selected ? Colors.white : AppColors.textDark,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _JoinPainter extends CustomPainter {
  const _JoinPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(1, 2)
      ..lineTo(13, 12)
      ..lineTo(13, 2)
      ..lineTo(1, 12)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(_JoinPainter old) => color != old.color;
}

class TransitionSheet extends StatefulWidget {
  const TransitionSheet({
    super.key,
    required this.value,
    required this.maxSeconds,
    required this.applyAll,
    required this.onApplyAll,
    required this.onChange,
    required this.onPreview,
    required this.onClose,
    required this.onConfirm,
  });

  final CutTransition value;
  final double maxSeconds;
  final bool applyAll;
  final ValueChanged<bool> onApplyAll;
  final ValueChanged<CutTransition> onChange;
  final VoidCallback onPreview;
  final VoidCallback onClose;
  final VoidCallback onConfirm;

  @override
  State<TransitionSheet> createState() => _TransitionSheetState();
}

class _TransitionSheetState extends State<TransitionSheet> {
  String? _loading;
  int _request = 0;

  Future<void> _select(OverlayEffect? effect) async {
    final request = ++_request;
    setState(() => _loading = effect?.id);
    if (effect != null && effect.id == widget.value.video?.effect.id) {
      setState(() => _loading = null);
      widget.onPreview();
      return;
    }
    try {
      CutVideo? video;
      if (effect != null) {
        video = await CutVideo.prepare(effect);
        if (!mounted || request != _request) return;
        // Warm the bounded Flutter image cache before starting the cut.
        for (final frame in video.frames) {
          if (!mounted || request != _request) return;
          Object? failure;
          await precacheImage(
            frame,
            context,
            onError: (error, _) => failure = error,
          );
          if (failure != null) throw failure!;
        }
      }
      if (!mounted || request != _request) return;
      final seconds = video == null
          ? widget.value.seconds
          : ((video.nativeSeconds * 10).round() / 10).clamp(
              cutTransitionMinSeconds,
              widget.maxSeconds,
            );
      widget.onChange((video: video, seconds: seconds));
      widget.onPreview();
    } catch (_) {
      if (mounted && request == _request) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: AppText(
              'Could not prepare {0}. Try again.',
              arguments: [tr(effect?.name ?? 'Transition')],
            ),
          ),
        );
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final value = widget.value;
    return ColoredBox(
      color: Colors.white,
      child: Column(
        children: [
          SizedBox(
            height: 44,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 38,
                    minHeight: 38,
                  ),
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close),
                ),
                const Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SheetTitle('Transition'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: GestureDetector(
                        onTap: () => widget.onApplyAll(!widget.applyAll),
                        behavior: HitTestBehavior.opaque,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              widget.applyAll
                                  ? Icons.check_box
                                  : Icons.check_box_outline_blank,
                              size: 18,
                              color: widget.applyAll
                                  ? AppColors.primary
                                  : AppColors.textDark,
                            ),
                            const SizedBox(width: 4),
                            const AppText(
                              'Apply to all',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: AppColors.textDark,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 38,
                    minHeight: 38,
                  ),
                  onPressed: _loading == null ? widget.onConfirm : null,
                  icon: const Icon(Icons.check),
                  color: AppColors.primary,
                ),
              ],
            ),
          ),
          Expanded(
            child: EffectsGrid(
              effects: [...localTransitions, ...TransitionCatalogApi.remote],
              selectedId: value.video?.effect.id,
              downloadingId: _loading,
              onSelect: _select,
              onClear: () => _select(null),
            ),
          ),
          SizedBox(
            height: 42,
            child: Row(
              children: [
                const SizedBox(width: 16),
                const AppText('{0}s', arguments: ['0.5']),
                Expanded(
                  child: Slider(
                    min: math.min(cutTransitionMinSeconds, widget.maxSeconds),
                    max: widget.maxSeconds,
                    divisions: math.max(
                      1,
                      ((widget.maxSeconds -
                                  math.min(
                                    cutTransitionMinSeconds,
                                    widget.maxSeconds,
                                  )) *
                              10)
                          .round(),
                    ),
                    value: value.seconds.clamp(
                      math.min(cutTransitionMinSeconds, widget.maxSeconds),
                      widget.maxSeconds,
                    ),
                    activeColor: AppColors.primary,
                    onChanged: value.video == null || _loading != null
                        ? null
                        : (seconds) => widget.onChange((
                            video: value.video,
                            seconds: seconds,
                          )),
                    onChangeEnd: (_) => widget.onPreview(),
                  ),
                ),
                SizedBox(
                  width: 48,
                  child: AppText(
                    '{0}s',
                    arguments: [value.seconds.toStringAsFixed(1)],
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

/// Animate toward the cut on the outgoing clip and away on the incoming one.
/// Correct drift on player updates and paint exact positions while scrubbing.
class CutOverlay extends StatefulWidget {
  const CutOverlay({
    super.key,
    required this.video,
    required this.progress,
    required this.playing,
    required this.duration,
    this.adjacentFrame,
    this.showOutside = false,
  });

  final CutVideo video;
  final double progress;
  final bool playing;
  final Duration duration;
  final ImageProvider? adjacentFrame;
  final bool showOutside;

  @override
  State<CutOverlay> createState() => _CutOverlayState();
}

class _CutOverlayState extends State<CutOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController clock = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(CutOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing ||
        (oldWidget.progress != widget.progress &&
            (!widget.playing || (clock.value - widget.progress).abs() > .12)) ||
        oldWidget.video != widget.video ||
        oldWidget.duration != widget.duration) {
      _sync();
    }
  }

  void _sync() {
    clock.duration = widget.duration;
    clock.value = widget.progress;
    if (widget.playing) clock.forward();
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: clock,
      builder: (context, _) {
        final frames = widget.video.frames;
        final progress = clock.value;
        final index = math.min(
          (progress * frames.length).floor(),
          frames.length - 1,
        );
        final opacity =
            widget.video.effect.isRemote ||
                widget.video.effect.transitionMatteAsset != null
            ? 1.0
            : (math.min(progress, 1 - progress) * 5).clamp(0.0, 1.0);
        final overlay = Opacity(
          opacity: opacity,
          child: Image(
            image: frames[index],
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.expand(),
          ),
        );
        final adjacent = widget.adjacentFrame;
        if (adjacent == null) return overlay;
        return Stack(
          fit: StackFit.expand,
          children: [
            ClipPath(
              clipper: _PaperReveal(
                index / math.max(1, frames.length - 1),
                widget.showOutside,
              ),
              child: ColoredBox(
                color: Colors.black,
                child: Image(image: adjacent, fit: BoxFit.contain),
              ),
            ),
            overlay,
          ],
        );
      },
    ),
  );
}

class _PaperReveal extends CustomClipper<Path> {
  const _PaperReveal(this.progress, this.outside);
  final double progress;
  final bool outside;

  @override
  Path getClip(Size size) {
    final rect = Offset.zero & size;
    final scale = math.max(size.width, size.height);
    final radius =
        (.80 * math.pow(progress, 2.45) + .026 * (progress / .13).clamp(0, 1)) *
        scale;
    final path = Path()..fillType = PathFillType.evenOdd;
    if (outside) path.addRect(rect);
    return path..addOval(Rect.fromCircle(center: rect.center, radius: radius));
  }

  @override
  bool shouldReclip(_PaperReveal old) =>
      old.progress != progress || old.outside != outside;
}
