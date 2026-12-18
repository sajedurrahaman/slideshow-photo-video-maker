import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../responsive/app_responsive.dart';

/// Brand tokens — primary CTAs use [primaryGradient].
class AppColors {
  static const primaryStart = Color(0xFF26EBD7);
  static const primaryEnd = Color(0xFF33B5F1);

  /// Solid fallback for icons / accents (gradient start).
  static const primary = primaryStart;
  static const primaryDark = primaryEnd;
  static const primarySoft = Color(0xFFE6FBFF);
  static const accent = primaryEnd;
  static const background = Color(0xFFFFFFFF);
  static const surface = Color(0xFFFFFFFF);
  static const surfaceAlt = Color(0xFFF5F6F8);
  static const textDark = Color(0xFF1C1C1E);
  static const textMuted = Color(0xFF8E8E93);
  static const border = Color(0xFFE5E5EA);
  static const danger = Color(0xFFFF3B30);
  static const iconActive = primary;
  static const iconNormal = Color(0xFF8E8E93);

  static const primaryGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [primaryStart, primaryEnd],
  );
}

class AppTheme {
  static ThemeData light() {
    final base = ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      primary: AppColors.primary,
      secondary: AppColors.accent,
      surface: AppColors.surface,
      brightness: Brightness.light,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: base,
      scaffoldBackgroundColor: AppColors.background,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        foregroundColor: AppColors.textDark,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: true,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        titleTextStyle: TextStyle(
          color: AppColors.textDark,
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
      ),
      dividerColor: AppColors.border,
      // Solid fallback; gradient CTAs use [TealPillButton] / [PrimaryGradientButton].
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textDark,
          side: const BorderSide(color: AppColors.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        selectedColor: AppColors.primarySoft,
        backgroundColor: AppColors.surfaceAlt,
        side: BorderSide.none,
        labelStyle: const TextStyle(fontSize: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: AppColors.primary,
        thumbColor: AppColors.primary,
        inactiveTrackColor: AppColors.primary.withValues(alpha: 0.2),
      ),
    );
  }
}

/// Gradient ring around a selected option tile / swatch.
class PrimarySelectedBorder extends StatelessWidget {
  const PrimarySelectedBorder({
    super.key,
    required this.selected,
    required this.child,
    this.borderRadius = 10,
    this.width = 2.5,
    this.unselectedColor = AppColors.border,
    this.unselectedWidth = 1,
    this.shape = BoxShape.rectangle,
    this.backgroundColor,
  });

  final bool selected;
  final Widget child;
  final double borderRadius;
  final double width;
  final Color unselectedColor;
  final double unselectedWidth;
  final BoxShape shape;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    if (shape == BoxShape.circle) {
      return Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: selected ? AppColors.primaryGradient : null,
          border: selected
              ? null
              : Border.all(color: unselectedColor, width: unselectedWidth),
        ),
        padding: EdgeInsets.all(selected ? width : 0),
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: backgroundColor,
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      );
    }

    final outer = BorderRadius.circular(borderRadius);
    final inner = BorderRadius.circular(
      (borderRadius - (selected ? width : unselectedWidth)).clamp(0, borderRadius),
    );

    if (selected) {
      return Container(
        decoration: BoxDecoration(
          gradient: AppColors.primaryGradient,
          borderRadius: outer,
        ),
        padding: EdgeInsets.all(width),
        child: Container(
          decoration: BoxDecoration(
            color: backgroundColor ?? Colors.white,
            borderRadius: inner,
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: outer,
        border: Border.all(color: unselectedColor, width: unselectedWidth),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// Fills with [AppColors.primaryGradient] when selected (chips / pills).
class PrimarySelectedFill extends StatelessWidget {
  const PrimarySelectedFill({
    super.key,
    required this.selected,
    required this.child,
    this.borderRadius = 10,
    this.padding = EdgeInsets.zero,
    this.unselectedColor = Colors.white,
    this.alignment = Alignment.center,
  });

  final bool selected;
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final Color unselectedColor;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return Container(
      padding: padding,
      alignment: alignment,
      decoration: BoxDecoration(
        gradient: selected ? AppColors.primaryGradient : null,
        color: selected ? null : unselectedColor,
        borderRadius: BorderRadius.circular(borderRadius),
        border: selected
            ? null
            : Border.all(color: AppColors.border),
      ),
      child: child,
    );
  }
}

/// Tints [child] with the primary linear gradient (icons / glyphs).
class PrimaryGradientMask extends StatelessWidget {
  const PrimaryGradientMask({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) =>
          AppColors.primaryGradient.createShader(bounds),
      child: child,
    );
  }
}

/// TabBar underline painted with [AppColors.primaryGradient].
class PrimaryGradientTabIndicator extends Decoration {
  const PrimaryGradientTabIndicator({this.height = 3, this.inset = 0});

  final double height;
  final double inset;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) {
    return _PrimaryGradientTabPainter(height: height, inset: inset);
  }
}

class _PrimaryGradientTabPainter extends BoxPainter {
  _PrimaryGradientTabPainter({required this.height, required this.inset});

  final double height;
  final double inset;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null) return;
    final rect = Rect.fromLTWH(
      offset.dx + inset,
      offset.dy + size.height - height,
      size.width - inset * 2,
      height,
    );
    final paint = Paint()
      ..shader = AppColors.primaryGradient.createShader(rect);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(2)),
      paint,
    );
  }
}

/// Primary filled CTA with brand linear gradient.
class PrimaryGradientButton extends StatelessWidget {
  const PrimaryGradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.enabled = true,
    this.height = 48,
    this.borderRadius = 10,
    this.padding = const EdgeInsets.symmetric(horizontal: 20),
    this.fontSize = 15,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool enabled;
  final double height;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    final r = AppResponsive.of(context);
    final radius = BorderRadius.circular(r.r(borderRadius));
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onPressed : null,
        borderRadius: radius,
        child: Ink(
          decoration: BoxDecoration(
            gradient: enabled ? AppColors.primaryGradient : null,
            color: enabled
                ? null
                : AppColors.primaryStart.withValues(alpha: 0.35),
            borderRadius: radius,
          ),
          child: Container(
            height: r.h(height),
            padding: padding is EdgeInsets
                ? EdgeInsets.symmetric(
                    horizontal: r.w((padding as EdgeInsets).horizontal / 2),
                    vertical: r.h((padding as EdgeInsets).vertical / 2),
                  )
                : padding,
            alignment: Alignment.center,
            child: AppText(
              label,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: r.sp(fontSize),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
