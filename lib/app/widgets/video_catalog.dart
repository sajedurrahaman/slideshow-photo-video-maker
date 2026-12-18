import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../core/theme/app_theme.dart';

class VideoCatalogHeader extends StatelessWidget {
  const VideoCatalogHeader({
    super.key,
    required this.tabs,
    required this.index,
    required this.onTab,
    required this.expanded,
    this.onExpand,
    required this.onCancel,
    required this.onConfirm,
  });
  final List<String> tabs;
  final int index;
  final ValueChanged<int> onTab;
  final bool expanded;
  final VoidCallback? onExpand;
  final VoidCallback onCancel;
  final VoidCallback? onConfirm;

  Widget _tab(BuildContext context, int i) {
    final selected = index == i;
    return Semantics(
      selected: selected,

      button: true,
      child: InkWell(
        onTap: () {
          FocusScope.of(context).unfocus();
          onTab(i);
        },
        child: SizedBox(
          width: 72,

          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: AppText(
                    tabs[i],
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? AppColors.primaryDark
                          : AppColors.textDark,
                    ),
                  ),
                ),
                const SizedBox(height: 1),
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
  Widget build(BuildContext context) => SizedBox(
    height: 28,
    child: Row(
      children: [
        IconButton(
          tooltip: tr('Cancel'),
          onPressed: onCancel,
          padding: EdgeInsets.zero,
          icon: const Icon(Icons.close, size: 21),
        ),
        for (int i = 0; i < tabs.length; i++) _tab(context, i),
        const Spacer(),
        if (onExpand != null)
          IconButton(
            tooltip: tr(expanded ? 'Collapse' : 'Expand'),
            onPressed: onExpand,
            padding: EdgeInsets.zero,
            icon: Icon(expanded ? Icons.expand_more : Icons.expand_less),
          ),
        IconButton(
          tooltip: tr('Apply'),
          onPressed: onConfirm,
          padding: EdgeInsets.zero,
          color: AppColors.primary,
          icon: const Icon(Icons.check, size: 23),
        ),
      ],
    ),
  );
}

/// The same category bar, saved items, search and four-column grid for
/// video filters and stickers. The first collection is the complete catalog.
class VideoCatalog<T> extends StatefulWidget {
  const VideoCatalog({
    super.key,
    required this.noun,
    required this.collections,
    required this.idOf,
    required this.labelOf,
    required this.preview,
    required this.onSelected,
    this.selectedId,
    this.initialIndex = 0,
    this.leading,
    this.trailing,
    this.footer,
  });
  final String noun;
  final Map<String, List<T>> collections;
  final String Function(T) idOf, labelOf;
  final Widget Function(T) preview;
  final ValueChanged<T> onSelected;
  final String? selectedId;
  final int initialIndex;
  final Widget? leading, trailing;
  final Widget Function(bool saved, VoidCallback toggle)? footer;
  @override
  State<VideoCatalog<T>> createState() => _VideoCatalogState<T>();
}

class _VideoCatalogState<T> extends State<VideoCatalog<T>> {
  static const _row = 84.0;
  late final _scroll = ScrollController(
    initialScrollOffset: math.max(0.0, (widget.initialIndex ~/ 4) * _row - 10),
  );
  String get first => widget.collections.keys.first;
  late String category = first;
  String? query;
  final favorites = <String>{};
  File? storage;
  Future<void> pending = Future.value();

  @override
  void initState() {
    super.initState();
    pending = _loadFavorites();
  }

  Future<void> _loadFavorites() async {
    try {
      final dir = await getApplicationSupportDirectory();
      storage = File('${dir.path}/video_${widget.noun}_favorites.txt');
      if (await storage!.exists()) {
        final names = await storage!.readAsLines();
        if (mounted) {
          setState(() => favorites.addAll(names));
        }
      }
    } catch (_) {
      // Bookmarks still work in memory if the app directory is unavailable.
    }
  }

  void _toggle(String id) {
    setState(() {
      if (!favorites.remove(id)) favorites.add(id);
    });
    pending = pending.then((_) async {
      try {
        await storage?.writeAsString(favorites.join('\n'));
      } on FileSystemException {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: AppText('Could not save bookmarks on this device.'),
            ),
          );
        }
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _browse(String section, {String? search}) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      category = section;
      query = search;
    });
  }

  Widget _categories() {
    if (query != null) {
      return Row(
        children: [
          const SizedBox(width: 12),
          const Icon(Icons.search, size: 19),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              autofocus: true,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: tr('Search ${widget.noun}s'),
                border: InputBorder.none,
              ),
              onChanged: (text) => _browse(first, search: text),
            ),
          ),
          IconButton(
            tooltip: tr('Close search'),
            onPressed: () => _browse(first),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      );
    }
    return Row(
      children: [
        IconButton(
          tooltip: tr('Search ${widget.noun}s'),
          icon: const Icon(Icons.search, size: 20),
          onPressed: () => _browse(first, search: ''),
          padding: EdgeInsets.zero,
        ),
        IconButton(
          tooltip: tr('Bookmarks'),
          padding: EdgeInsets.zero,
          icon: Icon(
            category == 'Bookmarks' ? Icons.bookmark : Icons.bookmark_outline,
            size: 20,
          ),
          onPressed: () =>
              _browse(category == 'Bookmarks' ? first : 'Bookmarks'),
        ),
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final name in widget.collections.keys)
                InkWell(
                  onTap: () => _browse(name),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 0,
                    ),
                    child: Center(
                      child: AppText(
                        name,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: category == name
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: category == name
                              ? AppColors.textDark
                              : AppColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final all = widget.collections[first]!;
    final search = query?.trim().toLowerCase();
    final items = search != null
        ? all
              .where((v) {
                final label = widget.labelOf(v);
                return label.toLowerCase().contains(search) ||
                    tr(label).toLowerCase().contains(search);
              })
              .toList()
        : widget.collections[category] ??
              all.where((v) => favorites.contains(widget.idOf(v))).toList();
    final leading = query == null && category != 'Bookmarks'
        ? widget.leading
        : null;
    final count =
        items.length +
        (leading == null ? 0 : 1) +
        (widget.trailing == null ? 0 : 1);
    final current = widget.selectedId;
    return Column(
      children: [
        SizedBox(height: 30, child: _categories()),
        Expanded(
          child: count == 0
              ? Center(
                  child: AppText(
                    query == null
                        ? tr('Long press a ${widget.noun} to bookmark it')
                        : tr('No matching ${widget.noun}s'),
                    style: const TextStyle(fontSize: 12),
                  ),
                )
              : GridView.builder(
                  controller: _scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 3,
                  ),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    mainAxisExtent: _row - 8,
                    crossAxisSpacing: 9,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: count,
                  itemBuilder: (context, i) {
                    if (leading != null && i == 0) return leading;
                    final index = i - (leading == null ? 0 : 1);
                    if (index == items.length) return widget.trailing!;
                    final item = items[index];
                    final id = widget.idOf(item);
                    final selected = id == current;
                    return Semantics(
                      key: ValueKey(id),
                      button: true,
                      selected: selected,
                      child: GestureDetector(
                        onLongPress: () => _toggle(id),
                        onTap: () {
                          FocusScope.of(context).unfocus();
                          widget.onSelected(item);
                        },
                        child: PrimarySelectedBorder(
                          selected: selected,
                          borderRadius: 9,
                          width: 2,
                          unselectedWidth: 0,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    widget.preview(item),
                                    if (favorites.contains(id))
                                      const Positioned(
                                        right: 3,
                                        top: 2,
                                        child: Icon(
                                          Icons.bookmark,
                                          color: Colors.white,
                                          size: 15,
                                          shadows: [Shadow(blurRadius: 5)],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Container(
                                height: 20,
                                alignment: Alignment.center,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                color: selected
                                    ? AppColors.primarySoft
                                    : AppColors.surfaceAlt,
                                child: AppText(
                                  widget.labelOf(item),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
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
                      ),
                    );
                  },
                ),
        ),
        if (current != null && widget.footer != null)
          widget.footer!(favorites.contains(current), () => _toggle(current)),
      ],
    );
  }
}
