import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../core/theme/app_theme.dart';
import '../models/models.dart';
import '../services/effects_catalog_api.dart';
import '../services/music_extraction_service.dart';
import 'editTool_sheet.dart';
import 'effects_grid.dart';
import 'music_cover.dart';

/// CapCut-style Text sheet for video editor (same chrome as slideshow).
class EditorTextToolSheet extends StatelessWidget {
  const EditorTextToolSheet({
    super.key,
    required this.height,
    required this.controller,
    required this.focusNode,
    required this.onClose,
    required this.onConfirm,
    required this.onChanged,
  });

  final double height;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onClose;
  final VoidCallback onConfirm;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return SectionSheet(
      title: 'Text',
      height: height,
      compactHeader: true,
      showTopDivider: false,
      onClose: onClose,
      onConfirm: onConfirm,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: true,
              maxLines: 3,
              minLines: 1,
              textInputAction: TextInputAction.done,
              onChanged: onChanged,
              onSubmitted: (_) => onConfirm(),
              decoration: InputDecoration(
                hintText: tr('Enter text'),
                filled: true,
                fillColor: AppColors.surfaceAlt,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppColors.textDark,
              ),
            ),
            const SizedBox(height: 12),
            const AppText(
              'Tap ✓ to place text on the preview',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.textMuted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Music picker with My Music / Local tabs and a scrollable track grid.
class EditorMusicPickerSheet extends StatefulWidget {
  const EditorMusicPickerSheet({
    super.key,
    required this.height,
    required this.selected,
    required this.localTracks,
    required this.onClose,
    required this.onConfirm,
    required this.onSelect,
    required this.onOpenLibrary,
    required this.onImportLocal,
    required this.onExtracted,

    /// When true, parent owns preview+BGM (video editor). Sheet only selects.
    this.syncWithHostPreview = false,
    this.hostPlaying = false,
    this.onRetapSelected,
  });

  final double height;
  final MusicTrack? selected;
  final List<MusicTrack> localTracks;
  final VoidCallback onClose;
  final VoidCallback onConfirm;
  final ValueChanged<MusicTrack?> onSelect;
  final VoidCallback onOpenLibrary;
  final VoidCallback onImportLocal;
  final ValueChanged<MusicTrack> onExtracted;
  final bool syncWithHostPreview;
  final bool hostPlaying;
  final VoidCallback? onRetapSelected;

  @override
  State<EditorMusicPickerSheet> createState() => _EditorMusicPickerSheetState();
}

enum _MusicSourceTab { myMusic, local, extract }

class _EditorMusicPickerSheetState extends State<EditorMusicPickerSheet> {
  _MusicSourceTab _source = _MusicSourceTab.myMusic;
  final AudioPlayer _preview = AudioPlayer();
  String? _previewPath;
  bool _playing = false;

  Future<void> _extractMusic() async {
    try {
      final track = await MusicExtractionService.pickAndExtract();
      if (track == null || !mounted) return;
      widget.onExtracted(track);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: AppText('Could not extract audio.')),
      );
    }
  }

  @override
  void dispose() {
    unawaited(_preview.dispose());
    super.dispose();
  }

  Future<void> _stopPreview() async {
    try {
      await _preview.stop();
    } catch (_) {}
    if (!mounted) {
      _previewPath = null;
      _playing = false;
      return;
    }
    setState(() {
      _previewPath = null;
      _playing = false;
    });
  }

  Future<void> _onTrackTap(MusicTrack track) async {
    final isSel = widget.selected?.path == track.path;

    // Video editor: music is mixed into the main preview — no second player.
    if (widget.syncWithHostPreview) {
      if (isSel) {
        widget.onRetapSelected?.call();
        return;
      }
      widget.onSelect(track);
      return;
    }

    if (isSel && _playing && _previewPath == track.path) {
      await _preview.pause();
      if (mounted) setState(() => _playing = false);
      return;
    }
    widget.onSelect(track);
    try {
      if (_previewPath != track.path) {
        if (track.isAsset) {
          await _preview.setAsset(track.path);
        } else {
          await _preview.setFilePath(track.path);
        }
        _previewPath = track.path;
      }
      await _preview.play();
      if (mounted) setState(() => _playing = true);
    } catch (_) {
      if (mounted) setState(() => _playing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final isLocal = _source == _MusicSourceTab.local;
    final isExtract = _source == _MusicSourceTab.extract;
    final tracks = isExtract
        ? widget.localTracks.where(MusicExtractionService.isExtracted).toList()
        : isLocal
        ? widget.localTracks
        : MusicTrack.popular;
    final selected = widget.selected;
    final playing = widget.syncWithHostPreview ? widget.hostPlaying : _playing;

    return SizedBox(
      height: widget.height,
      child: ColoredBox(
        color: Colors.white,
        child: Column(
          children: [
            SizedBox(
              height: 30,
              child: Row(
                children: [
                  IconButton(
                    onPressed: () async {
                      await _stopPreview();
                      widget.onClose();
                    },
                    icon: const Icon(Icons.close, color: AppColors.textDark),
                  ),
                  const Expanded(child: Center(child: SheetTitle('Music'))),
                  IconButton(
                    onPressed: () async {
                      await _stopPreview();
                      widget.onConfirm();
                    },
                    icon: const Icon(Icons.check, color: AppColors.textDark),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
              child: SizedBox(
                width: double.infinity,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.start,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _MusicSourceButton(
                        label: 'My Music',
                        selected: _source == _MusicSourceTab.myMusic,
                        onTap: () async {
                          if (_source == _MusicSourceTab.myMusic) return;
                          await _stopPreview();
                          if (!mounted) return;
                          setState(() => _source = _MusicSourceTab.myMusic);
                        },
                      ),
                      const SizedBox(width: 28),
                      _MusicSourceButton(
                        label: 'Local',
                        selected: isLocal,
                        onTap: () async {
                          if (_source == _MusicSourceTab.local) return;
                          await _stopPreview();
                          if (!mounted) return;
                          setState(() => _source = _MusicSourceTab.local);
                        },
                      ),
                      const SizedBox(width: 28),
                      // _MusicSourceButton(
                      //   label: 'Extract',
                      //   selected: isExtract,
                      //   onTap: () async {
                      //     if (isExtract) return;
                      //     await _stopPreview();
                      //     if (!mounted) return;
                      //     setState(() => _source = _MusicSourceTab.extract);
                      //   },
                      // ),
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 1, color: Color(0xFFEAEAEA)),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  mainAxisExtent: 90,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 14,
                ),
                // Slideshow parity: My Music → None + tracks; Local → Import + tracks.
                itemCount: tracks.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    if (isExtract) {
                      return _MusicThumbTile(
                        title: tr('Extract'),
                        selected: false,
                        onTap: () => unawaited(_extractMusic()),
                        child: const CircleAvatar(
                          radius: 21,
                          backgroundColor: AppColors.primary,
                          child: Icon(Icons.add, color: Colors.white, size: 27),
                        ),
                      );
                    }
                    if (isLocal) {
                      return _MusicThumbTile(
                        title: tr('Import'),
                        selected: false,
                        onTap: widget.onImportLocal,
                        child: const CircleAvatar(
                          radius: 21,
                          backgroundColor: AppColors.primary,
                          child: Icon(Icons.add, color: Colors.white, size: 27),
                        ),
                      );
                    }
                    final noneSel = selected == null;
                    return _MusicThumbTile(
                      title: tr('None'),
                      selected: noneSel,
                      onTap: () async {
                        await _stopPreview();
                        widget.onSelect(null);
                      },
                      child: const CircleAvatar(
                        radius: 21,
                        backgroundColor: AppColors.primary,
                        child: Icon(
                          Icons.block_rounded,
                          color: Colors.white,
                          size: 27,
                        ),
                      ),
                    );
                  }
                  final track = tracks[index - 1];
                  final isSel = selected?.path == track.path;
                  final isPlaying = isSel && playing;
                  return _MusicThumbTile(
                    title: track.title,
                    selected: isSel,
                    onTap: () => unawaited(_onTrackTap(track)),
                    child: MusicCover(
                      track: track,
                      selected: isSel,
                      playing: isPlaying,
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
}

/// Video editor Effects picker.
/// Local fallback (first 5) + remote Effects API items; download happens on select.
class EditorEffectsPickerSheet extends StatefulWidget {
  const EditorEffectsPickerSheet({
    super.key,
    required this.height,
    required this.selectedId,
    required this.onClose,
    required this.onConfirm,
    required this.onSelect,
  });

  final double height;
  final String? selectedId;
  final VoidCallback onClose;
  final VoidCallback onConfirm;
  final ValueChanged<OverlayEffect?> onSelect;

  @override
  State<EditorEffectsPickerSheet> createState() =>
      _EditorEffectsPickerSheetState();
}

class _EditorEffectsPickerSheetState extends State<EditorEffectsPickerSheet> {
  String? _downloadingId;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    await EffectsCatalogApi.refresh();
    if (mounted) setState(() {});
  }

  Future<void> _onTap(OverlayEffect? effect) async {
    if (effect == null) {
      widget.onSelect(null);
      return;
    }
    if (!effect.isRemote) {
      widget.onSelect(effect);
      return;
    }
    setState(() => _downloadingId = effect.id);
    try {
      final resolved = await EffectsCatalogApi.ensureLocalFiles(effect);
      final i = EffectsCatalogApi.remote.indexWhere((e) => e.id == resolved.id);
      if (i >= 0) EffectsCatalogApi.remote[i] = resolved;
      if (!mounted) return;
      widget.onSelect(resolved);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: AppText(
            'Could not download {0}',
            arguments: [tr(effect.name)],
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _downloadingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final effects = EffectsCatalogApi.all;
    return SizedBox(
      height: widget.height,
      child: ColoredBox(
        color: Colors.white,
        child: Column(
          children: [
            SizedBox(
              height: 44,
              child: Row(
                children: [
                  IconButton(
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close, color: AppColors.textDark),
                  ),
                  const Expanded(child: Center(child: SheetTitle('Effects'))),
                  IconButton(
                    onPressed: widget.onConfirm,
                    icon: const Icon(Icons.check, color: AppColors.primary),
                  ),
                ],
              ),
            ),
            Expanded(
              child: EffectsGrid(
                effects: effects,
                selectedId: widget.selectedId,
                downloadingId: _downloadingId,
                onSelect: (effect) => unawaited(_onTap(effect)),
                onClear: () => unawaited(_onTap(null)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MusicSourceButton extends StatelessWidget {
  const _MusicSourceButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final fg = selected ? AppColors.primary : AppColors.textDark;
    return SizedBox(
      height: 32,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: AppText(
                    label,
                    style: TextStyle(
                      color: fg,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
              Container(
                height: 2,
                color: selected ? AppColors.primary : Colors.transparent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MusicThumbTile extends StatelessWidget {
  const _MusicThumbTile({
    required this.title,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final String title;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFFE4F8FC),
                borderRadius: BorderRadius.circular(8),
                border: selected
                    ? Border.all(color: AppColors.primary, width: 2)
                    : null,
              ),
              clipBehavior: Clip.antiAlias,
              child: Center(child: child),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            title,
            maxLines: 1,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppColors.textDark, fontSize: 11),
          ),
        ],
      ),
    );
  }
}
