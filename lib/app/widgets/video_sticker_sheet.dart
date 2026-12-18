import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../services/emoji_catalog_api.dart';
import '../services/sticker_catalog_api.dart';
import 'video_catalog.dart';
import 'video_emoji_picker.dart';

class _Sticker {
  const _Sticker.local(String filename, this.name, this.category)
    : id = 'assets/images/editor/stickers/$filename.png',
      remote = null;
  _Sticker.online(RemoteSticker item)
    : id = item.id,
      name = item.name,
      category = item.category,
      remote = item;

  final String id;
  final String name;
  final StickerCategory? category;
  final RemoteSticker? remote;

  static const bundled = [
    _Sticker.local(
      'sticker_01_star_dance',
      'Star Dance',
      StickerCategory.funny,
    ),
    _Sticker.local('sticker_02_whale', 'Whale', StickerCategory.animals),
    _Sticker.local(
      'sticker_03_cat_music',
      'Music Cat',
      StickerCategory.animals,
    ),
    _Sticker.local(
      'sticker_04_smiley_flowers',
      'Happy Blooms',
      StickerCategory.nature,
    ),
    _Sticker.local(
      'sticker_05_star_hello',
      'Hello Star',
      StickerCategory.funny,
    ),
    _Sticker.local(
      'sticker_06_pink_flowers',
      'Pink Flowers',
      StickerCategory.nature,
    ),
    _Sticker.local('sticker_07_fairy', 'Fairy', StickerCategory.aesthetic),
    _Sticker.local(
      'sticker_08_party_bunny',
      'Party Bunny',
      StickerCategory.birthday,
    ),
    _Sticker.local('sticker_10_cat_hearts', 'Cat Hearts', StickerCategory.love),
    _Sticker.local(
      'sticker_11_thank_you_cat',
      'Thank You',
      StickerCategory.text,
    ),
    _Sticker.local(
      'sticker_12_butterflies',
      'Butterflies',
      StickerCategory.nature,
    ),
    _Sticker.local('sticker_13_bee', 'Bee', StickerCategory.animals),
    _Sticker.local(
      'sticker_14_sunflowers',
      'Sunflowers',
      StickerCategory.nature,
    ),
  ];
}

class VideoStickerSheet extends StatefulWidget {
  const VideoStickerSheet({
    super.key,
    required this.onClear,
    required this.onSelected,
    required this.onCancel,
    required this.onConfirm,
    required this.expanded,
    required this.onExpand,
    this.watchRemote = StickerCatalogApi.watch,
    this.watchEmojis = EmojiCatalogApi.watch,
  });

  final VoidCallback onClear, onCancel, onConfirm, onExpand;
  final bool expanded;
  final ValueChanged<ImageProvider> onSelected;
  final Stream<List<RemoteSticker>> Function() watchRemote;
  final Stream<EmojiCatalog> Function() watchEmojis;

  @override
  State<VideoStickerSheet> createState() => _VideoStickerSheetState();
}

class _VideoStickerSheetState extends State<VideoStickerSheet> {
  late Stream<List<RemoteSticker>> _catalog = widget.watchRemote();
  final _pending = <String>{};
  int _generation = 0;
  int _tab = 0;
  bool _openedEmojis = false;
  String? _selected;

  void _place(String id, ImageProvider image) {
    setState(() => _selected = id);
    widget.onSelected(image);
  }

  Future<void> _select(RemoteSticker sticker) async {
    if (_pending.contains(sticker.imageUrl)) return;
    final generation = _generation;
    setState(() => _pending.add(sticker.imageUrl));
    bool active() => mounted && generation == _generation;
    try {
      final file = await sticker.download();
      if (!mounted || generation != _generation) return;
      final image = FileImage(file);
      Object? failure;
      await precacheImage(
        image,
        context,
        onError: (error, _) => failure = error,
      );
      if (failure != null) {
        if (await file.exists()) await file.delete();
        throw failure!;
      }
      if (active()) _place(sticker.id, image);
    } catch (_) {
      if (mounted && generation == _generation) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: AppText('Could not load sticker. Tap to retry.'),
          ),
        );
      }
    } finally {
      if (active()) setState(() => _pending.remove(sticker.imageUrl));
    }
  }

  void _clear() {
    setState(() {
      _generation++;
      _pending.clear();
      _selected = null;
    });
    widget.onClear();
  }

  Widget _none() => Semantics(
    button: true,
    child: InkWell(
      onTap: _clear,
      borderRadius: BorderRadius.circular(9),
      child: Ink(
        decoration: BoxDecoration(
          color: AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(9),
        ),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.not_interested_rounded, color: AppColors.textMuted),
            SizedBox(height: 4),
            AppText('None', style: TextStyle(fontSize: 11)),
          ],
        ),
      ),
    ),
  );

  Widget _stickers() {
    return StreamBuilder<List<RemoteSticker>>(
      stream: _catalog,
      builder: (context, snapshot) {
        final all = [
          ..._Sticker.bundled,
          for (final item in snapshot.data ?? const <RemoteSticker>[])
            _Sticker.online(item),
        ];
        return VideoCatalog<_Sticker>(
          noun: 'sticker',
          collections: {
            'All': all,
            for (final category in StickerCategory.values)
              category.label: all
                  .where((item) => item.category == category)
                  .toList(),
          },
          selectedId: _selected,
          idOf: (item) => item.id,
          labelOf: (item) => item.name,
          leading: _none(),
          trailing: snapshot.hasError
              ? IconButton(
                  tooltip: tr('Retry stickers'),
                  icon: const Icon(Icons.refresh),
                  onPressed: () =>
                      setState(() => _catalog = widget.watchRemote()),
                )
              : snapshot.connectionState == ConnectionState.waiting
              ? const _Spinner()
              : null,
          onSelected: (item) {
            final remote = item.remote;
            if (remote == null) {
              _place(item.id, AssetImage(item.id));
            } else {
              _select(remote);
            }
          },
          preview: (item) {
            final remote = item.remote;
            return ColoredBox(
              color: const Color(0xFFF9FAFC),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: remote == null
                    ? Image.asset(item.id, fit: BoxFit.contain)
                    : _pending.contains(remote.imageUrl)
                    ? const _Spinner()
                    : _RemoteThumbnail(
                        key: ValueKey(remote.thumbUrl),
                        sticker: remote,
                      ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return Material(
      color: Colors.white,
      child: Column(
        children: [
          VideoCatalogHeader(
            tabs: const ['Sticker', 'Emoji'],
            index: _tab,
            onTab: (tab) {
              if (tab == _tab) return;
              setState(() {
                _generation++;
                _pending.clear();
                _tab = tab;
                if (tab == 1) _openedEmojis = true;
              });
            },
            expanded: widget.expanded,
            onExpand: widget.onExpand,
            onCancel: widget.onCancel,
            onConfirm: _pending.isEmpty ? widget.onConfirm : null,
          ),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [
                _stickers(),
                if (_openedEmojis)
                  VideoEmojiPicker(
                    watch: widget.watchEmojis,
                    selectedId: _selected,
                    onSelected: _place,
                    onClear: _clear,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => const Center(
    child: SizedBox.square(
      dimension: 18,
      child: CircularProgressIndicator(strokeWidth: 2),
    ),
  );
}

class _RemoteThumbnail extends StatefulWidget {
  const _RemoteThumbnail({super.key, required this.sticker});
  final RemoteSticker sticker;

  @override
  State<_RemoteThumbnail> createState() => _RemoteThumbnailState();
}

class _RemoteThumbnailState extends State<_RemoteThumbnail> {
  late final _file = widget.sticker.download(thumbnail: true);

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return Semantics(
      label: widget.sticker.name,
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<File>(
            future: _file,
            builder: (context, snapshot) {
              const fallback = Icon(Icons.broken_image_outlined);
              if (snapshot.hasError) return fallback;
              if (!snapshot.hasData) return const _Spinner();
              return Image.file(
                snapshot.data!,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => fallback,
              );
            },
          ),
          const Positioned(
            right: 0,
            bottom: 0,
            child: Icon(
              Icons.cloud_outlined,
              size: 14,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
