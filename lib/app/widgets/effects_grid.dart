import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../models/models.dart';
import 'media_thumb.dart';

/// Shared by the slideshow and video editors. Only the video picker offers None.
class EffectsGrid extends StatelessWidget {
  const EffectsGrid({
    super.key,
    required this.effects,
    required this.selectedId,
    required this.downloadingId,
    required this.onSelect,
    this.onClear,
    this.preview,
  });

  final List<OverlayEffect> effects;
  final String? selectedId;
  final String? downloadingId;
  final ValueChanged<OverlayEffect> onSelect;
  final VoidCallback? onClear;
  final Widget Function(OverlayEffect effect)? preview;

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final offset = onClear == null ? 0 : 1;
    final labelHeight = MediaQuery.textScalerOf(context).scale(11) + 9;
    return GridView.builder(
      primary: false,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisExtent: 56 + labelHeight,
        crossAxisSpacing: 9,
        mainAxisSpacing: 8,
      ),
      itemCount: effects.length + offset,
      itemBuilder: (context, index) {
        final effect = index < offset ? null : effects[index - offset];
        final selected = selectedId == effect?.id;
        final downloading = effect != null && downloadingId == effect.id;
        return Semantics(
          key: ValueKey(effect?.id ?? 'clear-effect'),
          button: true,
          selected: selected,
          child: GestureDetector(
            onTap: effect == null
                ? onClear
                : downloading
                ? null
                : () => onSelect(effect),
            child: PrimarySelectedBorder(
              selected: selected,
              borderRadius: 9,
              width: 2,
              unselectedWidth: 2,
              unselectedColor: Colors.transparent,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ColoredBox(
                      color: const Color(0xff2c2c2e),
                      child: effect == null
                          ? const Icon(
                              Icons.block,
                              color: Colors.white54,
                              size: 28,
                            )
                          : _thumbnail(effect, downloading),
                    ),
                  ),
                  Container(
                    height: labelHeight,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    color: selected
                        ? AppColors.primarySoft
                        : AppColors.surfaceAlt,
                    child: AppText(
                      effect?.name ?? 'None',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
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
    );
  }

  Widget _thumbnail(OverlayEffect effect, bool downloading) {
    return Stack(
      fit: StackFit.expand,
      children: [
        preview?.call(effect) ??
            MediaThumb(
              path: effect.thumbPath.isNotEmpty
                  ? effect.thumbPath
                  : (effect.remoteThumbUrl ?? ''),
              error: const Icon(Icons.auto_awesome, color: Colors.white54),
            ),
        if (downloading)
          const ColoredBox(
            color: Color(0x66000000),
            child: Center(
              child: SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
            ),
          )
        else if (effect.isRemote)
          const Positioned(
            right: 4,
            bottom: 4,
            child: Icon(
              Icons.cloud_download_outlined,
              size: 14,
              color: Colors.white70,
            ),
          ),
      ],
    );
  }
}
