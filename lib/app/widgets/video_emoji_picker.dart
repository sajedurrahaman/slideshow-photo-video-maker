import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:path_provider/path_provider.dart';

import '../core/theme/app_theme.dart';
import '../services/emoji_catalog_api.dart';

class VideoEmojiPicker extends StatefulWidget {
  const VideoEmojiPicker({
    super.key,
    required this.onSelected,
    required this.onClear,
    required this.selectedId,
    this.watch = EmojiCatalogApi.watch,
    this.loadImage,
  });

  final Stream<EmojiCatalog> Function() watch;
  final Future<Uint8List> Function(EmojiItem)? loadImage;
  final void Function(String, ImageProvider) onSelected;
  final VoidCallback onClear;
  final String? selectedId;

  @override
  State<VideoEmojiPicker> createState() => _VideoEmojiPickerState();
}

class _VideoEmojiPickerState extends State<VideoEmojiPicker> {
  static const _icons = {
    'recent': Icons.schedule_rounded,
    'smileys': Icons.emoji_emotions_rounded,
    'people': Icons.accessibility_new_rounded,
    'animals': Icons.pets_rounded,
    'food': Icons.local_cafe_rounded,
    'travel': Icons.location_city_rounded,
    'activities': Icons.sports_soccer,
    'objects': Icons.lightbulb_outline_rounded,
    'symbols': Icons.favorite_border_rounded,
    'flags': Icons.flag_rounded,
    'classic': Icons.sentiment_very_satisfied_rounded,
  };

  late Stream<EmojiCatalog> _catalog = widget.watch();
  final _cache = EmojiPackCache();
  final _recent = <String>[];
  final _grid = ScrollController();
  final _categories = ScrollController();
  String _section = 'smileys';
  String? _query;
  File? _history;
  late Future<void> _writes;

  @override
  void initState() {
    super.initState();
    _writes = _restoreHistory();
  }

  @override
  void dispose() {
    _grid.dispose();
    _categories.dispose();
    super.dispose();
  }

  Future<void> _restoreHistory() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = _history = File('${dir.path}/recent_emoji.json');
      if (!await file.exists()) return;
      final saved = jsonDecode(await file.readAsString());
      if (saved is List && mounted) {
        setState(() {
          final ids = {..._recent, ...saved.whereType<String>()};
          _recent
            ..clear()
            ..addAll(ids.take(32));
        });
      }
    } catch (_) {
      // Recent choices are still available in memory.
    }
  }

  void _pick(EmojiItem item, MemoryImage image) {
    FocusScope.of(context).unfocus();
    setState(() {
      _recent.remove(item.id);
      _recent.insert(0, item.id);
      if (_recent.length > 32) _recent.removeLast();
    });
    _writes = _writes.then((_) async {
      try {
        await _history?.writeAsString(jsonEncode(_recent));
      } on FileSystemException {
        // History storage is optional.
      }
    });
    widget.onSelected('emoji:${item.id}', image);
  }

  void _browse(String section, {String? query}) {
    if (_grid.hasClients) _grid.jumpTo(0);
    setState(() {
      _section = section;
      _query = query;
    });
  }

  Widget _icon(String id, String label, String active) {
    final selected = active == id;
    return Builder(
      builder: (tabContext) => Semantics(
        selected: selected,
        child: IconButton(
          tooltip: tr(label),
          onPressed: () {
            _browse(id);
            Scrollable.ensureVisible(
              tabContext,
              alignment: .5,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
            );
          },
          style: IconButton.styleFrom(
            padding: EdgeInsets.zero,
            minimumSize: const Size(38, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: selected
                ? const Color(0xFF007DA6)
                : AppColors.textDark,
            backgroundColor: selected ? const Color(0xFFDDF3FF) : null,
          ),
          icon: Icon(_icons[id] ?? Icons.emoji_symbols, size: 20),
        ),
      ),
    );
  }

  Widget _toolbar(EmojiCatalog data, String active) {
    if (_query != null) {
      return Row(
        children: [
          IconButton(
            tooltip: tr('Close emoji search'),
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
            onPressed: () => _browse(active),
          ),
          Expanded(
            child: TextField(
              autofocus: true,
              onChanged: (value) => _browse(active, query: value),
              style: const TextStyle(fontSize: 14),
              decoration:  InputDecoration(
                hintText: tr('Search emojis'),
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(vertical: 7),
              ),
            ),
          ),
        ],
      );
    }
    return Row(
      children: [
        const SizedBox(width: 10),
        TextButton.icon(
          onPressed: () => _browse(active, query: ''),
          icon: const Icon(Icons.search_rounded, size: 19),
          label: const AppText('Search'),
          style: TextButton.styleFrom(
            foregroundColor: AppColors.textDark,
            backgroundColor: AppColors.surfaceAlt,
            textStyle: Theme.of(context).textTheme.labelLarge
                ?.copyWith(fontSize: 13, fontWeight: FontWeight.w500),
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: SingleChildScrollView(
            key: const PageStorageKey('emoji-categories'),
            controller: _categories,
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _icon('recent', 'Recent', active),
                for (final section in data.sections)
                  _icon(section.id, section.name, active),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _tones(EmojiItem base, List<EmojiItem> tones) async {
    final options = [base, ...tones];
    FocusScope.of(context).unfocus();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: AppText(
                base.name,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            Flexible(
              child: GridView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 6,
                ),
                itemCount: options.length,
                itemBuilder: (context, i) => _tile(
                  options[i],
                  onPick: (item, image) {
                    Navigator.pop(sheet);
                    if (mounted) _pick(item, image);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(
    EmojiItem item, {
    List<EmojiItem>? tones,
    void Function(EmojiItem, MemoryImage)? onPick,
  }) {
    return _EmojiTile(
      key: ValueKey('emoji:${item.id}:${item.packUrl}'),
      item: item,
      selected: widget.selectedId == 'emoji:${item.id}',
      load: widget.loadImage ?? _cache.image,
      onTap: (image) => (onPick ?? _pick)(item, image),
      onLongPress: tones == null ? null : () => _tones(item, tones),
    );
  }

  Widget _body(EmojiCatalog data) {
    final recent = _section == 'recent';
    final selected =
        data.sections.where((e) => e.id == _section).firstOrNull ??
        data.sections.first;
    final active = recent ? 'recent' : selected.id;
    final query = _query?.trim() ?? '';
    final items = query.isNotEmpty
        ? data.search(query)
        : recent
        ? _recent.map((id) => data.byId[id]).whereType<EmojiItem>().toList()
        : selected.items
              .where((e) => e.base == null || !data.byId.containsKey(e.base))
              .toList();
    final title = query.isNotEmpty
        ? 'Search results'
        : recent
        ? 'Recent'
        : selected.name;
    return Column(
      children: [
        SizedBox(height: 38, child: _toolbar(data, active)),
        Padding(
          padding: const EdgeInsets.only(left: 12, right: 6),
          child: SizedBox(
            height: 26,
            child: Row(
              children: [
                Expanded(
                  child: AppText(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF545B65),
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: widget.onClear,
                  icon: const Icon(Icons.not_interested_rounded, size: 14),
                  label: const AppText('None'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 26),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: const Color(0xFF545B65),
                    textStyle: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: AppText(
                    query.isNotEmpty
                        ? 'No matching emojis'
                        : 'No recent emojis',
                    style: const TextStyle(fontSize: 13),
                  ),
                )
              : GridView.builder(
                  controller: _grid,
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(40),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 8,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, i) =>
                      _tile(items[i], tones: data.variants[items[i].id]),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return StreamBuilder<EmojiCatalog>(
      stream: _catalog,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data != null && data.sections.isNotEmpty) return _body(data);
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasError) {
          return const Center(child: CircularProgressIndicator(strokeWidth: 2));
        }
        return Center(
          child: TextButton.icon(
            icon: const Icon(Icons.refresh),
            label: const AppText('Retry emojis'),
            onPressed: () => setState(() => _catalog = widget.watch()),
          ),
        );
      },
    );
  }
}

class _EmojiTile extends StatefulWidget {
  const _EmojiTile({
    required super.key,
    required this.item,
    required this.load,
    required this.selected,
    required this.onTap,
    this.onLongPress,
  });
  final EmojiItem item;
  final Future<Uint8List> Function(EmojiItem) load;
  final bool selected;
  final ValueChanged<MemoryImage> onTap;
  final VoidCallback? onLongPress;

  @override
  State<_EmojiTile> createState() => _EmojiTileState();
}

class _EmojiTileState extends State<_EmojiTile> {
  late Future<Uint8List> _bytes = widget.load(widget.item);

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return IconButton(
            tooltip: tr('Retry {0}', [widget.item.name]),
            icon: const Icon(Icons.refresh, size: 18),
            onPressed: () => setState(() => _bytes = widget.load(widget.item)),
          );
        }
        if (!snapshot.hasData) {
          return const Center(
            child: CircleAvatar(
              radius: 12,
              backgroundColor: AppColors.surfaceAlt,
            ),
          );
        }
        final image = MemoryImage(snapshot.requireData);
        return Semantics(
          label: widget.item.name,
          hint: widget.onLongPress == null ? null : 'Long press for skin tones',
          button: true,
          selected: widget.selected,
          child: InkWell(
            onTap: () => widget.onTap(image),
            onLongPress: widget.onLongPress,
            borderRadius: BorderRadius.circular(10),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: widget.selected ? AppColors.primarySoft : null,
                borderRadius: BorderRadius.circular(10),
                border: widget.selected
                    ? Border.all(color: AppColors.primaryDark, width: 1.5)
                    : null,
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(3),
                    child: Image(
                      image: image,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                  if (widget.onLongPress != null)
                    const Positioned(
                      right: 0,
                      bottom: 0,
                      child: Icon(
                        Icons.arrow_drop_down,
                        size: 13,
                        color: AppColors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
