import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'dart:io';

import 'package:flutter/material.dart';

import '../models/video_grade.dart';
import 'video_catalog.dart';

class VideoFilterCatalog extends StatelessWidget {
  const VideoFilterCatalog({
    super.key,
    required this.grade,
    required this.framePath,
    required this.onChanged,
  });
  final VideoGrade grade;
  final String? framePath;
  final ValueChanged<VideoGrade> onChanged;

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

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final image = framePath == null ? null : FileImage(File(framePath!));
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

    final current = grade.look;
    return VideoCatalog<VideoLook>(
      noun: 'filter',
      collections: collections,
      idOf: (item) => item.name,
      labelOf: (item) => item.label,
      selectedId: current.name,
      initialIndex: current.index,
      onSelected: (item) => onChanged(grade.select(item)),
      preview: (item) {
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

        return thumb;
      },
      footer: current == VideoLook.normal
          ? null
          : (saved, toggle) => SizedBox(
              height: 32,
              child: Row(
                children: [
                  IconButton(
                    tooltip: tr(saved ? 'Remove bookmark' : 'Bookmark filter'),
                    onPressed: toggle,
                    icon: Icon(
                      saved ? Icons.bookmark : Icons.bookmark_add_outlined,
                      size: 18,
                    ),
                    padding: EdgeInsets.zero,
                  ),
                  Flexible(
                    child: AppText(
                      current.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Slider(
                      value: grade.strength,
                      divisions: 100,
                      onChanged: (v) => onChanged(grade.withStrength(v)),
                    ),
                  ),
                  SizedBox(
                    width: 38,
                    child: AppText(
                      '${(grade.strength * 100).round()}%',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
