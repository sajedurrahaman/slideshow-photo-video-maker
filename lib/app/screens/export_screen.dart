import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../ads/bottom_banner_ad.dart';
import '../ads/interstitial_ad_helper.dart';
import '../core/constants/app_constants.dart';
import '../core/responsive/app_responsive.dart';
import '../core/theme/app_theme.dart';
import '../services/export_service.dart';
import '../services/rate_app_service.dart';
import '../services/slideshow_project.dart';
import '../widgets/editTool_sheet.dart';

class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key});

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  bool _started = false;
  bool _exporting = false;
  double _progress = 0;
  String? _status;
  File? _output;
  VideoPlayerController? _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Warm interstitial so Start Export can show it immediately.
    InterstitialAdHelper.preload();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _cancelAndLeave() {
    context.read<SlideshowProject>().cancelExport();
    context.go('/home');
  }

  Future<void> _askForReviewAfterExport() async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    await RateAppService.promptAfterExportSuccess();
  }

  /// Pre-export preview: first picked photo + static pause (not interactive).
  Widget _exportPreviewThumb(SlideshowProject project) {
    final rs = AppResponsive.of(context);
    final (ow, oh) = project.outputSize;
    final aspect = ow / oh;
    final firstPath = project.photos.isNotEmpty
        ? project.photos.first.path
        : null;
    final file = firstPath != null ? File(firstPath) : null;
    final hasFile = file != null && file.existsSync();

    return Center(
      child: AspectRatio(
        aspectRatio: aspect,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(rs.r(2)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: Colors.black),
              if (hasFile)
                Image.file(
                  file,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const ColoredBox(
                    color: Color(0xFF263238),
                    child: Center(
                      child: Icon(
                        Icons.image_outlined,
                        color: Colors.white54,
                        size: 48,
                      ),
                    ),
                  ),
                )
              else
                const ColoredBox(
                  color: Color(0xFF263238),
                  child: Center(
                    child: Icon(
                      Icons.image_outlined,
                      color: Colors.white54,
                      size: 48,
                    ),
                  ),
                ),
              // Static pause — visual only (export not playing yet).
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

  Future<void> _startExport() async {
    final project = context.read<SlideshowProject>();
    setState(() {
      _started = true;
      _exporting = true;
      _progress = 0;
      _status = 'Rendering frames…';
      _error = null;
      _output = null;
    });

    // Let "Rendering frames…" paint first, then show interstitial on top.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(InterstitialAdHelper.showIfReady());
    });

    try {
      // Always regenerate so quality/ratio/overlays are baked in.
      final baked = await project.generatePreviewFrames(
        onProgress: (p) {
          if (!mounted) return;
          setState(() {
            _progress = p * 0.7;
            _status = tr('Rendering frames… {0}%', [(_progress * 100).toInt()]);
          });
        },
      );

      if (!mounted) return;
      // Close/X cancelled bake — stop here (no encode, no sticky Exporting UI).
      if (!baked) {
        setState(() {
          _exporting = false;
          _status = null;
        });
        return;
      }

      setState(() {
        _progress = 0.75;
        _status = 'Encoding video…';
      });

      final file = await ExportService.export(project);
      if (!mounted) return;

      await _controller?.dispose();
      final controller = VideoPlayerController.file(file);
      await controller.initialize();
      await controller.setLooping(true);
      await controller.play();

      setState(() {
        _controller = controller;
        _output = file;
        _exporting = false;
        _progress = 1;
        _status = 'Saved to Studio';
      });

      // Success screen first, then native in-app review (like other apps).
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

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final project = context.watch<SlideshowProject>();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _cancelAndLeave();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          title: const AppText('Export'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: _cancelAndLeave,
          ),
        ),
        body: Column(
          children: [
            Expanded(
              child: ResponsiveBody(
                child: Padding(
                  padding: EdgeInsets.all(AppResponsive.of(context).w(20)),
                  child: Column(
                    children: [
                      if (!_started) ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: AppText(
                            'Resolution',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: AppResponsive.of(context).sp(15),
                            ),
                          ),
                        ),
                        SizedBox(height: AppResponsive.of(context).h(12)),
                        Row(
                          children: [
                            for (final q in ExportQuality.values) ...[
                              Expanded(
                                child: GestureDetector(
                                  onTap: () => project.setExportQuality(q),
                                  child: PrimarySelectedFill(
                                    selected: project.exportQuality == q,
                                    borderRadius: AppResponsive.of(context)
                                        .r(12),
                                    unselectedColor: AppColors.surfaceAlt,
                                    padding: EdgeInsets.symmetric(
                                      vertical: AppResponsive.of(context).h(14),
                                    ),
                                    child: AppText(
                                      q.label,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: AppResponsive.of(context)
                                            .sp(14),
                                        color: project.exportQuality == q
                                            ? Colors.white
                                            : AppColors.textDark,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (q != ExportQuality.p1080)
                                SizedBox(
                                  width: AppResponsive.of(context).w(10),
                                ),
                            ],
                          ],
                        ),

                        Expanded( child: _exportPreviewThumb(project)),
                        SizedBox(height: AppResponsive.of(context).h(16)),
                        SizedBox(
                          width: double.infinity,
                          height: AppResponsive.of(context).h(48),
                          child: PrimaryGradientButton(
                            label: 'Start Export',
                            onPressed: _startExport,
                          ),
                        ),
                      ] else ...[
                        Expanded(
                          child: Center(
                            child:
                                _controller != null &&
                                    _controller!.value.isInitialized
                                ? AspectRatio(
                                    aspectRatio: _controller!.value.aspectRatio,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: VideoPlayer(_controller!),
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
                                  // Same /creations as Home; keep Home under
                                  // stack so Studio Back returns to Home.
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
