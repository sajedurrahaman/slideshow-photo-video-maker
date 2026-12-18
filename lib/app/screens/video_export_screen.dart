import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../ads/bottom_banner_ad.dart';
import '../ads/interstitial_ad_helper.dart';
import '../core/constants/app_constants.dart';
import '../core/responsive/app_responsive.dart';
import '../core/theme/app_theme.dart';
import '../services/rate_app_service.dart';
import '../services/video_export_service.dart';
import '../widgets/editTool_sheet.dart';

/// Resolution picker + encode for the video editor timeline.
class VideoExportScreen extends StatefulWidget {
  const VideoExportScreen({super.key, required this.request});

  final VideoExportRequest? request;

  @override
  State<VideoExportScreen> createState() => _VideoExportScreenState();
}

class _VideoExportScreenState extends State<VideoExportScreen> {
  ExportQuality _quality = ExportQuality.p720;
  bool _started = false;
  bool _exporting = false;
  double _progress = 0;
  String? _status;
  File? _output;
  VideoPlayerController? _preview;
  VideoPlayerController? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    InterstitialAdHelper.preload();
    unawaited(_openPreview());
  }

  Future<void> _openPreview() async {
    final clips = widget.request?.clips ?? const [];
    if (clips.isEmpty) return;
    final file = File(clips.first.path);
    if (!await file.exists()) return;
    final controller = VideoPlayerController.file(file);
    try {
      await controller.initialize();
      await controller.setVolume(0);
      final start = Duration(
        milliseconds: (clips.first.trimIn * 1000).round(),
      );
      await controller.seekTo(start);
      await controller.pause();
    } catch (_) {
      await controller.dispose();
      return;
    }
    if (!mounted) {
      await controller.dispose();
      return;
    }
    setState(() => _preview = controller);
  }

  @override
  void dispose() {
    _preview?.dispose();
    _result?.dispose();
    super.dispose();
  }

  void _close() {
    if (_exporting) VideoExportService.cancel();
    context.go('/home');
  }

  Future<void> _askForReviewAfterExport() async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    await RateAppService.promptAfterExportSuccess();
  }

  Future<void> _startExport() async {
    final request = widget.request;
    if (request == null || request.clips.isEmpty) {
      setState(() => _error = 'No video to export');
      return;
    }
    setState(() {
      _started = true;
      _exporting = true;
      _progress = 0;
      _status = 'Encoding video…';
      _error = null;
      _output = null;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(InterstitialAdHelper.showIfReady());
    });

    try {
      final file = await VideoExportService.export(
        request,
        _quality,
        onProgress: (progress) {
          if (!mounted || !_exporting) return;
          setState(() {
            _progress = progress;
            _status = tr('Encoding video… {0}%', [(progress * 100).toInt()]);
          });
        },
      );
      if (!mounted) return;
      if (file == null) {
        setState(() {
          _exporting = false;
          _started = false;
          _status = null;
        });
        return;
      }

      await _result?.dispose();
      final controller = VideoPlayerController.file(file);
      await controller.initialize();
      await controller.setLooping(true);
      await controller.play();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _result = controller;
        _output = file;
        _exporting = false;
        _progress = 1;
        _status = 'Saved to Studio';
      });
      unawaited(_askForReviewAfterExport());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _exporting = false;
        debugPrint('Export failed: $e');
        _error = 'Could not export. Please try again.';
        _status = null;
      });
    }
  }

  Widget _previewBox() {
    final ratio = (widget.request?.aspectRatio ?? 0) <= 0.01
        ? 9 / 16
        : widget.request!.aspectRatio;
    final player = _preview;
    final ready = player != null && player.value.isInitialized;
    return Center(
      child: AspectRatio(
        aspectRatio: ratio,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppResponsive.of(context).r(2)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Colors.black),
              if (ready) VideoPlayer(player),
              const Center(
                child: Icon(
                  Icons.play_circle_outline_outlined,
                  color: Colors.white70,
                  size: 64,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final rs = AppResponsive.of(context);
    if (widget.request == null) {
      return Scaffold(
        appBar: AppBar(
          title: const AppText('Export'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: _close,
          ),
        ),
        body: const Center(child: AppText('Nothing to export')),
      );
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _close();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          title: const AppText('Export'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: _close,
          ),
        ),
        body: Column(
          children: [
            Expanded(
              child: ResponsiveBody(
                child: Padding(
                  padding: EdgeInsets.all(rs.w(20)),
                  child: Column(
                    children: [
                      if (!_started) ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: AppText(
                            'Resolution',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: rs.sp(15),
                            ),
                          ),
                        ),
                        SizedBox(height: rs.h(12)),
                        Row(
                          children: [
                            for (final q in ExportQuality.values) ...[
                              Expanded(
                                child: GestureDetector(
                                  onTap: () => setState(() => _quality = q),
                                  child: PrimarySelectedFill(
                                    selected: _quality == q,
                                    borderRadius: rs.r(12),
                                    unselectedColor: AppColors.surfaceAlt,
                                    padding: EdgeInsets.symmetric(
                                      vertical: rs.h(14),
                                    ),
                                    child: AppText(
                                      q.label,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: rs.sp(14),
                                        color: _quality == q
                                            ? Colors.white
                                            : AppColors.textDark,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (q != ExportQuality.p1080)
                                SizedBox(width: rs.w(10)),
                            ],
                          ],
                        ),
                        Expanded(child: _previewBox()),
                        SizedBox(height: rs.h(16)),
                        SizedBox(
                          width: double.infinity,
                          height: rs.h(48),
                          child: PrimaryGradientButton(
                            label: 'Start Export',
                            onPressed: _startExport,
                          ),
                        ),
                      ] else ...[
                        Expanded(
                          child: Center(
                            child: _result != null &&
                                    _result!.value.isInitialized
                                ? AspectRatio(
                                    aspectRatio: _result!.value.aspectRatio,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: VideoPlayer(_result!),
                                    ),
                                  )
                                : Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (_exporting) ...[
                                        SizedBox(
                                          width: 72,
                                          height: 72,
                                          child: CircularProgressIndicator(
                                            value: _progress > 0
                                                ? _progress
                                                : null,
                                            color: AppColors.primary,
                                            strokeWidth: 6,
                                          ),
                                        ),
                                        const SizedBox(height: 16),
                                        AppText(
                                          _status ?? 'Working…',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ] else if (_error != null) ...[
                                        const Icon(
                                          Icons.error_outline,
                                          size: 48,
                                          color: AppColors.danger,
                                        ),
                                        const SizedBox(height: 12),
                                        AppText(
                                          _error!,
                                          textAlign: TextAlign.center,
                                        ),
                                        const SizedBox(height: 16),
                                        PrimaryGradientButton(
                                          label: 'Retry',
                                          onPressed: _startExport,
                                          height: 40,
                                          borderRadius: 8,
                                          fontSize: 14,
                                        ),
                                      ],
                                    ],
                                  ),
                          ),
                        ),
                        if (_output != null) ...[
                          AppText(
                            _status ?? 'Saved to Studio',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _output!.path.split('/').last,
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () {
                                    SharePlus.instance.share(
                                      ShareParams(
                                        files: [XFile(_output!.path)],
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.share_outlined),
                                  label: const AppText('Share'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TealPillButton(
                                  label: 'Studio',
                                  onPressed: () {
                                    final router = GoRouter.of(context);
                                    router.go('/home');
                                    WidgetsBinding.instance
                                        .addPostFrameCallback((_) {
                                      router.push('/creations');
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const BottomBannerAd(),
            SizedBox(height: MediaQuery.paddingOf(context).bottom),
          ],
        ),
      ),
    );
  }
}
