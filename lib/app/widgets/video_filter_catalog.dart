import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../core/theme/app_theme.dart';
import '../models/video_grade.dart';

class VideoFilterCatalog extends StatefulWidget {
  const VideoFilterCatalog({
    super.key,
    required this.grade,
    required this.framePath,
    required this.onChanged,
  });
  final VideoGrade grade;
  final String? framePath;
  final ValueChanged<VideoGrade> onChanged;
  @override
  State<VideoFilterCatalog> createState() => _VideoFilterCatalogState();
}

class _VideoFilterCatalogState extends State<VideoFilterCatalog> {
  static const collections = <String, List<VideoLook>>{
    'Featured': VideoLook.values,
    'Christmas 🎄': [
      VideoLook.candyCane,
      VideoLook.ginger,
      VideoLook.greenLake,
      VideoLook.snowyMist,
      VideoLook.goldenNight,
      VideoLook.cream,
      VideoLook.goldenFoliage,
      VideoLook.iceWhite,
    ],
    'New Year 🎆': [
      VideoLook.noirFlash,
      VideoLook.latteFlash,
      VideoLook.blueNight,
      VideoLook.pinkPop,
      VideoLook.nightView,
      VideoLook.crystal,
      VideoLook.darkPurple,
      VideoLook.bold,
    ],
    'NEW': [
      VideoLook.cinematicDream,
      VideoLook.hdCam2,
      VideoLook.fourK,
      VideoLook.brightPastel,
      VideoLook.hdUpscale,
      VideoLook.liftGlow,
      VideoLook.sunlitVista,
      VideoLook.orangeBlue,
    ],
    'Portrait': [
      VideoLook.silky,
      VideoLook.porcelain,
      VideoLook.peach,
      VideoLook.crystalTouchPortrait,
      VideoLook.clearTransparent,
      VideoLook.glow,
      VideoLook.pinkSoft,
      VideoLook.portrait,
    ],
    'Nature': [
      VideoLook.kiss,
      VideoLook.nature,
      VideoLook.skyBlues,
      VideoLook.freshLime,
      VideoLook.luminous,
      VideoLook.maldives,
      VideoLook.apricotHarvest,
      VideoLook.sunnyGreen,
    ],
    'Film': [
      VideoLook.chilly,
      VideoLook.renoir,
      VideoLook.oldBW,
      VideoLook.oppenheimer,
      VideoLook.dracula,
      VideoLook.elegant,
      VideoLook.lowKey,
      VideoLook.vintage,
    ],
  };
  static const _row = 84.0;
  late final _scroll = ScrollController(
    initialScrollOffset: math.max(
      0.0,
      (widget.grade.look.index ~/ 4) * _row - 10,
    ),
  );
  String category = 'Featured';
  String? query;
  final favorites = <VideoLook>{};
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
      storage = File('${dir.path}/video_filter_favorites.txt');
      if (await storage!.exists()) {
        final names = await storage!.readAsLines();
        if (mounted) {
          setState(
            () => favorites.addAll(
              VideoLook.values.where((v) => names.contains(v.name)),
            ),
          );
        }
      }
    } catch (_) {
      // Bookmarks still work in memory if the app directory is unavailable.
    }
  }

  void _toggle(VideoLook look) {
    setState(() {
      if (!favorites.remove(look)) favorites.add(look);
    });
    pending = pending.then((_) async {
      try {
        await storage?.writeAsString(favorites.map((v) => v.name).join('\n'));
      } on FileSystemException {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not save bookmarks on this device.'),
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
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'Search filters',
                border: InputBorder.none,
              ),
              onChanged: (text) => _browse('Featured', search: text),
            ),
          ),
          IconButton(
            tooltip: 'Close search',
            onPressed: () => _browse('Featured'),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      );
    }
    return Row(
      children: [
        IconButton(
          tooltip: 'Search filters',
          icon: const Icon(Icons.search, size: 20),
          onPressed: () => _browse('Featured', search: ''),
          padding: EdgeInsets.zero,
        ),
        IconButton(
          tooltip: 'Bookmarks',
          padding: EdgeInsets.zero,
          icon: Icon(
            category == 'Bookmarks' ? Icons.bookmark : Icons.bookmark_outline,
            size: 20,
          ),
          onPressed: () =>
              _browse(category == 'Bookmarks' ? 'Featured' : 'Bookmarks'),
        ),
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final name in collections.keys)
                InkWell(
                  onTap: () => _browse(name),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    child: Center(
                      child: Text(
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
    final items = query != null
        ? VideoLook.values
              .where(
                (v) =>
                    v.label.toLowerCase().contains(query!.trim().toLowerCase()),
              )
              .toList()
        : collections[category] ?? favorites.toList();
    final image = widget.framePath == null
        ? null
        : FileImage(File(widget.framePath!));
    const fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff3186ab), Color(0xffeabd97), Color(0xff88634f)],
        ),
      ),
      child: Center(child: Icon(Icons.landscape_outlined, color: Colors.white)),
    );
    final current = widget.grade.look;
    final saved = favorites.contains(current);
    return Column(
      children: [
        SizedBox(height: 34, child: _categories()),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Text(
                    query == null
                        ? 'Long press a filter to bookmark it'
                        : 'No matching filters',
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
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final item = items[i];
                    final selected = item == current;
                    Widget thumb = image == null
                        ? fallback
                        : Image(
                            image: image,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => fallback,
                          );
                    if (item != VideoLook.normal) {
                      thumb = ColorFiltered(
                        colorFilter: ColorFilter.matrix(item.matrix),
                        child: thumb,
                      );
                    }
                    return Semantics(
                      button: true,
                      selected: selected,
                      child: GestureDetector(
                        onLongPress: () => _toggle(item),
                        onTap: () {
                          FocusScope.of(context).unfocus();
                          widget.onChanged(widget.grade.select(item));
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
                                    thumb,
                                    if (favorites.contains(item))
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
                                child: Text(
                                  item.label,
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
        if (current != VideoLook.normal)
          SizedBox(
            height: 32,
            child: Row(
              children: [
                IconButton(
                  tooltip: saved ? 'Remove bookmark' : 'Bookmark filter',
                  onPressed: () => _toggle(current),
                  icon: Icon(
                    saved ? Icons.bookmark : Icons.bookmark_add_outlined,
                    size: 18,
                  ),
                  padding: EdgeInsets.zero,
                ),
                Flexible(
                  child: Text(
                    current.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Slider(
                    value: widget.grade.strength,
                    divisions: 100,
                    onChanged: (v) =>
                        widget.onChanged(widget.grade.withStrength(v)),
                  ),
                ),
                SizedBox(
                  width: 38,
                  child: Text(
                    '${(widget.grade.strength * 100).round()}%',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
