import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'video_filter_catalog.dart';

import '../core/theme/app_theme.dart';
import '../models/video_grade.dart';

class VideoFilterSheet extends StatefulWidget {
  const VideoFilterSheet({
    super.key,
    required this.grade,
    required this.framePath,
    required this.onChanged,
    required this.onCancel,
    required this.onConfirm,
    this.expanded = false,
    this.onExpand,
  });

  final bool expanded;
  final VoidCallback? onExpand;
  final VideoGrade grade;
  final String? framePath;
  final ValueChanged<VideoGrade> onChanged;
  final VoidCallback onCancel, onConfirm;

  @override
  State<VideoFilterSheet> createState() => _VideoFilterSheetState();
}

class _VideoFilterSheetState extends State<VideoFilterSheet> {
  bool adjusting = false;

  Widget _tab(String label, bool adjust) {
    final selected = adjusting == adjust;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: () {
          FocusScope.of(context).unfocus();
          setState(() => adjusting = adjust);
        },
        child: SizedBox(
          width: 72,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? AppColors.primaryDark
                          : AppColors.textDark,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  width: 28,
                  height: 2,
                  decoration: BoxDecoration(
                    gradient: selected ? AppColors.primaryGradient : null,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 3,
          activeTrackColor: AppColors.primaryDark,
          inactiveTrackColor: const Color(0xffdfe6ed),
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
          thumbColor: AppColors.primaryDark,
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
          tickMarkShape: SliderTickMarkShape.noTickMark,
        ),
        child: Column(
          children: [
            SizedBox(
              height: 36,
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Cancel',
                    onPressed: widget.onCancel,
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.close, size: 21),
                  ),
                  _tab('Filters', false),
                  _tab('Adjust', true),
                  const Spacer(),
                  if (widget.onExpand != null)
                    IconButton(
                      tooltip: widget.expanded ? 'Collapse' : 'Expand',
                      onPressed: widget.onExpand,
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        widget.expanded ? Icons.expand_more : Icons.expand_less,
                      ),
                    ),
                  IconButton(
                    tooltip: 'Apply',
                    onPressed: widget.onConfirm,
                    padding: EdgeInsets.zero,
                    icon: const Icon(
                      Icons.check,
                      size: 23,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: adjusting ? 1 : 0,
                children: [
                  VideoFilterCatalog(
                    grade: widget.grade,
                    framePath: widget.framePath,
                    onChanged: widget.onChanged,
                  ),
                  _Adjust(panel: widget),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Adjust extends StatefulWidget {
  const _Adjust({required this.panel});
  final VideoFilterSheet panel;
  @override
  State<_Adjust> createState() => _AdjustState();
}

class _AdjustState extends State<_Adjust> {
  static const extent = 72.0;
  final scroll = ScrollController();
  VideoAdjustment control = VideoAdjustment.brightness;
  bool smart = true;
  bool busy = false;
  VideoGrade get grade => widget.panel.grade;

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<FrameStats> _sample(String path) async {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 64,
      targetHeight: 64,
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        return FrameStats.fromRgba(data!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<void> _smart(VideoAdjustment item) async {
    final path = widget.panel.framePath;
    final messenger = ScaffoldMessenger.of(context);
    if (path == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Wait for the video thumbnail, then try again.'),
        ),
      );
      return;
    }
    setState(() => busy = true);
    try {
      FrameStats? target;
      if (item == VideoAdjustment.match) {
        final file = await FilePicker.platform.pickFiles(type: FileType.image);
        final reference = file?.files.single.path;
        if (reference == null) return;
        target = await _sample(reference);
      }
      final stats = await _sample(path);
      if (!mounted) return;
      setState(() => control = item);
      widget.panel.onChanged(
        grade.copyWith(source: stats, reference: target).adjust(item, 1),
      );
    } catch (_) {
      if (mounted) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'Could not read the image. Try another frame or photo.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _choose(VideoAdjustment item) {
    if (item.smart) {
      _smart(item);
      return;
    }
    setState(() => control = item);
    if ([
      VideoAdjustment.hsl,
      VideoAdjustment.graphs,
      VideoAdjustment.wheel,
    ].contains(item)) {
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.white,
        barrierColor: Colors.transparent,
        builder: (_) => _ColorEditor(
          item: item,
          initial: grade,
          onChanged: widget.panel.onChanged,
        ),
      );
    }
  }

  Widget _section(String name, bool first) {
    return InkWell(
      onTap: () {
        setState(() => smart = first);
        scroll.animateTo(
          first ? 0 : 3 * extent,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Center(
          child: Text(
            name,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: smart == first ? AppColors.textDark : AppColors.textMuted,
            ),
          ),
        ),
      ),
    );
  }

  Widget _button(VideoAdjustment item) {
    final selected = control == item;
    final color = selected ? AppColors.primaryDark : AppColors.textDark;
    final icon = switch (item) {
      VideoAdjustment.auto => Icons.auto_fix_high_outlined,
      VideoAdjustment.match => Icons.colorize_outlined,
      VideoAdjustment.correct => Icons.invert_colors_outlined,
      VideoAdjustment.brightness => Icons.wb_sunny_outlined,
      VideoAdjustment.contrast => Icons.contrast,
      VideoAdjustment.saturation => Icons.water_drop_outlined,
      VideoAdjustment.brilliance => Icons.brightness_7_outlined,
      VideoAdjustment.sharpen => Icons.change_history,
      VideoAdjustment.clarity => Icons.details,
      VideoAdjustment.hsl => Icons.palette_outlined,
      VideoAdjustment.graphs => Icons.show_chart,
      VideoAdjustment.wheel => Icons.color_lens_outlined,
      VideoAdjustment.highlights => Icons.brightness_high_outlined,
      VideoAdjustment.shadows => Icons.tonality_outlined,
      VideoAdjustment.whites => Icons.insert_chart_outlined,
      VideoAdjustment.blacks => Icons.bar_chart,
      VideoAdjustment.temp => Icons.thermostat,
      VideoAdjustment.hue => Icons.filter_vintage_outlined,
      VideoAdjustment.fade => Icons.gradient_outlined,
      VideoAdjustment.vignette => Icons.vignette_outlined,
      VideoAdjustment.grain => Icons.grain,
    };
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: busy ? null : () => _choose(item),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 43,
                  height: 43,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? AppColors.primarySoft : null,
                    border: Border.all(
                      color: selected ? color : AppColors.border,
                    ),
                  ),
                  child: Icon(icon, color: color, size: 21),
                ),
                const SizedBox(height: 5),
                SizedBox(
                  width: 70,
                  height: 26,
                  child: Text(
                    item.label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.15,
                      fontWeight: FontWeight.w500,
                      color: color,
                    ),
                  ),
                ),
                Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: grade.modified(item)
                        ? AppColors.primaryDark
                        : Colors.transparent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final signed = !control.positive;
    final amount = grade.value(control);
    final reset = TextButton.icon(
      onPressed: busy
          ? null
          : () {
              if (control.smart) {
                setState(() => control = VideoAdjustment.brightness);
              }
              widget.panel.onChanged(grade.resetAdjustments());
            },
      icon: const Icon(Icons.restart_alt, size: 19),
      label: const Text('Reset'),
      style: TextButton.styleFrom(
        foregroundColor: AppColors.textDark,
        textStyle: const TextStyle(fontSize: 12),
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxHeight < 175;
        return Column(
          children: [
            SizedBox(
              height: 34,
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _section('Smart', true),
                            _section('Customize', false),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (busy)
                    const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  if (compact) reset,
                ],
              ),
            ),
            Expanded(
              child: NotificationListener<ScrollUpdateNotification>(
                onNotification: (n) {
                  final first = n.metrics.pixels < extent * 2;
                  if (first != smart) setState(() => smart = first);
                  return false;
                },
                child: ListView.builder(
                  controller: scroll,
                  scrollDirection: Axis.horizontal,
                  itemCount: VideoAdjustment.values.length,
                  itemExtent: extent,
                  itemBuilder: (_, i) => _button(VideoAdjustment.values[i]),
                ),
              ),
            ),
            SizedBox(
              height: 34,
              child:
                  [
                    VideoAdjustment.hsl,
                    VideoAdjustment.graphs,
                    VideoAdjustment.wheel,
                  ].contains(control)
                  ? TextButton(
                      onPressed: () => _choose(control),
                      child: Text('Edit ${control.label}'),
                    )
                  : Row(
                      children: [
                        const SizedBox(width: 38),
                        Expanded(
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              if (signed)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      const SizedBox(
                                        height: 3,
                                        width: double.infinity,
                                        child: ColoredBox(
                                          color: AppColors.border,
                                        ),
                                      ),
                                      FractionallySizedBox(
                                        widthFactor: amount.abs() / 2,
                                        child: FractionalTranslation(
                                          translation: Offset(
                                            amount.sign / 2,
                                            0,
                                          ),
                                          child: const SizedBox(
                                            height: 3,
                                            child: ColoredBox(
                                              color: AppColors.primaryDark,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(
                                        width: 1,
                                        height: 11,
                                        child: ColoredBox(
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              Slider(
                                key: ValueKey(control),
                                min: signed ? -1 : 0,
                                value: amount,
                                divisions: signed ? 200 : 100,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                activeColor: signed ? Colors.transparent : null,
                                inactiveColor: signed
                                    ? Colors.transparent
                                    : null,
                                thumbColor: AppColors.primaryDark,
                                onChanged: busy
                                    ? null
                                    : (v) => widget.panel.onChanged(
                                        grade.adjust(control, v),
                                      ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 38,
                          child: Text(
                            '${(amount * 100).round()}',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                    ),
            ),
            if (!compact)
              SizedBox(
                height: 36,
                child: Align(alignment: Alignment.centerLeft, child: reset),
              ),
          ],
        );
      },
    );
  }
}

class _ColorEditor extends StatefulWidget {
  const _ColorEditor({
    required this.item,
    required this.initial,
    required this.onChanged,
  });
  final VideoAdjustment item;
  final VideoGrade initial;
  final ValueChanged<VideoGrade> onChanged;
  @override
  State<_ColorEditor> createState() => _ColorEditorState();
}

class _ColorEditorState extends State<_ColorEditor> {
  late VideoGrade grade = widget.initial;
  void update(VideoGrade next) {
    setState(() => grade = next);
    widget.onChanged(grade);
  }

  Widget _hsl() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final item in [
        VideoAdjustment.hue,
        VideoAdjustment.saturation,
        VideoAdjustment.hsl,
      ])
        Row(
          children: [
            SizedBox(
              width: 84,
              child: Text(
                item == VideoAdjustment.hsl ? 'Lightness' : item.label,
                style: const TextStyle(fontSize: 12),
              ),
            ),
            Expanded(
              child: Slider(
                value: grade.value(item),
                min: -1,
                divisions: 200,
                onChanged: (v) => update(grade.adjust(item, v)),
              ),
            ),
            SizedBox(
              width: 35,
              child: Text(
                '${(grade.value(item) * 100).round()}',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
    ],
  );

  Widget _pad(bool wheel) {
    const size = 152.0;
    void change(Offset position) {
      if (wheel) {
        final point = position / (size / 2) - const Offset(1, 1);
        update(grade.copyWith(wheel: point / math.max(1.0, point.distance)));
      } else {
        final i = (position.dx * 4 / size).round().clamp(1, 3);
        final x = i / 4;
        final y = (1 - position.dy / size).clamp(0.0, 1.0);
        final value = ((y - x) / (.55 * (y > x ? 1 - x : x))).clamp(-1.0, 1.0);
        update(grade.copyWith(curve: [...grade.curve]..[i - 1] = value));
      }
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanDown: (d) => change(d.localPosition),
      onPanUpdate: (d) => change(d.localPosition),
      child: CustomPaint(
        size: const Size.square(size),
        painter: _ColorPad(grade, wheel),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    item.label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => update(switch (item) {
                      VideoAdjustment.graphs => grade.copyWith(
                        curve: const [0, 0, 0],
                      ),
                      VideoAdjustment.wheel => grade.copyWith(
                        wheel: Offset.zero,
                      ),
                      _ =>
                        grade
                            .adjust(VideoAdjustment.hue, 0)
                            .adjust(VideoAdjustment.saturation, 0)
                            .adjust(VideoAdjustment.hsl, 0),
                    }),
                    child: const Text('Reset'),
                  ),
                  IconButton(
                    tooltip: 'Done',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.check),
                  ),
                ],
              ),
              if (item == VideoAdjustment.hsl)
                _hsl()
              else
                _pad(item == VideoAdjustment.wheel),
            ],
          ),
        ),
      ),
    );
  }
}

class _ColorPad extends CustomPainter {
  const _ColorPad(this.grade, this.wheel);
  final VideoGrade grade;
  final bool wheel;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = rect.center;
    final paint = Paint();
    if (wheel) {
      canvas.drawCircle(
        center,
        center.dx,
        paint
          ..shader = const SweepGradient(
            colors: [
              Color(0xffff0000),
              Color(0xffffff00),
              Color(0xff00ff00),
              Color(0xff00ffff),
              Color(0xff0000ff),
              Color(0xffff00ff),
              Color(0xffff0000),
            ],
          ).createShader(rect),
      );
      canvas.drawCircle(
        center,
        center.dx,
        paint
          ..shader = const RadialGradient(
            colors: [Colors.white, Color(0x00ffffff)],
          ).createShader(rect),
      );
      paint.shader = null;
      final cursor = center + grade.wheel * center.dx;
      canvas.drawCircle(cursor, 6, paint..color = Colors.black);
      canvas.drawCircle(cursor, 4, paint..color = Colors.white);
      return;
    }
    canvas.drawRect(rect, paint..color = AppColors.surfaceAlt);
    for (var i = 0; i <= 4; i++) {
      final p = size.width * i / 4;
      canvas.drawLine(
        Offset(0, p),
        Offset(size.width, p),
        paint..color = AppColors.border,
      );
      canvas.drawLine(Offset(p, 0), Offset(p, size.height), paint);
    }
    final graph = Path()..moveTo(0, size.height);
    for (var i = 1; i <= 3; i++) {
      final x = i / 4;
      final amount = grade.curve[i - 1];
      final y = x + amount * .55 * (amount > 0 ? 1 - x : x);
      final point = Offset(x * size.width, (1 - y) * size.height);
      graph.lineTo(point.dx, point.dy);
      canvas.drawCircle(point, 5, paint..color = AppColors.primaryDark);
    }
    graph.lineTo(size.width, 0);
    canvas.drawPath(
      graph,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_ColorPad old) => old.grade != grade || old.wheel != wheel;
}
