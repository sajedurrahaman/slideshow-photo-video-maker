import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../core/responsive/app_responsive.dart';
import '../core/theme/app_theme.dart';
import '../models/models.dart';
import '../services/slideshow_project.dart';
import '../widgets/editTool_sheet.dart';

class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key});

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final AudioPlayer _player = AudioPlayer();
  String? _playingPath;
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabs = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabs.dispose();
    _player.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_player.pause());
      if (mounted && _playingPath != null) {
        setState(() => _playingPath = null);
      }
    }
  }

  Future<void> _preview(MusicTrack track) async {
    try {
      if (_playingPath == track.path && _player.playing) {
        await _player.stop();
        setState(() => _playingPath = null);
        return;
      }
      if (track.isAsset) {
        await _player.setAsset(track.path);
      } else {
        await _player.setFilePath(track.path);
      }
      await _player.setVolume((track.volume / 100).clamp(0.0, 1.0));
      await _player.play();
      setState(() => _playingPath = track.path);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: const AppText('Could not play audio. Please try again.')),
      );
    }
  }

  Future<void> _pickDeviceMusic() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.audio,
      allowMultiple: false,
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;
    final track = MusicTrack(
      path: path,
      title: result.files.single.name,
    );
    if (!mounted) return;
    context.read<SlideshowProject>().setMusic(track);
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final project = context.watch<SlideshowProject>();
    final selected = project.music;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const AppText('Library'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TealPillButton(
              label: 'Done',
              onPressed: () => context.pop(),
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: AppColors.primaryEnd,
          unselectedLabelColor: AppColors.textMuted,
          indicator: const PrimaryGradientTabIndicator(),
          indicatorSize: TabBarIndicatorSize.label,
          tabs: const [
            Tab(child: AppText('Popular')),
            Tab(child: AppText('My Music')),
          ],
        ),
      ),
      body: ResponsiveBody(
        child: Column(
        children: [
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                ListView(
                  padding: EdgeInsets.fromLTRB(
                    AppResponsive.of(context).w(16),
                    AppResponsive.of(context).h(12),
                    AppResponsive.of(context).w(16),
                    AppResponsive.of(context).h(16),
                  ),
                  children: [
                    _MusicTile(
                      title: tr('No music'),
                      icon: Icons.music_off_outlined,
                      selected: selected == null,
                      onTap: () {
                        _player.stop();
                        project.setMusic(null);
                        setState(() => _playingPath = null);
                      },
                    ),
                    const SizedBox(height: 8),
                    ...MusicTrack.popular.map((track) {
                      final isSel = selected?.path == track.path;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _MusicTile(
                          title: track.title,
                          icon: Icons.library_music_outlined,
                          selected: isSel,
                          playing: _playingPath == track.path,
                          onTap: () => project.setMusic(track),
                          onPlay: () => _preview(track),
                        ),
                      );
                    }),
                  ],
                ),
                ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  children: [
                    _MusicTile(
                      title: tr('Pick from device'),
                      icon: Icons.folder_open_outlined,
                      selected: false,
                      onTap: _pickDeviceMusic,
                    ),
                    if (selected != null && !selected.isAsset) ...[
                      const SizedBox(height: 8),
                      _MusicTile(
                        title: selected.title,
                        icon: Icons.audiotrack,
                        selected: true,
                        playing: _playingPath == selected.path,
                        onTap: () {},
                        onPlay: () => _preview(selected),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          if (selected != null)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText('Volume {0}%', arguments: [selected.volume],
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  Slider(
                    value: selected.volume.toDouble(),
                    min: 0,
                    max: 100,
                    divisions: 20,
                    onChanged: (v) {
                      project.setMusicVolume(v.round());
                      _player.setVolume((v / 100).clamp(0.0, 1.0));
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
      ),
    );
  }
}

class _MusicTile extends StatelessWidget {
  const _MusicTile({
    required this.title,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.onPlay,
    this.playing = false,
  });

  final String title;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Ink(
          decoration: BoxDecoration(
            gradient: selected ? AppColors.primaryGradient : null,
            color: selected ? null : AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(12),
          ),
          child: ListTile(
            leading: Icon(
              icon,
              color: selected ? Colors.white : AppColors.iconNormal,
            ),
            title: Text(
              title,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : AppColors.textDark,
              ),
            ),
            trailing: onPlay == null
                ? null
                : IconButton(
                    onPressed: onPlay,
                    icon: Icon(
                      playing
                          ? Icons.stop_circle_outlined
                          : Icons.play_circle_outline,
                      color: selected ? Colors.white : AppColors.primary,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
