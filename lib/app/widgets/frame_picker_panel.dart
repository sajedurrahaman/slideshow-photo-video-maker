import 'package:flutter/material.dart';

import '../core/responsive/app_responsive.dart';
import '../core/theme/app_theme.dart';
import '../l10n/localized_text.dart';
import '../models/models.dart';

class FramePickerPanel extends StatelessWidget {
  const FramePickerPanel({
    super.key,
    required this.selectedAsset,
    required this.onSelect,
  });
  final String? selectedAsset;
  final ValueChanged<String?> onSelect;

  static const _muted = Color(0xFF9E9E9E);

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final frames = FrameAsset.all;
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      itemCount: frames.length + 1,
      separatorBuilder: (_, _) => const SizedBox(width: 12),
      itemBuilder: (context, i) {
        if (i == 0) {
          final selected = selectedAsset == null;
          return _frameTile(
            context: context,
            selected: selected,
            label: 'Default',
            onTap: () => onSelect(null),
            child: const Icon(Icons.block, size: 34, color: _muted),
          );
        }
        final frame = frames[i - 1];
        final selected = selectedAsset == frame.assetPath;
        final n = i.toString().padLeft(2, '0');
        return _frameTile(
          context: context,
          selected: selected,
          label: tr('Frame {0}', [n]),
          onTap: () => onSelect(frame.assetPath),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Image.asset(
              frame.assetPath,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
            ),
          ),
        );
      },
    );
  }

  Widget _frameTile({
    required BuildContext context,
    required bool selected,
    required String label,
    required VoidCallback onTap,
    required Widget child,
  }) {
    final tile = AppResponsive.of(context).w(72);
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: tile,
        child: Column(
          children: [
            Expanded(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: PrimarySelectedBorder(
                      selected: selected,
                      borderRadius: 4,
                      width: 2,
                      unselectedColor: const Color(0xFFD0D0D0),
                      backgroundColor: Colors.white,
                      child: child,
                    ),
                  ),
                  // if (selected)
                  //   Positioned(
                  //     left: -2,
                  //     top: -2,
                  //     child: Container(
                  //       width: 15,
                  //       height: 15,
                  //       decoration: const BoxDecoration(
                  //         gradient: AppColors.primaryGradient,
                  //         shape: BoxShape.circle,
                  //       ),
                  //       child: const Icon(
                  //         Icons.check,
                  //         size: 13,
                  //         color: Colors.white,
                  //       ),
                  //     ),
                  //   ),
                ],
              ),
            ),
            const SizedBox(height: 2),
            selected
                ? PrimaryGradientMask(
                    child: AppText(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  )
                : AppText(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _muted,
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
          ],
        ),
      ),
    );
  }
}

