import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../ads/bottom_banner_ad.dart';
import '../core/responsive/app_responsive.dart';
import '../core/theme/app_theme.dart';
import '../services/export_service.dart';

class MyCreationScreen extends StatefulWidget {
  const MyCreationScreen({super.key});

  @override
  State<MyCreationScreen> createState() => _MyCreationScreenState();
}

class _MyCreationScreenState extends State<MyCreationScreen> {
  List<File> _files = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final files = await ExportService.listCreations();
    if (!mounted) return;
    setState(() {
      _files = files;
      _loading = false;
    });
  }

  Future<void> _delete(File file) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const AppText('Delete video?'),
        content: Text(p.basename(file.path)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const AppText('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const AppText('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (await file.exists()) await file.delete();
    final thumb = ExportService.thumbnailFileFor(file);
    if (await thumb.exists()) await thumb.delete();
    await _load();
  }

  Future<void> _play(File file) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => _PlayerPage(file: file)),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final rs = AppResponsive.of(context);
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const AppText('Studio'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/home');
            }
          },
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ResponsiveBody(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _files.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.video_library_outlined,
                            size: rs.r(56),
                            color: AppColors.textMuted,
                          ),
                          SizedBox(height: rs.h(12)),
                          AppText(
                            'No creations yet',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: rs.sp(16),
                              color: AppColors.textDark,
                            ),
                          ),
                          SizedBox(height: rs.h(4)),
                          AppText(
                            'Export a slideshow to see it here',
                            style: TextStyle(
                              fontSize: rs.sp(13),
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    )
                  : GridView.builder(
                      padding: EdgeInsets.all(rs.w(14)),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: rs.gridCrossAxisCount(
                          phone: 2,
                          tablet: 3,
                          largeTablet: 4,
                        ),
                        mainAxisSpacing: rs.h(12),
                        crossAxisSpacing: rs.w(12),
                        childAspectRatio: 0.78,
                      ),
                      itemCount: _files.length,
                      itemBuilder: (context, index) {
                        final file = _files[index];
                        final name = p.basename(file.path);
                        final modified = file.lastModifiedSync();
                        return Material(
                          color: AppColors.surfaceAlt,
                          borderRadius: BorderRadius.circular(rs.r(14)),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(rs.r(14)),
                            onTap: () => _play(file),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.vertical(
                                      top: Radius.circular(rs.r(14)),
                                    ),
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        ColoredBox(
                                          color: Colors.black87,
                                          child: _VideoThumb(video: file),
                                        ),
                                        Center(
                                          child: Icon(
                                            Icons.play_circle_filled,
                                            color: Colors.white70,
                                            size: rs.r(42),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    rs.w(10),
                                    rs.h(8),
                                    rs.w(4),
                                    rs.h(8),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 12,
                                              ),
                                            ),
                                            Text(
                                              MaterialLocalizations.of(context).formatCompactDate(modified),
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color: AppColors.textMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      PopupMenuButton<String>(
                                        onSelected: (v) async {
                                          if (v == 'share') {
                                            await SharePlus.instance.share(
                                              ShareParams(
                                                files: [XFile(file.path)],
                                              ),
                                            );
                                          } else if (v == 'delete') {
                                            await _delete(file);
                                          }
                                        },
                                        itemBuilder: (_) => const [
                                          PopupMenuItem(
                                            value: 'share',
                                            child: AppText('Share'),
                                          ),
                                          PopupMenuItem(
                                            value: 'delete',
                                            child: AppText('Delete'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
          const BottomBannerAd(),
          SizedBox(height: MediaQuery.paddingOf(context).bottom),
        ],
      ),
    );
  }
}

/// Shows a cached first-frame thumb for an exported Studio video.
class _VideoThumb extends StatefulWidget {
  const _VideoThumb({required this.video});

  final File video;

  @override
  State<_VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<_VideoThumb> {
  File? _thumb;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_resolve());
  }

  @override
  void didUpdateWidget(covariant _VideoThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.video.path != widget.video.path) {
      _thumb = null;
      _failed = false;
      unawaited(_resolve());
    }
  }

  Future<void> _resolve() async {
    final cached = ExportService.thumbnailFileFor(widget.video);
    if (await cached.exists() && await cached.length() > 0) {
      if (!mounted) return;
      setState(() => _thumb = cached);
      return;
    }

    // Generate + cache first frame with FFmpeg (already in the project).
    final viaFfmpeg = await ExportService.ensureCreationThumbnail(widget.video);
    if (viaFfmpeg != null && await viaFfmpeg.exists()) {
      if (!mounted) return;
      setState(() => _thumb = viaFfmpeg);
      return;
    }

    if (!mounted) return;
    setState(() => _failed = true);
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final thumb = _thumb;
    if (thumb != null) {
      return Image.file(
        thumb,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    if (_failed) return const SizedBox.shrink();
    return const Center(
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54),
      ),
    );
  }
}

class _PlayerPage extends StatefulWidget {
  const _PlayerPage({required this.file});
  final File file;

  @override
  State<_PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<_PlayerPage> {
  late final VideoPlayerController _controller;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(widget.file)
      ..initialize().then((_) {
        if (!mounted) return;
        setState(() => _ready = true);
        _controller
          ..setLooping(true)
          ..play();
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(p.basename(widget.file.path)),
      ),
      body: Center(
        child: !_ready
            ? const CircularProgressIndicator(color: Colors.white)
            : AspectRatio(
                aspectRatio: _controller.value.aspectRatio,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    VideoPlayer(_controller),
                    IconButton(
                      iconSize: 56,
                      color: Colors.white,
                      onPressed: () {
                        setState(() {
                          if (_controller.value.isPlaying) {
                            _controller.pause();
                          } else {
                            _controller.play();
                          }
                        });
                      },
                      icon: Icon(
                        _controller.value.isPlaying
                            ? Icons.pause_circle_filled
                            : Icons.play_circle_filled,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
